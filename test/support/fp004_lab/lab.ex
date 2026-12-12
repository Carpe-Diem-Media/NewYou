defmodule NewYou.FP004Lab do
  @moduledoc """
  Disposable TEST reference only. Registration and review simulate upstream
  fixture controls. No real grants, participant paths or Safety decisions.
  """
  alias NewYou.FP004Lab.{
    Authority,
    DeletionRequest,
    Event,
    ExportAdmission,
    ExportAudit,
    ExportObservation,
    ExportRequest,
    Hold,
    Intake,
    Policy,
    Representation
  }

  require Ash.Query

  def register(subject, session, right, purpose, owner) do
    case Ash.create(
           Authority,
           %{
             subject_id: subject,
             session_id: session,
             right_id: right,
             purpose_id: purpose,
             owner_id: owner
           },
           action: :register,
           authorize?: false
         ) do
      {:ok, _} -> :ok
      _ -> {:error, :denied}
    end
  end

  @credentials %{session: :session_id, right: :right_id, purpose: :purpose_id}

  @doc "Replace one disposable credential, serializing against the same authorization check."
  def rotate(subject, owner, key) when is_map_key(@credentials, key) do
    issue(subject, owner, fn a, replacement ->
      if open?(a) and a.generation == a.reviewed_generation and
           (key != :purpose or a.purpose_active) do
        rotation(a, key, replacement)
      end
    end)
  end

  defp rotation(a, :purpose, replacement) do
    %{purpose_id: replacement, review_id: nil, used_purposes: [a.purpose_id | a.used_purposes]}
  end

  defp rotation(_, key, replacement),
    do: %{Map.fetch!(@credentials, key) => replacement, :review_id => nil}

  defp open?(a),
    do:
      not a.suppressed and not a.retired and is_nil(a.closed_at) and is_nil(a.deletion_request_id)

  defp issue(subject, owner, changes) do
    token = Ash.UUID.generate()

    case change_authority(subject, owner, &changes.(&1, token)) do
      :ok -> {:ok, token}
      error -> error
    end
  end

  # A verified owner can narrow processing while the account is closed.
  def withdraw(subject, owner, purpose) do
    change_authority(subject, owner, fn a ->
      if a.purpose_active and a.purpose_id == purpose and not a.suppressed and
           not a.retired,
         do: %{purpose_active: false, review_id: nil, used_purposes: [purpose | a.used_purposes]}
    end)
  end

  def grant(subject, owner, purpose) do
    change_authority(subject, owner, fn a ->
      with true <- open?(a) and not a.purpose_active,
           {:ok, canonical} <- Ecto.UUID.cast(purpose),
           false <- canonical in a.used_purposes do
        %{purpose_id: canonical, purpose_active: true}
      else
        _ -> nil
      end
    end)
  end

  def close(subject, owner) do
    change_authority(subject, owner, fn a ->
      if open?(a), do: %{closed_at: DateTime.utc_now(), recovery_receipt: nil, review_id: nil}
    end)
  end

  def recovery_receipt(subject, owner, true) do
    issue(subject, owner, fn a, token ->
      if recoverable?(a), do: %{recovery_receipt: token}
    end)
  end

  def recovery_receipt(_, _, _), do: {:error, :denied}

  def recover(subject, owner, receipt) when is_binary(receipt) do
    issue(subject, owner, fn a, session ->
      if recoverable?(a) and a.recovery_receipt == receipt,
        do: %{closed_at: nil, recovery_receipt: nil, session_id: session}
    end)
  end

  def recover(_, _, _), do: {:error, :denied}

  # Elapsed time in this fixture only. An approved production cutoff convention is separate.
  defp recoverable?(a) do
    not a.suppressed and not a.retired and is_nil(a.deletion_request_id) and
      not is_nil(a.closed_at) and
      DateTime.diff(DateTime.utc_now(), a.closed_at, :microsecond) < 30 * 86_400 * 1_000_000
  end

  def invalidate_review(subject, owner),
    do:
      change_authority(subject, owner, fn a -> %{generation: a.generation + 1, review_id: nil} end)

  def review(subject, owner),
    do:
      change_authority(subject, owner, fn a ->
        if a.suppressed or a.retired, do: nil, else: %{reviewed_generation: a.generation}
      end)

  def suppress(subject, owner),
    do: change_authority(subject, owner, fn _ -> %{suppressed: true} end)

  @doc "Issue a synthetic approval bound to an empty estate and current inventory."
  def review_empty(subject, owner) do
    transaction(fn ->
      with {:ok, authority} <- current_empty(subject, owner),
           token = Ash.UUID.generate(),
           {:ok, _} <-
             Ash.update(authority, %{review_id: token}, action: :change, authorize?: false) do
        {:ok, token}
      end
    end)
  end

  @doc "Simulate retirement of the empty source. Never link real identities."
  def apply_empty(subject, owner, token) when is_binary(token) do
    transaction(fn ->
      with {:ok, authority} <- current_empty(subject, owner),
           true <- authority.review_id == token,
           :ok <- revoke_exports(authority.subject_id),
           {:ok, _} <-
             Ash.update(authority, %{retired: true, review_id: nil},
               action: :change,
               authorize?: false
             ) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def apply_empty(_, _, _), do: {:error, :denied}

  defp current_empty(subject, owner) do
    with {:ok,
          %Authority{
            owner_id: ^owner,
            suppressed: false,
            retired: false,
            closed_at: nil,
            deletion_request_id: nil,
            purpose_active: true,
            generation: g,
            reviewed_generation: g
          } = a} <-
           locked(subject),
         {:ok, []} <- events(subject),
         {:ok, []} <- representations(subject) do
      {:ok, a}
    else
      _ -> {:error, :denied}
    end
  end

  defp change_authority(subject, owner, fun) do
    transaction(fn ->
      with {:ok, %Authority{owner_id: ^owner} = a} <- locked(subject),
           attrs when is_map(attrs) <- fun.(a),
           :ok <- invalidate_exports(a, attrs),
           {:ok, _} <- Ash.update(a, attrs, action: :change, authorize?: false) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def write(subject, credentials, input) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, events} <- events(subject) do
        record(subject, input, events)
      end
    end)
  end

  @doc "Save a closed synthetic intake token under the current subject authority."
  def save_intake(subject, credentials, input) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, history} <- events(subject) do
        record_intake(subject, input, history)
      end
    end)
  end

  @doc "Derive synthetic participation progress from current accepted events."
  def progress(subject, credentials, catalogue) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, history} <- events(subject) do
        Intake.status(active(history), catalogue)
      end
    end)
  end

  defp record_intake(
         subject,
         %{operation_id: op, field: field, value: value, kind: kind, effective_at: %DateTime{}} =
           input,
         history
       )
       when is_binary(op) and kind in [:observation, :correction, :retraction] do
    with [] <-
           Map.keys(input) -- [:operation_id, :field, :value, :kind, :effective_at, :parent_id],
         {:ok, ^op} <- Ecto.UUID.cast(op),
         true <- Intake.allowed?(field, value) do
      attrs = Map.put_new(input, :parent_id, nil)

      case Enum.find(history, &(&1.operation_id == op)) do
        nil -> append_intake(subject, attrs, history)
        existing -> replay(existing, attrs)
      end
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp record_intake(_, _, _), do: {:error, :invalid_payload}

  defp append_intake(subject, attrs, history) do
    if attrs.field != :conditional_detail or Intake.condition?(active(history)) do
      append(subject, attrs, history)
    else
      {:error, :invalid_lineage}
    end
  end

  def history(subject, credentials) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, all} <- events(subject),
           do: {:ok, active(all)}
    end)
  end

  @doc "An ephemeral TEST revision, usable inside the caller's transaction only."
  def fixture_basis(subject, credentials) do
    with true <- NewYou.Repo.in_transaction?(),
         {:ok, a} <- authorized(subject, credentials),
         {:ok, history} <- events(subject),
         [_ | _] = ids <- Enum.map(active(history), & &1.id) do
      {:ok, {a.generation, ids}}
    else
      _ -> {:error, :denied}
    end
  end

  defp active(events), do: Enum.filter(events, &(&1.disposition == :active))

  @fields [:operation_id, :kind, :value, :parent_id, :effective_at]

  defp record(
         subject,
         %{operation_id: op, effective_at: %DateTime{}, kind: kind, value: value} = input,
         events
       )
       when is_binary(op) and kind in [:observation, :correction, :retraction] and
              value in ["synthetic", "synthetic-a", "synthetic-b"] do
    with [] <- Map.keys(input) -- @fields,
         {:ok, ^op} <- Ecto.UUID.cast(op) do
      attrs = Map.put_new(input, :parent_id, nil)

      case Enum.find(events, &(&1.operation_id == op)) do
        nil ->
          append(subject, attrs, events)

        existing ->
          replay(existing, attrs)
      end
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp record(_, _, _), do: {:error, :invalid_payload}

  defp replay(%{disposition: state}, _) when state != :active, do: {:error, :denied}

  defp replay(existing, attrs) do
    if Enum.all?(attrs, fn {key, val} -> equivalent?(Map.fetch!(existing, key), val) end),
      do: {:ok, existing},
      else: {:error, :replay_mismatch}
  end

  defp append(subject, attrs, events) do
    if valid_parent?(attrs, events) do
      Ash.create(
        Event,
        Map.merge(attrs, %{
          subject_id: subject,
          version: length(events) + 1,
          operation_at: DateTime.utc_now()
        }),
        action: :record,
        authorize?: false
      )
    else
      {:error, :denied}
    end
  end

  defp valid_parent?(%{kind: :observation, parent_id: parent}, _), do: is_nil(parent)

  defp valid_parent?(%{parent_id: parent} = attrs, events) do
    Enum.any?(
      events,
      &(&1.id == parent and &1.kind != :retraction and &1.disposition == :active and
          &1.field == Map.get(attrs, :field))
    ) and
      not Enum.any?(events, &(&1.parent_id == parent))
  end

  # Only the fixture owner can make a version effective. No real category or
  # duration is inferred. A stale command cannot overwrite a newer decision.
  def set_policy(subject, owner, family, mode, :fixture_basis, purpose, expected)
      when mode in [:remove, :restricted] and is_integer(expected) and expected >= 0 do
    owner_action(subject, owner, fn authority ->
      with true <- valid_basis?(mode, purpose),
           {:ok, _} <- live_family(subject, family),
           {:ok, current} <- policy(subject, family),
           ^expected <- policy_version(current) do
        Ash.create(
          Policy,
          %{
            subject_id: subject,
            family_id: family,
            version: expected + 1,
            authority_id: authority.id,
            reason: "fixture_basis",
            mode: mode,
            purpose_id: purpose
          },
          action: :set,
          authorize?: false
        )
        |> issue_version()
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def set_policy(_, _, _, _, _, _, _), do: {:error, :denied}

  defp policy_version(nil), do: 0
  defp policy_version(policy), do: policy.version

  defp issue_version({:ok, policy}), do: {:ok, policy.version}
  defp issue_version(_), do: {:error, :denied}

  defp valid_basis?(:remove, nil), do: true
  defp valid_basis?(:restricted, id), do: match?({:ok, ^id}, Ecto.UUID.cast(id))
  defp valid_basis?(_, _), do: false

  def place_hold(subject, owner, family, :fixture_review, id, %DateTime{} = review) do
    owner_action(subject, owner, fn authority ->
      with {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, _} <- live_family(subject, family),
           {:ok, existing} <- Ash.get(Hold, id, authorize?: false, not_found_error?: false) do
        ensure_hold(existing, authority, family, id, review)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def place_hold(_, _, _, _, _, _), do: {:error, :denied}

  defp ensure_hold(nil, a, family, id, review) do
    with :gt <- DateTime.compare(review, DateTime.utc_now()),
         {:ok, _} <-
           Ash.create(
             Hold,
             %{
               id: id,
               subject_id: a.subject_id,
               family_id: family,
               reason: "fixture_review",
               authority_id: a.id,
               review_at: review
             },
             action: :place,
             authorize?: false
           ) do
      {:ok, id}
    else
      _ -> {:error, :denied}
    end
  end

  defp ensure_hold(
         %Hold{authority_id: owner, family_id: family, released_at: nil, review_at: time},
         %{id: owner},
         family,
         id,
         review
       ) do
    if DateTime.compare(time, review) == :eq, do: {:ok, id}, else: {:error, :denied}
  end

  defp ensure_hold(_, _, _, _, _), do: {:error, :denied}

  # The review date does not release a hold. Only this explicit owner action does.
  def release_hold(subject, owner, hold_id) do
    owner_action(subject, owner, fn authority ->
      with {:ok, %Hold{subject_id: ^subject} = hold} <- Ash.get(Hold, hold_id, authorize?: false),
           true <- hold.authority_id == authority.id do
        release(hold)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp release(%Hold{released_at: nil} = hold) do
    with {:ok, _} <-
           Ash.update(hold, %{released_at: DateTime.utc_now()},
             action: :release,
             authorize?: false
           ),
         do: :ok
  end

  defp release(_), do: :ok

  def dispose(subject, owner, root, version) do
    owner_action(subject, owner, fn authority ->
      # After retirement an independent retention policy can still expire.
      # During the window and execution only the request may direct disposal.
      with true <- is_nil(authority.deletion_request_id) or authority.retired,
           {:ok, members} <- family(subject, root),
           {:ok, %Policy{version: ^version} = policy} <- policy(subject, root),
           {:ok, holds} <- holds(subject, root) do
        apply_disposition(members, policy, holds)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp apply_disposition(
         [%Event{disposition: :disposed, disposition_version: version} | _],
         %Policy{version: version},
         []
       ),
       do: {:ok, :already_disposed}

  defp apply_disposition(members, policy, holds) do
    state =
      cond do
        holds != [] -> :deferred
        policy.mode == :restricted -> :restricted
        true -> :disposed
      end

    attrs = %{disposition: state, disposition_version: policy.version}

    attrs =
      if state == :disposed,
        do: Map.merge(attrs, %{value: nil, field: nil, disposed_at: DateTime.utc_now()}),
        else: attrs

    Enum.each(members, &Ash.update!(&1, attrs, action: :disposition, authorize?: false))
    if state == :deferred, do: {:ok, :deferred}, else: :ok
  end

  def restricted_history(subject, owner, root, version, purpose) do
    owner_action(subject, owner, fn a ->
      with true <-
             not a.suppressed and not a.retired and is_nil(a.deletion_request_id) and
               a.reviewed_generation == a.generation,
           {:ok, %Policy{version: ^version, mode: :restricted, purpose_id: ^purpose}} <-
             policy(subject, root),
           {:ok, members} <- family(subject, root),
           true <-
             Enum.all?(
               members,
               &(&1.disposition == :restricted and &1.disposition_version == version)
             ) do
        {:ok, members}
      else
        _ -> {:error, :denied}
      end
    end)
  end

  # A request ID identifies one immutable subject and owner operation. The authority
  # row serializes the fence with ordinary use, cancellation and each disposition.
  def request_deletion(subject, owner, id, true) do
    owner_action(subject, owner, fn a ->
      with {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, existing} <-
             Ash.get(DeletionRequest, id, authorize?: false, not_found_error?: false) do
        accept_request(a, id, existing)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def request_deletion(_, _, _, _), do: {:error, :denied}

  defp accept_request(
         %{id: authority, subject_id: subject},
         _,
         %DeletionRequest{authority_id: authority, subject_id: subject} = request
       ),
       do: {:ok, request}

  defp accept_request(
         %Authority{
           deletion_request_id: nil,
           retired: false,
           suppressed: false,
           generation: g,
           reviewed_generation: g
         } = a,
         id,
         nil
       ) do
    with :ok <- revoke_exports(a.subject_id),
         {:ok, request} <-
           Ash.create(
             DeletionRequest,
             %{
               id: id,
               subject_id: a.subject_id,
               authority_id: a.id,
               generation: g,
               requested_at: DateTime.utc_now()
             },
             action: :request,
             authorize?: false
           ),
         {:ok, _} <-
           Ash.update(a, %{deletion_request_id: id, recovery_receipt: nil, review_id: nil},
             action: :change,
             authorize?: false
           ) do
      {:ok, request}
    end
  end

  defp accept_request(_, _, _), do: {:error, :denied}

  def cancel_deletion(subject, owner, id, true) do
    owner_action(subject, owner, fn a ->
      with {:ok,
            %DeletionRequest{subject_id: ^subject, authority_id: authority_id, state: :requested} =
              request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <-
             authority_id == a.id and a.deletion_request_id == id and
               a.generation == a.reviewed_generation and
               DateTime.diff(DateTime.utc_now(), request.requested_at, :microsecond) <
                 14 * 86_400 * 1_000_000,
           {:ok, _} <-
             Ash.update(request, %{state: :cancelled, cancelled_at: DateTime.utc_now()},
               action: :change,
               authorize?: false
             ),
           {:ok, _} <-
             Ash.update(a, %{deletion_request_id: nil}, action: :change, authorize?: false) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def cancel_deletion(_, _, _, _), do: {:error, :denied}

  def register_representation(subject, owner, id) do
    owner_action(subject, owner, fn a ->
      with true <- open?(a) and a.purpose_active and a.generation == a.reviewed_generation,
           {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, _} <-
             Ash.create(Representation, %{id: id, subject_id: subject},
               action: :register,
               authorize?: false
             ) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def ack_representation(subject, owner, id, representation_id) do
    owner_action(subject, owner, fn a ->
      with {:ok, %DeletionRequest{subject_id: ^subject, state: :pending}} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <- a.deletion_request_id == id and a.generation == a.reviewed_generation,
           {:ok, %Representation{subject_id: ^subject} = representation} <-
             Ash.get(Representation, representation_id, authorize?: false),
           {:ok, _} <-
             Ash.update(representation, %{ack_request_id: id}, action: :ack, authorize?: false) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def execute_deletion(subject, owner, id) do
    owner_action(subject, owner, fn a ->
      with {:ok, %DeletionRequest{subject_id: ^subject, authority_id: authority_id} = request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <- authority_id == a.id and a.deletion_request_id == id do
        execute_request(a, request)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp execute_request(_, %DeletionRequest{state: :completed}), do: {:ok, :completed}
  defp execute_request(_, %DeletionRequest{state: :cancelled}), do: {:error, :denied}

  defp execute_request(a, _) when a.generation != a.reviewed_generation, do: {:error, :denied}

  defp execute_request(a, request) do
    if request.state == :pending or
         DateTime.diff(DateTime.utc_now(), request.requested_at, :microsecond) >=
           14 * 86_400 * 1_000_000 do
      reconcile_request(a, request)
    else
      {:error, :denied}
    end
  end

  defp reconcile_request(a, request) do
    with :ok <- revoke_exports(a.subject_id),
         {:ok, request} <- start_execution(request),
         {:ok, all} <- events(a.subject_id),
         :ok <- delete_families(a.subject_id, all),
         {:ok, verified} <- events(a.subject_id),
         {:ok, copies} <- representations(a.subject_id) do
      # Check persisted evidence, not the return value of a disposition command.
      if Enum.map(all, & &1.id) == Enum.map(verified, & &1.id) and
           Enum.all?(verified, &(&1.disposition in [:disposed, :restricted])) and
           Enum.all?(copies, &(&1.ack_request_id == request.id)) do
        Ash.update!(request, %{state: :completed, completed_at: DateTime.utc_now()},
          action: :change,
          authorize?: false
        )

        Ash.update!(a, %{retired: true, suppressed: true}, action: :change, authorize?: false)
        {:ok, :completed}
      else
        {:ok, :pending}
      end
    end
  end

  defp start_execution(%DeletionRequest{state: :requested} = request),
    do:
      Ash.update(request, %{state: :pending, executed_at: DateTime.utc_now()},
        action: :change,
        authorize?: false
      )

  defp start_execution(request), do: {:ok, request}

  defp delete_families(subject, all) do
    all
    |> Enum.filter(&(&1.kind == :observation and is_nil(&1.parent_id)))
    |> Enum.reduce_while(:ok, fn root, :ok ->
      case delete_family(subject, root) do
        :ok -> {:cont, :ok}
        {:ok, :deferred} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp delete_family(_, %Event{disposition: :disposed}), do: :ok

  defp delete_family(subject, root) do
    with {:ok, members} <- family(subject, root.id),
         {:ok, %Policy{} = policy} <- policy(subject, root.id),
         {:ok, holds} <- holds(subject, root.id) do
      apply_disposition(members, policy, holds)
    else
      {:ok, nil} -> {:ok, :deferred}
      _ -> {:error, :inventory_failed}
    end
  end

  defp invalidate_exports(a, attrs) do
    keys = [
      :generation,
      :suppressed,
      :closed_at,
      :purpose_active,
      :session_id,
      :purpose_id,
      :right_id
    ]

    if Enum.any?(keys, &Map.has_key?(attrs, &1)), do: revoke_exports(a.subject_id), else: :ok
  end

  # All export boundaries run under the same Authority row lock as mutations.
  def export_request(subject, owner, credentials, %DateTime{} = expires_at) do
    export_transaction(fn ->
      with {:ok, a} <- authorized(subject, credentials),
           true <- a.owner_id == owner and DateTime.compare(expires_at, DateTime.utc_now()) == :gt,
           {:ok, projection} <- export_projection(subject),
           {:ok, request} <-
             Ash.create(
               ExportRequest,
               %{
                 subject_id: subject,
                 authority_id: a.id,
                 generation: a.generation,
                 credential_digest: digest(credentials),
                 projection_digest: digest(projection),
                 expires_at: expires_at
               },
               action: :request,
               authorize?: false
             ) do
        {:ok, request.id}
      else
        {:error, :unavailable} = error -> error
        _ -> {:error, :denied}
      end
    end)
  end

  def export_request(_, _, _, _), do: {:error, :denied}

  def export_generate(subject, owner, credentials, id) do
    export_transaction(fn ->
      with {:ok, request} <- export_authorized(subject, owner, credentials, id, :requested),
           {:ok, _} <- current_projection(request),
           token = :crypto.strong_rand_bytes(32),
           {:ok, _} <-
             Ash.update(
               request,
               %{
                 state: :ready,
                 capability_digest: digest(token)
               },
               action: :change,
               authorize?: false
             ) do
        {:ok, Base.url_encode64(token, padding: false)}
      end
    end)
  end

  def export_release(subject, owner, credentials, id, token) when is_binary(token) do
    with {:ok, _, projection} <-
           admitted_release({subject, owner, credentials, id, token}, :projection, []) do
      {:ok, projection}
    end
  end

  def export_release(_, _, _, _, _), do: {:error, :denied}

  # Only the local sink can report a handoff. Callers never receive its projection.
  def export_observe(subject, owner, credentials, id, token, mode, hooks \\ [])
      when is_binary(token) and mode in [:none, :partial, :complete, :unknown] do
    with {:ok, attempt, _} <-
           admitted_release({subject, owner, credentials, id, token}, mode, hooks) do
      {:ok, attempt}
    end
  end

  defp admitted_release({subject, owner, credentials, id, token}, mode, hooks) do
    with false <- NewYou.Repo.in_transaction?(),
         {:ok, attempt} <- export_admission(subject, owner, credentials, id, token) do
      :ok = Keyword.get(hooks, :after_admission, fn _ -> :ok end).(attempt.id)

      result =
        if mode == :none,
          do: {:ok, []},
          else: release_export(subject, owner, credentials, id, token)

      observed =
        case result do
          {:ok, projection} -> sink(attempt.id, mode, projection)
          _ -> :none
        end

      :ok = Keyword.get(hooks, :after_handoff, fn _ -> :ok end).(attempt.id)
      finish_observation(attempt.id, observed, result)
    else
      true -> {:error, :denied}
      error -> error
    end
  end

  defp finish_observation(id, outcome, result) do
    case save_observation(id, outcome) do
      {:ok, _} ->
        with {:ok, projection} <- result, do: {:ok, id, projection}

      _ ->
        {:error, :unavailable}
    end
  end

  def recover_unknown(id), do: save_observation(id, :unknown)

  defp save_observation(id, outcome) do
    case Ash.transact(ExportAdmission, fn -> record_locked(id, outcome) end) do
      {:ok, result} -> result
      {:error, _} -> {:error, :mismatch}
    end
  end

  defp record_locked(id, outcome) do
    admission =
      ExportAdmission
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)

    case admission do
      {:ok, %ExportAdmission{}} -> persist_observation(id, outcome)
      _ -> {:error, :mismatch}
    end
  end

  defp persist_observation(id, outcome) do
    case ExportAudit.observation(id) do
      {:ok, nil} ->
        Ash.create(ExportObservation, %{admission_id: id, outcome: outcome},
          action: :record,
          authorize?: false
        )

      {:ok, %{outcome: ^outcome} = existing} ->
        {:ok, existing}

      _ ->
        {:error, :mismatch}
    end
  end

  defp sink(_, :projection, _), do: :unknown
  defp sink(_, :none, _), do: :none

  defp sink(attempt, mode, projection) do
    bytes = :erlang.term_to_binary(projection)
    size = byte_size(bytes)
    split = div(size, 2)
    <<first::binary-size(^split), second::binary>> = bytes
    chunks = if mode == :partial, do: [first], else: [first, second]
    observer = self()

    # Test instrumentation observes the independent sink even when the issuer
    # loses the report. Only a returned byte count can establish completion.
    receiver =
      Task.async(fn ->
        count =
          Enum.reduce(chunks, 0, fn chunk, total ->
            send(observer, {:synthetic_handoff, attempt, byte_size(chunk)})
            total + byte_size(chunk)
          end)

        if mode == :unknown, do: :report_lost, else: {:sink_report, attempt, count}
      end)

    case Task.await(receiver) do
      {:sink_report, ^attempt, count} = report ->
        send(observer, report)
        if count == size, do: :complete, else: :partial

      :report_lost ->
        :unknown
    end
  end

  # Both independent transactions resolve the current owner and exact projection.
  defp verified_export(subject, owner, credentials, id, token) do
    with {:ok, request} <- export_authorized(subject, owner, credentials, id, :ready),
         {:ok, raw} <- Base.url_decode64(token, padding: false),
         true <-
           byte_size(raw) == 32 and
             Plug.Crypto.secure_compare(request.capability_digest, digest(raw)),
         {:ok, projection} <- current_projection(request) do
      {:ok, request, projection}
    else
      {:error, :unavailable} = error -> error
      _ -> {:error, :denied}
    end
  end

  defp export_admission(subject, owner, credentials, id, token) do
    export_transaction(fn ->
      with {:ok, request, _} <- verified_export(subject, owner, credentials, id, token),
           {:ok, attempt} <-
             Ash.create(ExportAdmission, %{request_id: request.id},
               action: :admit,
               authorize?: false
             ) do
        {:ok, attempt}
      else
        {:error, :unavailable} = error -> error
        _ -> {:error, :denied}
      end
    end)
  end

  defp release_export(subject, owner, credentials, id, token) do
    export_transaction(fn ->
      with {:ok, request, projection} <- verified_export(subject, owner, credentials, id, token),
           {:ok, _} <-
             Ash.update(
               request,
               %{
                 state: :released,
                 capability_digest: nil,
                 projection_digest: nil,
                 released_at: DateTime.utc_now()
               },
               action: :change,
               authorize?: false
             ) do
        {:ok, projection}
      else
        {:error, :unavailable} = error -> error
        _ -> {:error, :denied}
      end
    end)
  end

  defp export_transaction(fun) do
    # A denied attempt can have a committed revocation. A failed owner
    # transaction must never be reported as an empty successful projection.
    case Ash.transact(Authority, fn -> {fun.()} end) do
      {:ok, {result}} -> result
      {:error, _} -> {:error, :unavailable}
    end
  end

  defp current_projection(request) do
    with {:ok, projection} <- export_projection(request.subject_id) do
      if DateTime.compare(request.expires_at, DateTime.utc_now()) == :gt and
           Plug.Crypto.secure_compare(request.projection_digest, digest(projection)) do
        {:ok, projection}
      else
        revoke_export(request)
        {:error, :denied}
      end
    end
  end

  defp export_authorized(subject, owner, credentials, id, state) do
    with {:ok, a} <- authorized(subject, credentials),
         true <- a.owner_id == owner,
         {:ok,
          %ExportRequest{subject_id: ^subject, authority_id: authority_id, state: ^state} =
            request} <-
           Ash.get(ExportRequest, id, authorize?: false),
         true <- authority_id == a.id and request.generation == a.generation,
         true <- Plug.Crypto.secure_compare(request.credential_digest, digest(credentials)) do
      {:ok, request}
    else
      _ -> {:error, :denied}
    end
  end

  defp export_projection(subject) do
    case events(subject) do
      {:ok, events} ->
        {:ok,
         events
         |> Enum.filter(
           &(&1.disposition == :active and is_nil(&1.field) and
               &1.value in ["synthetic-a", "synthetic-b"])
         )
         |> Enum.map(
           &Map.take(&1, [
             :id,
             :kind,
             :value,
             :parent_id,
             :effective_at,
             :version,
             :operation_at,
             :known_at
           ])
         )}

      _ ->
        {:error, :unavailable}
    end
  end

  defp digest(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))

  defp revoke_export(request) do
    Ash.update!(request, %{state: :revoked, capability_digest: nil, projection_digest: nil},
      action: :change,
      authorize?: false
    )
  end

  defp revoke_exports(subject) do
    with {:ok, requests} <-
           ExportRequest
           |> Ash.Query.filter(subject_id == ^subject and state in [:requested, :ready])
           |> Ash.read(authorize?: false) do
      Enum.each(requests, &revoke_export/1)
      :ok
    end
  end

  defp representations(subject) do
    Representation
    |> Ash.Query.filter(subject_id == ^subject)
    |> Ash.read(authorize?: false)
  end

  defp owner_action(subject, owner, fun) do
    transaction(fn ->
      case locked(subject) do
        {:ok, %Authority{owner_id: ^owner} = authority} -> fun.(authority)
        _ -> {:error, :denied}
      end
    end)
  end

  defp live_family(subject, root) do
    case family(subject, root) do
      {:ok, [%Event{disposition: :disposed} | _]} -> {:error, :denied}
      result -> result
    end
  end

  defp policy(subject, family) do
    Policy
    |> Ash.Query.filter(subject_id == ^subject and family_id == ^family)
    |> Ash.Query.sort(version: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(authorize?: false)
  end

  defp holds(subject, family) do
    Hold
    |> Ash.Query.filter(subject_id == ^subject and family_id == ^family and is_nil(released_at))
    |> Ash.read(authorize?: false)
  end

  defp family(subject, root) do
    with {:ok, events} <- events(subject),
         %Event{kind: :observation, parent_id: nil} <- Enum.find(events, &(&1.id == root)) do
      # Events arrive in version order and each parent is committed before its child.
      ids = Enum.reduce(events, MapSet.new([root]), &include_descendant/2)
      {:ok, Enum.filter(events, &MapSet.member?(ids, &1.id))}
    else
      _ -> {:error, :denied}
    end
  end

  defp include_descendant(event, ids) do
    if MapSet.member?(ids, event.parent_id), do: MapSet.put(ids, event.id), else: ids
  end

  defp equivalent?(%DateTime{} = left, %DateTime{} = right),
    do: DateTime.compare(left, right) == :eq

  defp equivalent?(left, right), do: left == right

  defp authorized(subject, %{session: session, right: right, purpose: purpose}) do
    case locked(subject) do
      {:ok,
       %Authority{
         session_id: ^session,
         right_id: ^right,
         purpose_id: ^purpose,
         suppressed: false,
         retired: false,
         purpose_active: true,
         closed_at: nil,
         deletion_request_id: nil,
         generation: g,
         reviewed_generation: g
       } = authority} ->
        {:ok, authority}

      _ ->
        {:error, :denied}
    end
  end

  defp authorized(_, _), do: {:error, :denied}

  defp locked(subject) do
    Authority
    |> Ash.Query.filter(subject_id == ^subject)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp events(subject) do
    Event
    |> Ash.Query.filter(subject_id == ^subject)
    |> Ash.Query.sort(version: :asc)
    |> Ash.read(authorize?: false)
  end

  defp transaction(fun) do
    case Ash.transact(Authority, fun) do
      {:ok, result} -> result
      {:error, _} -> {:error, :denied}
    end
  end
end
