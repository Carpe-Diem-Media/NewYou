defmodule NewYou.Commerce.FixtureReconciliation do
  @moduledoc """
  Commerce's TEST-only reconciliation runner. Fixture and provider-shaped
  loopback passes retain separate provenance. The runner receives a reader;
  scheduled provider-shaped reads use the pinned loopback transport.

  Each feed returns pages of at most 20 bounded objects for a fixed, half-open
  one-day-or-shorter window, with at most 1,000 pages per scheduled segment.
  An exhausted segment pauses until an explicit resume from its committed
  position, within the same window. Positions are zero-based page numbers. A nonempty
  page may advance exactly one position. Only the fixture's explicit terminal
  marker closes fixture intake. The fixture must provide stable ordering for a read
  pass, including a source identity tie-breaker. Use a new pass over an
  overlapping window or explicit backfill for inserts behind a previous
  position. Provider-shaped offset pages use metadata and confirm empty or
  matching short boundaries twice; they do not assume stable ordering. Completeness is scoped
  to the pass, and later inserts require another overlapping pass or backfill.
  """

  @type feed :: :payment | :refund | :dispute
  @type read_result ::
          {:ok, [term()], non_neg_integer() | :terminal}
          | {:empty, :terminal}
          | {:error, :timeout | :unavailable}
          | {:rate_limited, pos_integer()}
  @type reader :: (feed(), DateTime.t(), DateTime.t(), non_neg_integer() -> read_result())
  @type result(value) :: {:ok, value} | {:error, :unavailable | :provider_disabled}

  if Mix.env() == :test do
    alias NewYou.Commerce.{
      FixtureCorrectionSource,
      FixtureReconciliationEvidence,
      ReconciliationObservation,
      ReconciliationWindow
    }

    alias NewYou.Repo

    require Ash.Query

    @unavailable {:error, :unavailable}
    @page_limit 20
    @max_pages 1_000
    @lease_seconds 30
    @read_timeout_ms 5_000

    @doc """
    Open a bounded fixture pass. Opening a new pass allows replay of an earlier
    window. This internal TEST operation creates no financial obligation.
    """
    @spec open(feed(), DateTime.t(), DateTime.t(), DateTime.t()) :: result(struct())
    def open(feed, from_at, until_at, now) do
      Repo.without_query_telemetry(fn ->
        ReconciliationWindow
        |> Ash.create(
          %{feed: feed, from_at: from_at, until_at: until_at, due_at: now},
          action: :open,
          authorize?: false
        )
        |> public_result()
      end)
    end

    @doc false
    def open_provider(feed, from_at, until_at, now) do
      Repo.without_query_telemetry(fn ->
        ReconciliationWindow
        |> Ash.create(
          %{
            feed: feed,
            from_at: from_at,
            until_at: until_at,
            due_at: now,
            source: :paystack_list
          },
          action: :open,
          authorize?: false
        )
        |> public_result()
      end)
    end

    @doc """
    Enqueue a bounded replay of a retained TEST provider window. This allows
    an operator to revisit older creation windows for late corrections, while
    keeping the original pass and its unresolved evidence intact.
    """
    @spec backfill_provider(Ecto.UUID.t(), DateTime.t()) :: result(struct())
    def backfill_provider(window_id, now) do
      case Ash.get(ReconciliationWindow, window_id, authorize?: false) do
        {:ok, %{source: :paystack_list} = window} ->
          open_provider(window.feed, window.from_at, window.until_at, now)

        _ ->
          @unavailable
      end
    end

    @doc """
    Claim one due page and verify the lease on an independent connection before
    reading outside SQL locks. A fenced transaction commits observations and
    intake position together. A delayed or stale worker cannot advance progress.
    """
    @spec read_page(Ecto.UUID.t(), DateTime.t(), reader()) :: :ok | {:error, atom()}
    def read_page(id, now, reader) when is_function(reader, 4) do
      if Ash.DataLayer.in_transaction?(ReconciliationWindow) do
        @unavailable
      else
        claim_and_read(id, now, reader, :local_fixture)
      end
    end

    @doc false
    def read_provider_page(id, now, reader) when is_function(reader, 4) do
      if Ash.DataLayer.in_transaction?(ReconciliationWindow) do
        @unavailable
      else
        claim_and_read(id, now, reader, :paystack_list)
      end
    end

    defp claim_and_read(id, now, reader, source) do
      case transact(ReconciliationWindow, fn -> claim(id, now, source) end) do
        {:ok, %ReconciliationWindow{} = claimed} ->
          read_committed_claim(claimed, now, reader)

        {:ok, :idle} ->
          :ok

        _ ->
          @unavailable
      end
    end

    defp read_committed_claim(claim, now, reader) do
      started = System.monotonic_time(:millisecond)

      if committed_claim?(claim) and DateTime.after?(claim.due_at, elapsed_at(now, started)) do
        task = Task.async(fn -> admitted_read(reader, claim) end)

        page =
          case Task.yield(task, @read_timeout_ms) || Task.shutdown(task, :brutal_kill) do
            {:ok, response} -> response
            _ -> {:error, :timeout}
          end

        finish_page(claim, page, elapsed_at(now, started))
      else
        @unavailable
      end
    end

    defp elapsed_at(now, started),
      do: DateTime.add(now, System.monotonic_time(:millisecond) - started, :millisecond)

    defp committed_claim?(claim) do
      FixtureCorrectionSource.independently_visible?(fn ->
        result =
          ReconciliationWindow
          |> Ash.Query.filter(
            id == ^claim.id and fence == ^claim.fence and position == ^claim.position and
              due_at == ^claim.due_at and not terminal?
          )
          |> Ash.exists(authorize?: false)

        result == {:ok, true}
      end)
    end

    @doc """
    Resume an exhausted TEST window from its committed position in the same
    fixture feed. A caller must retain the original window and ordering contract.
    """
    @spec resume(Ecto.UUID.t(), DateTime.t()) :: :ok | {:error, atom()}
    def resume(id, now) do
      case transact(ReconciliationWindow, fn -> resume_locked(id, now) end) do
        {:ok, %ReconciliationWindow{}} -> :ok
        _ -> @unavailable
      end
    end

    defp resume_locked(id, now) do
      case locked(ReconciliationWindow, id) do
        {:ok, %ReconciliationWindow{reason: :exhausted} = window} ->
          Ash.update(window, %{due_at: now, reason: nil}, action: :progress, authorize?: false)

        _ ->
          @unavailable
      end
    end

    defp claim(id, now, source) do
      case locked(ReconciliationWindow, id) do
        {:ok, %{source: ^source} = window} ->
          if due?(window.due_at, now) do
            Ash.update(
              window,
              %{fence: window.fence + 1, due_at: DateTime.add(now, @lease_seconds)},
              action: :progress,
              authorize?: false
            )
          else
            {:ok, :idle}
          end

        {:ok, %ReconciliationWindow{}} ->
          @unavailable

        error ->
          error
      end
    end

    # Reuse the existing TEST integration gate. Until endpoint budgets are
    # qualified, serialize controlled reads and share a conservative cooldown.
    defp admitted_read(reader, %{source: :paystack_list} = window) do
      alias NewYou.Commerce.PaystackVerifyGate

      with {:ok, gate} <- PaystackVerifyGate.acquire(:voelgoedwinkel_test_list),
           true <- PaystackVerifyGate.ready?(gate) do
        result = read(reader, window)

        case PaystackVerifyGate.complete(gate, cooldown(result)) do
          :ok -> result
          _ -> {:error, :unavailable}
        end
      else
        _ -> {:error, :unavailable}
      end
    end

    defp admitted_read(reader, window), do: read(reader, window)

    defp cooldown({:rate_limited, seconds}) when is_integer(seconds) and seconds > 0, do: seconds
    defp cooldown(_), do: 0

    defp read(reader, window) do
      reader.(window.feed, window.from_at, window.until_at, window.position)
    rescue
      _ -> {:error, :unavailable}
    catch
      _, _ -> {:error, :unavailable}
    end

    defp finish_page(claim, response, now) do
      prepared = prepare(claim, response, now)

      result =
        transact(ReconciliationWindow, fn ->
          with {:ok, window} <- locked(ReconciliationWindow, claim.id),
               do: commit_current_page(window, claim.fence, prepared, now)
        end)

      case result do
        {:ok, :stale} -> :ok
        {:ok, %ReconciliationWindow{}} -> checkpoint(:progress_committed)
        _ -> @unavailable
      end
    end

    defp commit_current_page(
           %{fence: fence, source: :paystack_list, position: position} = window,
           fence,
           prepared,
           now
         )
         when position > 0 do
      query =
        Ash.Query.filter(
          ReconciliationObservation,
          window_id == ^window.id and is_nil(page_position)
        )

      case Ash.exists(query, authorize?: false) do
        {:ok, false} -> commit_page(window, prepared, now)
        {:ok, true} -> commit_page(window, {:retry, :invalid_page, 0}, now)
        error -> error
      end
    end

    defp commit_current_page(%{fence: fence} = window, fence, prepared, now),
      do: commit_page(window, prepared, now)

    defp commit_current_page(_window, _fence, _prepared, _now), do: {:ok, :stale}

    defp prepare(window, {:ok, rows, next}, now)
         when is_list(rows) and length(rows) <= @page_limit do
      position = window.position + 1

      max_object_size = if window.source == :paystack_list, do: 262_144, else: 2_048

      if (next == :terminal or (rows != [] and next == position)) and
           Enum.all?(rows, &(:erlang.external_size(&1) <= max_object_size)) do
        {:page, Enum.map(rows, &capture_attrs(window, &1, now)), next == :terminal}
      else
        {:retry, :invalid_page, 0}
      end
    end

    defp prepare(%{source: :paystack_list}, {:rate_limited, seconds}, _)
         when is_integer(seconds) and seconds in 1..9_999_999_999,
         do: {:retry, :rate_limited, seconds}

    defp prepare(%{source: :paystack_list}, {:empty, :terminal}, _), do: :empty_boundary

    defp prepare(_, {:rate_limited, seconds}, _)
         when is_integer(seconds) and seconds in 1..86_400,
         do: {:retry, :rate_limited, seconds}

    defp prepare(_, {:error, reason}, _) when reason in [:timeout, :unavailable],
      do: {:retry, reason, 0}

    defp prepare(_, _, _), do: {:retry, :invalid_page, 0}

    defp capture_attrs(window, row, now) do
      digest = :crypto.hash(:sha256, :erlang.term_to_binary(row, [:deterministic]))
      base = %{window_id: window.id, digest: digest}

      base =
        if window.source == :paystack_list,
          do: Map.put(base, :page_position, window.position),
          else: base

      case normalize(window, row) do
        {:ok, payload} ->
          capture_payload(window, base, payload, now)

        :error ->
          Map.put(base, :reason, :invalid_observation)
      end
    end

    defp capture_payload(%{source: :paystack_list}, base, payload, now) do
      if byte_size(Jason.encode!(payload)) <= 448 do
        capture_provider_payload(%{base | digest: evidence_digest(payload)}, payload, now)
      else
        Map.put(base, :reason, :invalid_observation)
      end
    end

    defp capture_payload(%{source: :local_fixture}, base, payload, now),
      do: Map.merge(base, %{payload: payload, reason: :pending, due_at: now})

    defp capture_provider_payload(base, %{upper_boundary_overlap: true} = payload, _now),
      do: Map.merge(base, %{payload: payload, state: :resolved})

    defp capture_provider_payload(base, payload, now),
      do: capture_payload(%{source: :local_fixture}, base, payload, now)

    defp evidence_digest(value),
      do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))

    defp normalize(%{source: :local_fixture, feed: feed}, row),
      do: FixtureReconciliationEvidence.normalize(feed, row)

    defp normalize(%{source: :paystack_list} = window, row),
      do: NewYou.Commerce.PaystackListEvidence.normalize(window, row)

    defp commit_page(
           %{source: :paystack_list} = window,
           {:page, observations, terminal?} = page,
           now
         ) do
      identities =
        Enum.map(observations, fn attrs ->
          case Map.get(attrs, :payload) do
            %{provider_object_id: id} -> id
            _ -> attrs.digest
          end
        end)

      page_digest = identities |> Enum.sort() |> evidence_digest()

      with {:ok, valid?} <- new_page?(window, observations, identities, terminal?, page_digest) do
        commit_provider_page(valid?, window, page, page_digest, now)
      end
    end

    defp commit_page(window, {:page, _, _} = page, now),
      do: commit_accounted_page(window, page, now)

    defp commit_page(%{reason: :empty_boundary} = window, :empty_boundary, _now) do
      Ash.update(
        window,
        %{position: window.position + 1, terminal?: true, due_at: nil, reason: nil, failures: 0},
        action: :progress,
        authorize?: false
      )
    end

    defp commit_page(window, :empty_boundary, now) do
      Ash.update(window, %{reason: :empty_boundary, boundary_digest: nil, due_at: now},
        action: :progress,
        authorize?: false
      )
    end

    defp commit_page(window, {:retry, reason, retry_after}, now) do
      {failures, delay} = backoff(window.id, window.failures)

      Ash.update(
        window,
        %{
          failures: failures,
          reason: reason,
          boundary_digest: nil,
          due_at: DateTime.add(now, max(delay, retry_after))
        },
        action: :progress,
        authorize?: false
      )
    end

    defp new_page?(window, observations, identities, terminal?, page_digest) do
      cond do
        length(Enum.uniq(identities)) != length(identities) -> {:ok, false}
        observations == [] -> {:ok, true}
        page_digest == window.previous_page_digest -> {:ok, false}
        window.position == 0 -> {:ok, true}
        terminal? and confirmed_payload?(window, observations) -> {:ok, true}
        true -> unseen_identity?(window.id, window.position, identities)
      end
    end

    defp unseen_identity?(window_id, position, identities) do
      object_ids = Enum.filter(identities, &Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, &1))

      query =
        ReconciliationObservation
        |> Ash.Query.filter(
          window_id == ^window_id and page_position < ^position and
            provider_object_id in ^object_ids
        )
        |> Ash.Query.distinct(:provider_object_id)
        |> Ash.Query.select([:id])
        |> Ash.Query.limit(length(object_ids))

      case Ash.read(query, authorize?: false) do
        {:ok, rows} -> {:ok, length(rows) < length(identities)}
        error -> error
      end
    end

    defp commit_provider_page(false, window, {:page, observations, _}, _page_digest, now) do
      with :ok <- capture(observations) do
        commit_page(window, {:retry, :invalid_page, 0}, now)
      end
    end

    defp commit_provider_page(true, window, {:page, _, true} = page, page_digest, now),
      do: confirm_terminal_page(window, page, page_digest, now)

    defp commit_provider_page(true, window, page, page_digest, now),
      do: commit_accounted_page(window, page, now, page_digest)

    defp confirmed_payload?(window, observations),
      do:
        window.reason == :short_boundary and
          window.boundary_digest == payload_digest(observations)

    defp payload_digest(observations),
      do: observations |> Enum.map(& &1.digest) |> Enum.sort() |> evidence_digest()

    defp confirm_terminal_page(window, {:page, observations, true} = page, page_digest, now) do
      digest = payload_digest(observations)

      if confirmed_payload?(window, observations) do
        commit_accounted_page(window, page, now, page_digest)
      else
        with :ok <- capture(observations) do
          checkpoint(:before_checkpoint)

          Ash.update(
            window,
            %{reason: :short_boundary, boundary_digest: digest, due_at: now, failures: 0},
            action: :progress,
            authorize?: false
          )
        end
      end
    end

    defp commit_accounted_page(window, {:page, observations, terminal?}, now, page_digest \\ nil) do
      with :ok <- capture(observations) do
        checkpoint(:before_checkpoint)

        position = window.position + 1
        exhausted? = not terminal? and rem(position, @max_pages) == 0

        Ash.update(
          window,
          %{
            position: position,
            terminal?: terminal?,
            due_at: if(terminal? or exhausted?, do: nil, else: now),
            failures: 0,
            boundary_digest: nil,
            previous_page_digest: page_digest,
            reason: if(exhausted?, do: :exhausted)
          },
          action: :progress,
          authorize?: false
        )
      end
    end

    defp capture(observations) do
      Enum.reduce_while(observations, :ok, fn attrs, :ok ->
        case Ash.create(ReconciliationObservation, attrs, action: :capture, authorize?: false) do
          {:ok, _} -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    @doc """
    Retry one due observation through Commerce. The original evidence stays
    immutable. Applicable Entitlements consequences are delivered separately.
    """
    @spec qualify(Ecto.UUID.t(), DateTime.t()) :: :ok | {:error, atom()}
    def qualify(id, now) do
      case transact(ReconciliationObservation, fn -> classify_due(id, now) end) do
        {:ok, _} -> :ok
        {:error, _} -> retry_after_owner_failure(id, now)
      end
    end

    defp classify_due(id, now) do
      with {:ok, observation} <- locked(ReconciliationObservation, id) do
        cond do
          due?(observation.due_at, now) ->
            qualify_observation(observation, now)

          observation.state == :unresolved and observation.attempts == 6 and
            is_map(observation.payload) and is_nil(observation.due_at) ->
            recheck_exhausted(observation)

          true ->
            {:ok, :idle}
        end
      end
    end

    defp recheck_exhausted(observation) do
      with {:ok, %{source: :paystack_list} = window} <-
             Ash.get(ReconciliationWindow, observation.window_id, authorize?: false),
           {:ok, :resolved} <- apply_evidence(Map.put(window, :recheck_only, true), observation) do
        classify(observation, %{state: :resolved, due_at: nil, reason: nil})
      else
        {:error, _} = error -> error
        _ -> {:ok, :idle}
      end
    end

    defp qualify_observation(observation, now) do
      with {:ok, window} <-
             Ash.get(ReconciliationWindow, observation.window_id, authorize?: false),
           {:ok, disposition} <- apply_evidence(window, observation) do
        case disposition do
          :resolved ->
            classify(observation, %{state: :resolved, due_at: nil, reason: nil})

          reason when reason in [:awaiting_source, :owner_unresolved, :contradictory_evidence] ->
            defer_observation(observation, now, reason)
        end
      end
    end

    defp apply_evidence(%{source: :local_fixture, feed: feed}, observation),
      do: FixtureReconciliationEvidence.apply(feed, observation)

    defp apply_evidence(%{source: :paystack_list} = window, observation),
      do: NewYou.Commerce.PaystackListEvidence.apply(window, observation)

    # A failed owner SQL write can abort the transaction. Persist the retry
    # only after rollback, then recheck that a competing worker left it due.
    defp retry_after_owner_failure(id, now) do
      case transact(ReconciliationObservation, fn -> defer_if_due(id, now) end) do
        {:ok, _} -> :ok
        _ -> @unavailable
      end
    end

    defp defer_if_due(id, now) do
      with {:ok, observation} <- locked(ReconciliationObservation, id) do
        if due?(observation.due_at, now) do
          defer_observation(observation, now, :owner_failure)
        else
          {:ok, :idle}
        end
      end
    end

    defp defer_observation(observation, now, reason) do
      {attempts, delay} = backoff(observation.id, observation.attempts)

      classify(observation, %{
        due_at: observation_retry_at(observation, now, attempts, delay),
        attempts: attempts,
        reason: reason
      })
    end

    defp observation_retry_at(observation, now, 6, delay) do
      case Ash.get(ReconciliationWindow, observation.window_id, authorize?: false) do
        {:ok, %{source: :paystack_list}} -> nil
        _ -> DateTime.add(now, delay)
      end
    end

    defp observation_retry_at(_, now, _, delay), do: DateTime.add(now, delay)

    defp classify(observation, attrs),
      do: Ash.update(observation, attrs, action: :classify, authorize?: false)

    @doc """
    Return bounded operational progress and the oldest unresolved timestamp for
    a TEST pass. Completeness requires terminal intake and no unresolved evidence.
    """
    @spec status(Ecto.UUID.t()) :: result(map())
    def status(id) do
      Repo.without_query_telemetry(fn ->
        with {:ok, window} <- Ash.get(ReconciliationWindow, id, authorize?: false),
             query <-
               Ash.Query.filter(
                 ReconciliationObservation,
                 window_id == ^id and state == :unresolved
               ),
             {:ok, count} <- Ash.count(query, authorize?: false),
             {:ok, escalated} <-
               Ash.count(Ash.Query.filter(query, is_nil(due_at)), authorize?: false),
             {:ok, oldest} <- Ash.min(query, :inserted_at, authorize?: false) do
          {:ok,
           %{
             position: window.position,
             terminal?: window.terminal?,
             complete?: window.terminal? and count == 0,
             unresolved: count,
             escalated: escalated,
             oldest_unresolved_at: oldest,
             retry_at: window.due_at,
             reason: window.reason
           }}
        else
          _ -> @unavailable
        end
      end)
    end

    defp locked(resource, id) do
      resource
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
      |> case do
        {:ok, nil} -> @unavailable
        result -> result
      end
    end

    defp transact(resource, operation) do
      callback = fn ->
        case operation.() do
          {:ok, result} -> result
          error -> error
        end
      end

      Repo.without_query_telemetry(fn -> Ash.transact(resource, callback) end)
    end

    defp due?(nil, _), do: false
    defp due?(due_at, now), do: DateTime.compare(due_at, now) != :gt

    defp backoff(id, attempts) do
      round = min(attempts + 1, 6)
      {round, min(900, 30 * Integer.pow(2, round - 1) + :erlang.phash2(id, 11))}
    end

    defp checkpoint(stage) do
      :telemetry.execute(
        [:new_you, :commerce, :fixture_reconciliation, :checkpoint],
        %{count: 1},
        %{
          stage: stage
        }
      )
    end

    defp public_result({:ok, _} = result), do: result
    defp public_result(_), do: @unavailable
  else
    @doc """
    Open a bounded fixture pass. Opening a new pass allows replay of an earlier
    window. This internal TEST operation creates no financial obligation.
    """
    @spec open(feed(), DateTime.t(), DateTime.t(), DateTime.t()) :: result(struct())
    def open(_, _, _, _), do: {:error, :provider_disabled}

    def backfill_provider(_, _), do: {:error, :provider_disabled}

    @doc """
    Claim and read one due page outside SQL locks. A fenced transaction commits
    the observations and intake position together. A delayed or stale worker
    cannot advance progress. Repeated jobs are safe.
    """
    @spec read_page(Ecto.UUID.t(), DateTime.t(), reader()) :: :ok | {:error, atom()}
    def read_page(_, _, _), do: {:error, :provider_disabled}

    @doc """
    Retry one due observation through Commerce. The original evidence stays
    immutable. Applicable Entitlements consequences are delivered separately.
    """
    @spec qualify(Ecto.UUID.t(), DateTime.t()) :: :ok | {:error, atom()}
    def qualify(_, _), do: {:error, :provider_disabled}

    @doc """
    Return bounded operational progress and the oldest unresolved timestamp for
    a TEST pass. Completeness requires terminal intake and no unresolved evidence.
    """
    @spec status(Ecto.UUID.t()) :: result(map())
    def status(_), do: {:error, :provider_disabled}

    @doc false
    @spec resume(Ecto.UUID.t(), DateTime.t()) :: {:error, :provider_disabled}
    def resume(_, _), do: {:error, :provider_disabled}
  end
end
