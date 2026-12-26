if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.OrderingTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, Event, OrderedRace}
    require Ash.Query

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      FP004Lab.Fixture.subject()
    end

    test "an independent snapshot cannot rely on a precommit insertion time", c do
      observe = fn ->
        # Unlocked committed snapshot on the third connection while history waits.
        assert [] = stored(c.subject)
        send(self(), {:decision, DateTime.utc_now()})
      end

      assert {{:ok, event}, {:ok, [visible]}} =
               OrderedRace.observe(
                 Authority,
                 fn -> save(c, c.input) end,
                 fn -> history(c) end,
                 observe
               )

      assert_receive {:decision, decision_at}
      assert DateTime.compare(visible.operation_at, decision_at) != :gt
      assert visible.id == event.id and visible.version == 1
      refute Map.has_key?(visible, :known_at)
      assert DateTime.compare(visible.recorded_at, decision_at) != :gt
      assert {:ok, [^visible]} = history(c)
    end

    test "a locked history read before a write excludes the later accepted version", c do
      assert {{:ok, []}, {:ok, event}} =
               OrderedRace.run(Authority, fn -> history(c) end, fn -> save(c, c.input) end)

      assert {:ok, [persisted]} = history(c)
      assert persisted.id == event.id and persisted.version == 1
    end

    test "accepted authority survives rotation, review invalidation and suppression", c do
      assert {:ok, first} = save(c, c.input)
      assert first.reviewed_generation == 1
      assert first.subject_id == c.subject and first.source == :synthetic_self_report
      assert_context(first, c.credentials)

      current =
        Enum.reduce([:session, :right, :purpose], c.credentials, fn key, credentials ->
          {:ok, replacement} = FP004Lab.rotate(c.subject, c.owner, key)
          Map.put(credentials, key, replacement)
        end)

      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.write(c.subject, current, c.input)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:ok, replay} = FP004Lab.write(c.subject, current, c.input)
      assert replay.id == first.id
      assert_context(replay, c.credentials)
      assert replay.reviewed_generation == 1

      edit =
        Map.merge(c.input, %{
          kind: :correction,
          operation_id: Ecto.UUID.generate(),
          parent_id: first.id,
          value: "synthetic-b"
        })

      assert {:ok, second} = FP004Lab.write(c.subject, current, edit)
      assert second.reviewed_generation == 2
      assert_context(second, current)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, _} = FP004Lab.history(c.subject, current)
      assert [^replay, persisted] = stored(c.subject)
      assert persisted.id == second.id and persisted.reviewed_generation == 2
      assert_context(persisted, current)
    end

    defp assert_context(event, credentials) do
      encoded = :erlang.term_to_binary(event)

      for {key, field} <- [session: :session_ref, right: :right_ref, purpose: :purpose_ref] do
        raw = Map.fetch!(credentials, key)
        digest = :crypto.hash(:sha256, [event.subject_id, Atom.to_string(key), raw])
        assert Map.fetch!(event, field) == Base.encode16(digest)
        assert :nomatch = :binary.match(encoded, raw)
      end
    end

    defp stored(subject) do
      Event
      |> Ash.Query.filter(subject_id == ^subject)
      |> Ash.Query.sort(version: :asc)
      |> Ash.read!(authorize?: false)
    end

    test "the database rejects a foreign parent even behind the private action", c do
      other = FP004Lab.Fixture.subject()
      assert {:ok, parent} = save(c, c.input)
      assert {:ok, foreign} = save(other, other.input)

      attrs =
        parent
        |> Map.take([
          :subject_id,
          :effective_at,
          :operation_at,
          :reviewed_generation,
          :session_ref,
          :right_ref,
          :purpose_ref
        ])
        |> Map.merge(%{
          version: 2,
          kind: :correction,
          operation_id: Ecto.UUID.generate(),
          value: "synthetic-b",
          parent_id: foreign.id
        })

      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               Ash.create(Event, attrs, action: :record, authorize?: false)

      assert Enum.any?(
               errors,
               &match?(%{field: :parent_id, message: "wrong subject lineage"}, &1)
             )

      assert {:ok, child} =
               Ash.create(Event, %{attrs | parent_id: parent.id},
                 action: :record,
                 authorize?: false
               )

      assert {:ok, [_, saved]} = history(c)
      assert saved.id == child.id and saved.parent_id == parent.id
      assert {:ok, [only]} = history(other)
      assert only.id == foreign.id
    end

    test "a shared operation UUID never selects the other subject's event", c do
      other = FP004Lab.Fixture.subject()
      request = %{c.input | value: "synthetic-b"}
      assert {:ok, a} = save(c, c.input)
      assert {:ok, b} = save(other, request)
      assert a.id != b.id and a.operation_id == b.operation_id

      foreign_edit =
        Map.merge(request, %{
          operation_id: Ecto.UUID.generate(),
          kind: :correction,
          parent_id: b.id
        })

      assert {:error, :denied} = save(c, foreign_edit)

      for {actor, input, original, stranger} <- [{c, c.input, a, other}, {other, request, b, c}] do
        assert {:ok, replay} = save(actor, input)
        assert replay.id == original.id and replay.subject_id == actor.subject
        assert {:error, :denied} = save(actor, %{input | value: "synthetic"})
        assert {:error, :denied} = FP004Lab.history(actor.subject, stranger.credentials)
        assert {:ok, [only]} = history(actor)
        assert only.id == original.id and only.value == input.value
      end
    end

    test "simultaneous equivalent submissions return one committed observation", c do
      save = fn -> save(c, c.input) end
      assert {{:ok, first}, {:ok, replay}} = OrderedRace.run(Authority, save, save)
      assert replay.id == first.id
      assert replay.recorded_at == first.recorded_at
      assert {:ok, [only]} = history(c)
      assert only.id == first.id
    end

    test "an operation cannot take a new payload while its commit is in flight", c do
      changed = %{c.input | value: "synthetic-b"}

      assert {{:ok, original}, {:error, _}} =
               OrderedRace.run(Authority, fn -> save(c, c.input) end, fn -> save(c, changed) end)

      assert {:ok, [only]} = history(c)
      assert only.id == original.id
      assert only.value == c.input.value
    end

    for {early, late} <- [{"synthetic-a", "synthetic-b"}, {"synthetic-b", "synthetic-a"}] do
      test "competing corrections from one stale base, first #{early}", c do
        assert {:ok, base} = save(c, %{c.input | value: "synthetic"})

        first =
          Map.merge(c.input, %{
            kind: :correction,
            parent_id: base.id,
            operation_id: Ecto.UUID.generate(),
            value: unquote(early)
          })

        late = %{first | operation_id: Ecto.UUID.generate(), value: unquote(late)}

        assert {:reply_lost, {:error, _}} =
                 OrderedRace.lose_replies(Authority, fn -> save(c, first) end, fn ->
                   save(c, late)
                 end)

        assert {:ok, [_, accepted]} = history(c)
        assert accepted.parent_id == base.id and accepted.operation_id == first.operation_id
        assert {:ok, replay} = save(c, first)
        assert replay.id == accepted.id and replay.recorded_at == accepted.recorded_at
        assert {:error, _} = save(c, %{first | value: late.value})
        assert {:error, _} = save(c, late)
        assert {:ok, [_, ^accepted]} = history(c)
      end

      test "opposing submissions preserve both observations, first #{early}", c do
        a = %{c.input | value: unquote(early)}
        b = %{c.input | value: unquote(late), operation_id: Ecto.UUID.generate()}

        assert {:ok, []} = history(c)

        assert {:reply_lost, :reply_lost} =
                 OrderedRace.lose_replies(Authority, fn -> save(c, a) end, fn -> save(c, b) end)

        assert {:ok, [one, two]} = history(c)
        assert one.id != two.id
        assert [one.operation_id, two.operation_id] == [a.operation_id, b.operation_id]
        assert [one.value, two.value] == [a.value, b.value]

        for {request, original, altered} <- [{a, one, b.value}, {b, two, a.value}] do
          assert {:ok, replay} = save(c, request)
          assert replay.id == original.id and replay.recorded_at == original.recorded_at
          assert {:error, _} = save(c, %{request | value: altered})
        end

        assert {:ok, [^one, ^two]} = history(c)
        assert {:error, _} = FP004Lab.review_empty(c.subject, c.owner)
      end
    end

    test "suppression wins against a waiting write, even on exact retry", c do
      save = fn -> save(c, c.input) end

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, save)

      assert {:error, _} = save.()
      assert {:error, _} = history(c)
    end

    test "a committed write followed by suppression cannot be recovered by replay", c do
      save = fn -> save(c, c.input) end

      assert {{:ok, _}, :ok} =
               OrderedRace.run(Authority, save, fn -> FP004Lab.suppress(c.subject, c.owner) end)

      assert {:error, _} = save.()
      assert {:error, _} = history(c)
    end

    test "suppression prevents disclosure to an already waiting reader", c do
      assert {:ok, _} = save(c, c.input)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, fn ->
                 history(c)
               end)
    end

    for action <- [:read, :retry] do
      test "a committed #{action} precedes suppression and cannot repeat", c do
        assert {:ok, first} = save(c, c.input)
        attempt = fn -> access(c, unquote(action)) end

        assert {{:ok, id}, :ok} =
                 OrderedRace.run(Authority, attempt, fn ->
                   FP004Lab.suppress(c.subject, c.owner)
                 end)

        assert id == first.id
        assert {:error, _} = attempt.()
      end
    end

    test "a waiting retry of a committed observation must recheck suppression", c do
      assert {:ok, _} = save(c, c.input)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, fn ->
                 save(c, c.input)
               end)
    end

    defp access(c, :read) do
      with {:ok, [event]} <- history(c), do: {:ok, event.id}
    end

    defp access(c, :retry) do
      with {:ok, event} <- save(c, c.input), do: {:ok, event.id}
    end

    test "aborting an outer transaction rolls back observation and replay identity", c do
      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert {:ok, _} = save(c, c.input)
                 {:error, "forced synthetic rollback"}
               end)

      assert {:ok, []} = history(c)
      assert {:ok, accepted} = save(c, %{c.input | value: "synthetic-b"})
      assert {:ok, [only]} = history(c)
      assert accepted.id == only.id and only.version == 1
    end

    test "owner review invalidation denies a waiting first write until renewed review", c do
      invalidate = fn -> FP004Lab.invalidate_review(c.subject, c.owner) end
      write = fn -> save(c, c.input) end

      assert {:ok, {:error, :denied}} = OrderedRace.run(Authority, invalidate, write)
      assert {:error, :denied} = history(c)
      assert {:error, :denied} = write.()
      assert [] = stored(c.subject)

      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:ok, []} = history(c)
      assert {:ok, first} = write.()
      assert first.version == 1 and first.reviewed_generation == 2
      assert first.operation_id == c.input.operation_id
      assert {:ok, [only]} = history(c)
      assert only.id == first.id
      assert {:ok, ^only} = write.()
      assert {:ok, [^only]} = history(c)
    end

    test "a first write survives waiting owner review invalidation but replay needs review", c do
      invalidate = fn -> FP004Lab.invalidate_review(c.subject, c.owner) end
      write = fn -> save(c, c.input) end

      assert {{:ok, first}, :ok} = OrderedRace.run(Authority, write, invalidate)
      assert first.version == 1 and first.reviewed_generation == 1
      assert {:error, :denied} = history(c)
      assert {:error, :denied} = write.()
      assert [only] = stored(c.subject)
      assert only.id == first.id and only.operation_id == c.input.operation_id
      assert only.reviewed_generation == 1 and only.recorded_at == first.recorded_at

      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:ok, ^only} = write.()
      assert {:ok, [^only]} = history(c)
    end

    test "stale review denials and event diagnostics omit protected values", c do
      {event, log} =
        ExUnit.CaptureLog.with_log(fn ->
          assert {:ok, event} = save(c, c.input)
          assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
          assert {:error, :denied} = save(c, c.input)
          assert {:error, :denied} = history(c)
          event
        end)

      diagnostics = log <> inspect(event)
      protected = [c.input.value, c.owner, event.session_ref, event.right_ref, event.purpose_ref]

      for value <- protected ++ Map.values(c.credentials) do
        refute String.contains?(diagnostics, value)
      end
    end

    test "an empty review cannot outlive an owner inventory change", c do
      assert {:ok, previous} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, previous)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, previous)
      assert {:ok, current} = FP004Lab.review_empty(c.subject, c.owner)
      refute previous == current
      assert :ok = FP004Lab.apply_empty(c.subject, c.owner, current)
      assert {:error, _} = save(c, c.input)
    end

    test "a first write invalidates the waiting empty-estate approval", c do
      assert {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)

      assert {{:ok, accepted}, {:error, _}} =
               OrderedRace.run(Authority, fn -> save(c, c.input) end, fn ->
                 FP004Lab.apply_empty(c.subject, c.owner, approval)
               end)

      assert {:error, _} = FP004Lab.review_empty(c.subject, c.owner)
      assert {:ok, [only]} = history(c)
      assert only.id == accepted.id
    end

    test "a committed empty-estate apply excludes a waiting first write", c do
      assert {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)

      assert {:ok, {:error, _}} =
               OrderedRace.run(
                 Authority,
                 fn -> FP004Lab.apply_empty(c.subject, c.owner, approval) end,
                 fn -> save(c, c.input) end
               )

      assert {:error, _} = history(c)
      assert {:error, _} = FP004Lab.review(c.subject, c.owner)
    end

    test "a writer dies after commit without replying and only exact retries recover the result",
         c do
      {pid, ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            {:ok, _} = save(c, c.input)
            exit(:reply_lost)
          end)
        end)

      assert_receive {:DOWN, ^ref, :process, ^pid, :reply_lost}, 5_000
      assert {:ok, [committed]} = history(c)
      assert {:error, _} = save(c, %{c.input | value: "synthetic-b"})
      assert {:ok, replay} = save(c, c.input)
      assert replay.id == committed.id and replay.recorded_at == committed.recorded_at
      assert {:ok, [_]} = history(c)
    end

    test "a fresh BEAM observes the conflict, stale review and suppression", c do
      other = FP004Lab.Fixture.subject()
      assert {:ok, first} = save(c, c.input)

      assert {:ok, second} =
               save(c, %{c.input | operation_id: Ecto.UUID.generate(), value: "synthetic-b"})

      stale = FP004Lab.Fixture.subject()
      assert {:ok, _} = save(stale, stale.input)
      assert :ok = FP004Lab.invalidate_review(stale.subject, stale.owner)
      assert {:ok, _} = save(other, other.input)
      assert :ok = FP004Lab.suppress(other.subject, other.owner)

      port =
        Port.open({:spawn_executable, System.find_executable("mise")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [
            "exec",
            "--",
            "mix",
            "run",
            "--no-compile",
            "-e",
            "NewYou.FP004Lab.Restart.check()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      payload = %{
        live: Map.take(c, [:subject, :credentials, :input]),
        suppressed: Map.take(other, [:subject, :credentials, :input]),
        stale: Map.take(stale, [:subject, :credentials, :input]),
        id: first.id,
        second: second.id,
        recorded_at: first.recorded_at,
        session_ref: first.session_ref
      }

      true = Port.command(port, Jason.encode!(payload) <> "\n")
      assert await_restart(port, false)
    end

    defp await_restart(port, observed) do
      receive do
        {^port, {:data, data}} ->
          await_restart(port, observed or String.contains?(data, "FP004_RESTART_OK"))

        {^port, {:exit_status, status}} ->
          status == 0 and observed
      after
        30_000 -> flunk("fresh BEAM did not exit")
      end
    end

    defp save(c, input), do: FP004Lab.write(c.subject, c.credentials, input)
    defp history(c), do: FP004Lab.history(c.subject, c.credentials)
  end
end
