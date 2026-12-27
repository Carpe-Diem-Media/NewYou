defmodule NewYou.FP004Lab do
  @moduledoc """
  Disposable TEST reference only. Registration and review simulate upstream
  fixture controls. No real grants, participant paths or Safety decisions.

  Transition guarantees cover this trusted wrapper only. The private :change
  action allows unrestricted fixture setup with authorization disabled.
  The verification flag is synthetic. Recovery matches the latest receipt on
  the locked subject/owner row. It expires with the 30-day closure window.
  Receipt issuance has no independent lifetime or immutable operation log.

  The harness is trusted to supply the registered owner identifier. Matching
  that identifier is not authentication: anyone who knows it can act as owner.

  The synthetic actor is the subject reporting on their own behalf. The
  reviewed generation and subject-scoped fingerprints identify the admitted
  session, right and purpose without copying bearer values into history.

  effective_at describes the assertion. operation_at and recorded_at describe
  processing before commit. Only committed versions order acceptance within
  this subject. A result inside an outer transaction is provisional. A later
  decision must establish its own observed version and use time; neither
  insertion time nor version proves that anyone relied on this assertion.
  """
  alias NewYou.FP004Lab.{
    Authority,
    DeletionInventory,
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
    rotate_credential(subject, owner, key, Ash.UUID.generate())
  end

  @doc "Inject a purpose collision without exposing session or right selection."
  def rotate(subject, owner, :purpose, candidate) do
    case Ecto.UUID.cast(candidate) do
      {:ok, purpose} -> rotate_credential(subject, owner, :purpose, purpose)
      :error -> {:error, :denied}
    end
  end

  defp rotate_credential(subject, owner, key, replacement) do
    issue(subject, owner, replacement, fn a, token ->
      if open?(a) and a.generation == a.reviewed_generation and
           (key != :purpose or (a.purpose_active and fresh_purpose?(a, token))) do
        rotation(a, key, token)
      end
    end)
  end

  defp fresh_purpose?(a, purpose),
    do: purpose != a.purpose_id and purpose not in a.used_purposes

  defp rotation(a, :purpose, replacement) do
    %{purpose_id: replacement, review_id: nil, used_purposes: [a.purpose_id | a.used_purposes]}
  end

  defp rotation(_, key, replacement),
    do: %{Map.fetch!(@credentials, key) => replacement, :review_id => nil}

  defp open?(a),
    do:
      not a.suppressed and not a.retired and is_nil(a.closed_at) and is_nil(a.deletion_request_id)

  defp issue(subject, owner, changes) do
    issue(subject, owner, Ash.UUID.generate(), changes)
  end

  defp issue(subject, owner, token, changes) do
    case change_authority(subject, owner, &changes.(&1, token)) do
      :ok -> {:ok, token}
      error -> error
    end
  end

  # A verified owner can narrow processing while the account is closed.
  def withdraw(subject, owner, purpose) do
    change_authority(subject, owner, fn a ->
      if a.purpose_active and not a.suppressed and not a.retired and
           Ecto.UUID.cast(purpose) == {:ok, a.purpose_id} do
        %{purpose_active: false, review_id: nil, used_purposes: [a.purpose_id | a.used_purposes]}
      end
    end)
  end

  def grant(subject, owner, purpose) do
    change_authority(subject, owner, fn a ->
      with true <- open?(a) and not a.purpose_active,
           {:ok, canonical} <- Ecto.UUID.cast(purpose),
           true <- fresh_purpose?(a, canonical) do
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
      not is_nil(a.closed_at) and within_window?(a.closed_at, DateTime.utc_now())
  end

  def within_window?(closed_at, now) do
    elapsed = DateTime.diff(now, closed_at, :microsecond)
    elapsed >= 0 and elapsed < 30 * 86_400 * 1_000_000
  end

  def invalidate_review(subject, owner),
    do:
      change_authority(subject, owner, fn a -> %{generation: a.generation + 1, review_id: nil} end)

  def review(subject, owner),
    do:
      change_authority(subject, owner, fn a ->
        # An independent suppression must not strand a fenced deletion.
        unless a.retired or (a.suppressed and is_nil(a.deletion_request_id)),
          do: %{reviewed_generation: a.generation}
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
    transaction(fn -> record(subject, credentials, input, :generic) end)
  end

  @doc "Observations are independent. Replacements and retractions require a live parent ID."
  def save_intake(subject, credentials, input) do
    intake_transaction(fn -> record(subject, credentials, input, :intake) end)
  end

  @doc "Derive synthetic participation progress from current accepted events."
  def progress(subject, credentials, catalogue) do
    intake_transaction(fn ->
      with {:ok, authority} <- authorized(subject, credentials),
           {:ok, history} <- events(subject) do
        Intake.status(active(history), catalogue, activation(authority, history))
      end
    end)
  end

  def history(subject, credentials) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, all} <- events(subject),
           do: {:ok, active(all)}
    end)
  end

  @doc "Authorized TEST form view; basis includes erased history but returns only active assertions."
  def form_snapshot(subject, credentials, operation) do
    with true <- NewYou.Repo.in_transaction?(),
         {:ok, a} <- authorized(subject, credentials),
         {:ok, history} <- events(subject) do
      visible = active(history)

      head =
        case List.last(history) do
          nil -> 0
          event -> event.version
        end

      scope = digest({subject, a.generation, a.session_id, a.right_id, a.purpose_id})
      revision = {head, Enum.map(visible, & &1.id)}
      basis = Base.url_encode64(digest({scope, revision}), padding: false)
      reserved? = Enum.any?(history, &(&1.operation_id == operation))
      {:ok, visible, {basis, scope}, reserved?}
    else
      {:error, :denied} -> {:error, :denied}
      _ -> {:error, :unavailable}
    end
  end

  @doc "An ephemeral TEST revision, usable inside the caller's transaction only."
  def fixture_basis(subject, credentials) do
    case observe_fixture_basis(subject, credentials) do
      {:ok, :empty} -> {:error, :denied}
      result -> result
    end
  end

  @doc "An existing observer can detect loss of the last active family under the owner lock."
  def observe_fixture_basis(subject, credentials) do
    with true <- NewYou.Repo.in_transaction?(),
         {:ok, a} <- authorized(subject, credentials),
         {:ok, history} <- events(subject),
         [_ | _] = ids <- Enum.map(active(history), & &1.id) do
      # The append-only version includes tombstones. Restoring the visible ID
      # list by disposing a later event must never revive the earlier basis.
      {:ok, {a.generation, {List.last(history).version, ids}}}
    else
      [] -> {:ok, :empty}
      {:error, _} = error -> error
      _ -> {:error, :denied}
    end
  end

  defp active(events), do: Enum.filter(events, &(&1.disposition == :active))

  @fields [:operation_id, :kind, :value, :parent_id, :effective_at]

  @intake_fields @fields ++ [:field, :activation_id]

  defp record(subject, credentials, input, scope) do
    with {:ok, authority} <- authorized(subject, credentials),
         {:ok, events} <- events(subject),
         {:ok, attrs} <- payload(input, scope) do
      case Enum.find(events, &(&1.operation_id == attrs.operation_id)) do
        nil ->
          reserve_event(authority, attrs, events)

        existing ->
          replay(existing, attrs)
      end
    end
  end

  defp reserve_event(authority, attrs, events) do
    receipt = NewYou.FP004Lab.FormReceipt.for_operation(authority.subject_id, attrs.operation_id)

    case Ash.exists(receipt, authorize?: false) do
      {:ok, true} -> {:error, :replay_mismatch}
      {:ok, false} -> append_active(authority, attrs, events) |> remember_trigger(authority)
      {:error, _} = error -> error
    end
  end

  defp payload(%{operation_id: op, effective_at: %DateTime{}} = input, scope)
       when is_binary(op) do
    # Both interfaces share operation identity, including nil field and activation on generic writes.
    attrs = Map.merge(%{parent_id: nil, value: nil, field: nil, activation_id: nil}, input)

    with [] <- Map.keys(input) -- allowed_keys(scope),
         {:ok, ^op} <- Ecto.UUID.cast(op),
         true <- scope == :generic or attrs.field in Intake.fields(),
         true <- valid_payload?(attrs) do
      {:ok, attrs}
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp payload(_, _), do: {:error, :invalid_payload}

  defp allowed_keys(:generic), do: @fields
  defp allowed_keys(:intake), do: @intake_fields

  defp valid_payload?(%{kind: :retraction, value: nil}), do: true

  defp valid_payload?(%{kind: kind, field: nil, value: value})
       when kind in [:observation, :correction],
       do: value in ["synthetic", "synthetic-a", "synthetic-b"]

  defp valid_payload?(%{kind: kind, field: field, value: value})
       when kind in [:observation, :correction],
       do: Intake.allowed?(field, value)

  defp valid_payload?(_), do: false

  # A family's disposition may hide the last trigger transition. Keep its
  # identity under the subject lock so an older form can never become current.
  defp remember_trigger({:ok, %{field: :conditional_trigger} = event}, authority) do
    with {:ok, _} <-
           Ash.update(authority, %{trigger_transition_id: event.id},
             action: :change,
             authorize?: false
           ) do
      {:ok, event}
    end
  end

  defp remember_trigger(result, _authority), do: result

  defp activation(authority, events) do
    last = Enum.find(events, &(&1.id == authority.trigger_transition_id))
    Intake.activation_id(active(events), last)
  end

  defp valid_activation?(%{field: :conditional_detail, activation_id: id}, authority, events),
    do: is_binary(id) and id == activation(authority, events)

  defp valid_activation?(attrs, _authority, _events), do: is_nil(attrs.activation_id)

  defp replay(%{disposition: state}, _) when state != :active, do: {:error, :denied}

  defp replay(existing, attrs) do
    if Enum.all?(attrs, fn {key, val} -> equivalent?(Map.fetch!(existing, key), val) end),
      do: {:ok, existing},
      else: {:error, :replay_mismatch}
  end

  defp append_active(authority, attrs, events) do
    if Enum.any?(events, &(&1.id == attrs.parent_id and &1.disposition != :active)),
      do: {:error, :denied},
      else: append(authority, attrs, events)
  end

  defp append(authority, attrs, events) do
    if valid_activation?(attrs, authority, events) and valid_parent?(attrs, events) do
      Ash.create(
        Event,
        Map.merge(attrs, %{
          subject_id: authority.subject_id,
          reviewed_generation: authority.reviewed_generation,
          session_ref: fingerprint(authority, :session),
          right_ref: fingerprint(authority, :right),
          purpose_ref: fingerprint(authority, :purpose),
          version: length(events) + 1,
          operation_at: DateTime.utc_now()
        }),
        action: :record,
        authorize?: false
      )
    else
      {:error, :invalid_lineage}
    end
  end

  defp fingerprint(authority, key) do
    credential = Map.fetch!(authority, Map.fetch!(@credentials, key))

    :crypto.hash(:sha256, [authority.subject_id, Atom.to_string(key), credential])
    |> Base.encode16()
  end

  defp valid_parent?(%{kind: :observation, parent_id: parent}, _), do: is_nil(parent)

  defp valid_parent?(%{parent_id: parent} = attrs, events) do
    Enum.any?(
      events,
      &(&1.id == parent and &1.kind != :retraction and &1.disposition == :active and
          &1.field == attrs.field and
          &1.activation_id == attrs.activation_id)
    ) and
      not Enum.any?(events, &(&1.parent_id == parent))
  end

  # Only the fixture owner can make a version effective. No real category or
  # duration is inferred. A stale command cannot overwrite a newer decision.
  def set_policy(subject, owner, family, mode, :fixture_basis, purpose, expected)
      when mode in [:remove, :restricted] and is_integer(expected) and expected >= 0 do
    owner_action(subject, owner, fn authority ->
      with true <- valid_basis?(mode, purpose),
           {:ok, members} <- live_family(subject, family),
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
        |> issue_version(members)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def set_policy(_, _, _, _, _, _, _), do: {:error, :denied}

  defp policy_version(nil), do: 0
  defp policy_version(policy), do: policy.version

  defp issue_version({:ok, policy}, members) do
    if policy.mode == :restricted, do: protect(members)
    {:ok, policy.version}
  end

  defp issue_version(_, _), do: {:error, :denied}

  # Removal alone is pending. A hold or restriction closes ordinary access
  # immediately. Release never reopens it or overwrites an applied disposition.
  defp protect(members) do
    members |> active() |> update_family(%{disposition: :protected})
  end

  defp valid_basis?(:remove, nil), do: true
  defp valid_basis?(:restricted, id), do: match?({:ok, ^id}, Ecto.UUID.cast(id))
  defp valid_basis?(_, _), do: false

  def place_hold(subject, owner, family, :fixture_review, id, %DateTime{} = review) do
    owner_action(subject, owner, fn authority ->
      with {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, members} <- live_family(subject, family),
           {:ok, existing} <- Ash.get(Hold, id, authorize?: false, not_found_error?: false),
           {:ok, ^id} <- ensure_hold(existing, authority, family, id, review) do
        protect(members)
        {:ok, id}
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

  @doc """
  Disposes synthetic content only. Subject, operation and parent identifiers,
  event kind, source, versions and timestamps remain linked tombstone evidence
  for replay and lineage checks. This does not establish anonymisation.
  """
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

  defp apply_disposition(members, policy, holds) do
    if Enum.any?(members, &(&1.disposition == :disposed)) do
      verify_disposal(members, policy, holds)
    else
      transition(members, policy, holds)
    end
  end

  defp verify_disposal(members, %Policy{mode: :remove, version: version}, []) do
    if Enum.all?(members, &complete_tombstone?(&1, version)),
      do: {:ok, :already_disposed},
      else: {:error, :denied}
  end

  defp verify_disposal(_, _, _), do: {:error, :denied}

  defp complete_tombstone?(event, version) do
    event.disposition == :disposed and event.disposition_version == version and
      is_nil(event.value) and is_nil(event.field) and is_nil(event.activation_id) and
      match?(%DateTime{}, event.disposed_at)
  end

  defp transition(members, policy, holds) do
    state =
      cond do
        holds != [] -> :deferred
        policy.mode == :restricted -> :restricted
        true -> :disposed
      end

    attrs = %{disposition: state, disposition_version: policy.version}

    attrs =
      if state == :disposed,
        do:
          Map.merge(attrs, %{
            value: nil,
            field: nil,
            activation_id: nil,
            disposed_at: DateTime.utc_now()
          }),
        else: attrs

    update_family(members, attrs)
    if state == :deferred, do: {:ok, :deferred}, else: :ok
  end

  defp update_family([], _attrs), do: :ok

  defp update_family(members, attrs) do
    # Parent and child lineage keys must change in the same SQL statement.
    ids = Enum.map(members, & &1.id)

    Event
    |> Ash.Query.filter(id in ^ids)
    |> Ash.bulk_update!(:disposition, attrs, strategy: :atomic, authorize?: false)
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
    with {:ok, events} <- events(a.subject_id),
         {:ok, copies} <- representations(a.subject_id),
         :ok <- revoke_exports(a.subject_id),
         {:ok, request} <-
           Ash.create(
             DeletionRequest,
             %{
               id: id,
               subject_id: a.subject_id,
               authority_id: a.id,
               generation: g,
               event_ids: ids(events),
               copy_ids: ids(copies),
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

  defp within_deletion_window?(requested_at, now),
    do: DateTime.compare(now, DateTime.add(requested_at, 14, :day)) == :lt

  def cancel_deletion(subject, owner, id, verified, clock \\ &DateTime.utc_now/0)

  def cancel_deletion(subject, owner, id, true, clock) do
    owner_action(subject, owner, fn a ->
      now = clock.()

      with {:ok,
            %DeletionRequest{subject_id: ^subject, authority_id: authority_id, state: :requested} =
              request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <-
             authority_id == a.id and a.deletion_request_id == id and
               a.generation == a.reviewed_generation and
               within_deletion_window?(request.requested_at, now),
           {:ok, _} <-
             Ash.update(request, %{state: :cancelled, cancelled_at: now},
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

  def cancel_deletion(_, _, _, _, _), do: {:error, :denied}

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

  defp ids(rows), do: Enum.sort(Enum.map(rows, & &1.id))

  @doc "Renew only the fenced request after the owner reviews the current generation."
  def reauthorize_deletion(subject, owner, id, generation) do
    owner_action(subject, owner, fn a ->
      with true <- a.deletion_request_id == id and not a.retired,
           true <- a.generation == generation and a.reviewed_generation == generation,
           {:ok, %DeletionRequest{subject_id: ^subject} = request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <- request.authority_id == a.id and request.state in [:requested, :pending],
           {:ok, events} <- events(subject),
           {:ok, copies} <- representations(subject),
           true <- ids(events) == request.event_ids and ids(copies) == request.copy_ids do
        renew_generation(request, generation)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  # A lost reply must not invalidate fresh evidence on retry.
  defp renew_generation(%{generation: generation} = request, generation),
    do: {:ok, request.inventory_version}

  defp renew_generation(request, generation) do
    version = request.inventory_version + 1

    Ash.update!(
      request,
      %{generation: generation, inventory_version: version, confirmed_version: nil},
      action: :reauthorize,
      authorize?: false
    )

    {:ok, version}
  end

  # The synthetic owner reports its own inventory, including an explicit empty list.
  def confirm_inventory(subject, owner, id, version, copy_ids) do
    current_request(subject, owner, id, version, fn request ->
      if inventory_ids?(copy_ids) and Enum.sort(copy_ids) == request.copy_ids do
        Ash.update!(request, %{confirmed_version: version}, action: :change, authorize?: false)
        :ok
      else
        {:error, :denied}
      end
    end)
  end

  defp inventory_ids?([]), do: true

  defp inventory_ids?([id | rest]) when is_binary(id) do
    match?({:ok, ^id}, Ecto.UUID.cast(id)) and inventory_ids?(rest)
  end

  defp inventory_ids?(_), do: false

  def invalidate_inventory(subject, owner, id, version) do
    current_request(subject, owner, id, version, fn request ->
      Ash.update!(request, %{inventory_version: version + 1, confirmed_version: nil},
        action: :change,
        authorize?: false
      )

      :ok
    end)
  end

  defp current_request(subject, owner, id, version, fun) do
    owner_action(subject, owner, fn a ->
      with true <- a.deletion_request_id == id and a.generation == a.reviewed_generation,
           {:ok, %DeletionRequest{subject_id: ^subject, inventory_version: ^version} = request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <-
             request.authority_id == a.id and request.generation == a.generation and
               request.state in [:requested, :pending] do
        fun.(request)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def ack_representation(subject, owner, id, copy_id, version),
    do: record_copy(subject, owner, id, copy_id, version, :ack)

  def dispose_representation(subject, owner, id, copy_id, version, result)
      when result in [:failed, :retired],
      do: record_copy(subject, owner, id, copy_id, version, result)

  defp record_copy(subject, owner, id, copy_id, version, result) do
    current_request(subject, owner, id, version, fn request ->
      with true <- request.state == :pending and copy_id in request.copy_ids,
           {:ok, %Representation{subject_id: ^subject} = copy} <-
             Ash.get(Representation, copy_id, authorize?: false),
           %{} = attrs <- copy_change(copy, id, version, result) do
        Ash.update!(copy, attrs, action: :record_evidence, authorize?: false)
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp copy_change(copy, id, version, :ack) do
    status = if copy.status == :registered, do: :unresolved, else: copy.status
    %{ack_request_id: id, ack_version: version, status: status}
  end

  defp copy_change(%{ack_request_id: id, ack_version: version}, id, version, :retired),
    do: %{status: :retired, payload: nil, retired_version: version}

  defp copy_change(
         %{ack_request_id: id, ack_version: version, status: status},
         id,
         version,
         :failed
       )
       when status != :retired,
       do: %{status: :failed}

  defp copy_change(_, _, _, _), do: nil

  def execute_deletion(subject, owner, id, clock \\ &DateTime.utc_now/0) do
    owner_action(subject, owner, fn a ->
      with {:ok, %DeletionRequest{subject_id: ^subject, authority_id: authority_id} = request} <-
             Ash.get(DeletionRequest, id, authorize?: false),
           true <- authority_id == a.id and a.deletion_request_id == id do
        execute_request(a, request, clock.())
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp execute_request(_, %DeletionRequest{state: :completed}, _), do: {:ok, :completed}
  defp execute_request(_, %DeletionRequest{state: :cancelled}, _), do: {:error, :denied}

  defp execute_request(a, request, _)
       when a.generation != a.reviewed_generation or request.generation != a.generation,
       do: {:error, :denied}

  defp execute_request(a, request, now) do
    if request.state == :pending or
         not within_deletion_window?(request.requested_at, now) do
      reconcile_request(a, request, now)
    else
      {:error, :denied}
    end
  end

  defp reconcile_request(a, request, now) do
    with :ok <- revoke_exports(a.subject_id),
         {:ok, request} <- start_execution(request, now),
         {:ok, all} <- events(a.subject_id),
         {:ok, registered} <- representations(a.subject_id),
         {:ok, plan} <-
           DeletionInventory.plan(request, all, registered, &policy(a.subject_id, &1)),
         :ok <- delete_families(a.subject_id, plan),
         {:ok, verified} <- events(a.subject_id),
         {:ok, copies} <- representations(a.subject_id) do
      # Check persisted evidence, not the return value of a disposition command.
      if request.confirmed_version == request.inventory_version and
           DeletionInventory.matches?(request, verified, copies) and
           Enum.all?(copies, &retired_copy?(&1, request)) and verified_families?(a, verified) do
        Ash.update!(request, %{state: :completed, completed_at: now},
          action: :change,
          authorize?: false
        )

        Ash.update!(a, %{retired: true, suppressed: true}, action: :change, authorize?: false)
        {:ok, :completed}
      else
        {:ok, :pending}
      end
    else
      :pending -> {:ok, :pending}
      {:error, _} = error -> error
    end
  end

  defp retired_copy?(copy, request) do
    copy.ack_request_id == request.id and copy.ack_version == request.inventory_version and
      copy.retired_version == request.inventory_version and copy.status == :retired and
      is_nil(copy.payload)
  end

  defp verified_families?(a, events) do
    roots = Enum.filter(events, &(&1.kind == :observation and is_nil(&1.parent_id)))
    verified = Enum.flat_map(roots, &verified_members(a, &1.id))
    ids(verified) == ids(events)
  end

  defp verified_members(a, root) do
    with {:ok, members} <- family(a.subject_id, root),
         {:ok, %Policy{} = policy} <- policy(a.subject_id, root),
         true <- policy.authority_id == a.id,
         {:ok, []} <- holds(a.subject_id, root),
         true <- Enum.all?(members, &matches_policy?(&1, policy)) do
      members
    else
      _ -> []
    end
  end

  defp matches_policy?(
         %{
           disposition_version: v,
           disposition: :disposed,
           value: nil,
           field: nil,
           disposed_at: at
         },
         %{version: v, mode: :remove}
       ),
       do: not is_nil(at)

  defp matches_policy?(
         %{
           disposition_version: v,
           disposition: :restricted,
           disposed_at: nil,
           kind: kind,
           value: value
         },
         %{version: v, mode: :restricted, purpose_id: purpose}
       ),
       do: not is_nil(purpose) and kind == :retraction == is_nil(value)

  defp matches_policy?(_, _), do: false

  defp start_execution(%DeletionRequest{state: :requested} = request, now),
    do:
      Ash.update(request, %{state: :pending, executed_at: now},
        action: :change,
        authorize?: false
      )

  defp start_execution(request, _), do: {:ok, request}

  defp delete_families(subject, plan) do
    Enum.reduce_while(plan, :ok, fn {root, policy}, :ok ->
      case delete_family(subject, root, policy) do
        :ok -> {:cont, :ok}
        {:ok, :deferred} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp delete_family(subject, root, policy) do
    with {:ok, members} <- family(subject, root.id),
         {:ok, holds} <- holds(subject, root.id) do
      apply_disposition(members, policy, holds)
    else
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
      with {:ok, ^subject} when is_binary(subject) <- Ecto.UUID.cast(subject),
           {:ok, a} <- authorized(subject, credentials),
           true <- a.owner_id == owner and DateTime.compare(expires_at, DateTime.utc_now()) == :gt,
           {:ok, projection} <- export_projection(subject) do
        request =
          Ash.create!(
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
          )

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
           {:ok, _, _} <- current_projection(request, &DateTime.utc_now/0) do
        token = :crypto.strong_rand_bytes(32)

        Ash.update!(
          request,
          %{
            state: :ready,
            capability_digest: digest(token)
          },
          action: :change,
          authorize?: false
        )

        {:ok, Base.url_encode64(token, padding: false)}
      end
    end)
  end

  @doc """
  Consumes one internal authorization. `:released` and `released_at` record
  that commit only. The synthetic sink separately rechecks current policy
  and holds the authority lock through handoff. This result establishes
  neither receipt nor permission to send later. Recovery must never restore
  a spent or revoked capability.

  Release samples the trusted TEST clock under the lock after verifying
  the projection. The same instant must precede expiry and is recorded on commit.
  """
  def export_release(subject, owner, credentials, id, token, clock \\ &DateTime.utc_now/0)

  def export_release(subject, owner, credentials, id, token, clock) when is_binary(token) do
    with {:ok, _, projection} <-
           admitted_release({subject, owner, credentials, id, token}, :projection, [], clock) do
      {:ok, projection}
    end
  end

  def export_release(_, _, _, _, _, _), do: {:error, :denied}

  # Only the local sink can report a handoff. Callers never receive its projection.
  def export_observe(subject, owner, credentials, id, token, mode, hooks \\ [])
      when is_binary(token) and mode in [:none, :partial, :complete, :unknown] do
    with {:ok, attempt, _} <-
           admitted_release(
             {subject, owner, credentials, id, token},
             mode,
             hooks,
             &DateTime.utc_now/0
           ) do
      {:ok, attempt}
    end
  end

  defp admitted_release({subject, owner, credentials, id, token} = context, mode, hooks, clock) do
    with false <- NewYou.Repo.in_transaction?(),
         {:ok, attempt} <- export_admission(subject, owner, credentials, id, token),
         :ok <- hook(hooks, :after_admission, attempt),
         {:ok, released, projection} <- release_export(context, attempt, mode, clock) do
      if mode == :projection do
        {:ok, attempt.id, projection}
      else
        :ok = hook(hooks, :after_release, released)
        handoff(context, released, mode, hooks)
      end
    else
      true -> {:error, :denied}
      error -> error
    end
  end

  defp hook(hooks, name, attempt), do: Keyword.get(hooks, name, fn _ -> :ok end).(attempt.id)

  defdelegate recover_unknown(id), to: ExportAudit

  # Release has already spent the capability. Rebuild the same projection
  # under the authority lock and keep it through the last synchronous count.
  defp handoff({subject, owner, credentials, id, _}, attempt, mode, hooks) do
    export_transaction(fn ->
      with {:ok, request} <- export_authorized(subject, owner, credentials, id, :released),
           {:ok, projection} <- export_projection(subject),
           true <- bound?(attempt, request, owner, credentials, projection) do
        observe_sink(attempt, mode, projection, request.expires_at, hooks)
      else
        {:error, :unavailable} = error -> error
        _ -> deny(attempt, :handoff_denied)
      end
    end)
  end

  defp bound?(attempt, request, owner, credentials, projection) do
    attempt.request_id == request.id and
      attempt.binding ==
        ExportAudit.binding(request, owner, credentials.purpose, digest(projection))
  end

  defp observe_sink(attempt, mode, projection, expires_at, hooks) do
    # A separate connection commits the recovery marker before any byte.
    # If the observer rolls back, recovery can lock authority and see :pending.
    pending =
      Task.async(fn ->
        attempt |> transition(:pending) |> Ash.update(authorize?: false)
      end)
      |> Task.await()

    case pending do
      {:ok, pending} ->
        if DateTime.compare(expires_at, DateTime.utc_now()) == :gt do
          outcome = sink(pending, mode, projection, hooks)
          :ok = hook(hooks, :after_handoff, pending)
          observe!(pending, outcome)
          {:ok, attempt.id, []}
        else
          deny(pending, :handoff_denied)
        end

      {:error, _} ->
        observe!(attempt, :marker_failed)
        {:error, :unavailable}
    end
  end

  defp observe!(attempt, outcome) do
    Ash.create!(ExportObservation, %{admission_id: attempt.id, kind: :initial, outcome: outcome},
      action: :record,
      authorize?: false
    )

    advance!(attempt, if(outcome in [:unknown, :marker_failed], do: outcome, else: :observed))
  end

  # An expired worker or a delayed marker write cannot overwrite recovery.
  defp transition(attempt, phase) do
    attempt
    |> Ash.Changeset.for_update(:advance, %{phase: phase}, authorize?: false)
    |> Ash.Changeset.filter(phase: attempt.phase)
  end

  defp advance!(attempt, phase),
    do: attempt |> transition(phase) |> Ash.update!(authorize?: false)

  defp deny(attempt, phase) do
    advance!(attempt, phase)
    {:error, :denied}
  end

  # Count in the lock-owning process so no detached sender can outlive it.
  defp sink(attempt, mode, projection, hooks) do
    bytes = :erlang.term_to_binary(projection)
    size = byte_size(bytes)
    split = div(size, 2)
    <<first::binary-size(^split), second::binary>> = bytes

    chunks =
      case mode do
        :none -> []
        :partial -> [first]
        _ -> [first, second]
      end

    observed_lengths =
      Enum.map(chunks, fn chunk ->
        length = byte_size(chunk)
        send(self(), {:synthetic_handoff, attempt.id, length})
        length
      end)

    count = Enum.sum(observed_lengths)

    if mode == :unknown do
      :unknown
    else
      issue_sink_observation(attempt, count, size)

      # A test can request a second independent reading of the completed
      # handoff, not choose a count, an identity, or run the handoff again.
      if Keyword.get(hooks, :sample_completed_sink_again) == true do
        issue_sink_observation(attempt, Enum.sum(observed_lengths), size)
      end

      if count > 0, do: send(self(), {:sink_report, attempt.id, count})
      ExportAudit.outcome(count, size)
    end
  end

  defp issue_sink_observation(attempt, count, size) do
    receipt = Ecto.UUID.generate()

    proof =
      Phoenix.Token.sign(
        NewYouWeb.Endpoint,
        "fp004-sink",
        {attempt.id, attempt.binding, receipt, count, size}
      )

    send(self(), {:sink_evidence, attempt.id, proof})
  end

  # Both independent transactions resolve the current owner and exact projection.
  defp verified_export(subject, owner, credentials, id, token, clock) do
    with {:ok, request} <- export_authorized(subject, owner, credentials, id, :ready),
         {:ok, raw} <- Base.url_decode64(token, padding: false),
         true <-
           byte_size(raw) == 32 and
             Plug.Crypto.secure_compare(request.capability_digest, digest(raw)),
         {:ok, projection, authorized_at} <- current_projection(request, clock) do
      {:ok, request, projection, authorized_at}
    else
      {:error, :unavailable} = error -> error
      _ -> {:error, :denied}
    end
  end

  defp export_admission(subject, owner, credentials, id, token) do
    export_transaction(fn ->
      with {:ok, request, _, _} <-
             verified_export(subject, owner, credentials, id, token, &DateTime.utc_now/0),
           {:ok, attempt} <-
             Ash.create(
               ExportAdmission,
               %{
                 request_id: request.id,
                 binding:
                   ExportAudit.binding(
                     request,
                     owner,
                     credentials.purpose,
                     request.projection_digest
                   )
               },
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

  defp release_export({subject, owner, credentials, id, token}, attempt, mode, clock) do
    export_transaction(fn ->
      with {:ok, request, projection, authorized_at} <-
             verified_export(subject, owner, credentials, id, token, clock),
           true <- bound?(attempt, request, owner, credentials, projection) do
        Ash.update!(
          request,
          %{
            state: :released,
            capability_digest: nil,
            projection_digest: nil,
            released_at: authorized_at
          },
          action: :change,
          authorize?: false
        )

        {:ok, mark_release!(attempt, mode), projection}
      else
        {:error, :unavailable} = error -> error
        _ -> deny(attempt, :release_denied)
      end
    end)
  end

  defp mark_release!(attempt, :projection), do: observe!(attempt, :unknown)
  defp mark_release!(attempt, _mode), do: advance!(attempt, :released)

  defp export_transaction(fun) do
    # A denied attempt can have a committed revocation. A failed owner
    # transaction must never be reported as an empty successful projection.
    case Ash.transact(Authority, fn -> {fun.()} end) do
      {:ok, {result}} -> result
      {:error, _} -> {:error, :unavailable}
    end
  rescue
    # Ash bang cleanup and database exceptions unwind the transaction first.
    # A rolled-back denial carries no evidence of committed revocation.
    _error in [
      Ash.Error.Unknown,
      Ash.Error.Invalid,
      Ash.Error.Framework,
      Postgrex.Error,
      DBConnection.ConnectionError
    ] ->
      {:error, :unavailable}
  end

  # Expiry is lazy. Dormant digests remain until an authorized attempt or
  # invalidation. First use checks the persisted deadline even after restart.
  defp current_projection(request, clock) do
    with {:ok, projection} <- export_projection(request.subject_id) do
      matches = Plug.Crypto.secure_compare(request.projection_digest, digest(projection))
      now = clock.()

      if matches and DateTime.compare(now, request.expires_at) == :lt do
        {:ok, projection, now}
      else
        revoke_export(request)
        {:error, :denied}
      end
    end
  end

  defp export_authorized(subject, owner, credentials, id, state) do
    with {:ok, ^subject} when is_binary(subject) <- Ecto.UUID.cast(subject),
         {:ok, a} <- authorized(subject, credentials),
         true <- a.owner_id == owner,
         {:ok, uuid} when is_binary(uuid) <- Ecto.UUID.cast(id),
         %ExportRequest{subject_id: ^subject, authority_id: authority_id, state: ^state} = request <-
           Ash.get!(ExportRequest, uuid, authorize?: false, not_found_error?: false),
         true <- authority_id == a.id and request.generation == a.generation,
         true <- Plug.Crypto.secure_compare(request.credential_digest, digest(credentials)) do
      {:ok, request}
    else
      {:error, :unavailable} = error -> error
      _ -> {:error, :denied}
    end
  end

  defp export_history(events) do
    eligible =
      events
      |> active()
      |> Enum.filter(&(is_nil(&1.field) and &1.value in ["synthetic-a", "synthetic-b"]))
      |> MapSet.new(& &1.id)

    {visible, hidden} =
      Enum.split_with(events, fn event ->
        MapSet.member?(eligible, event.id) or
          (event.disposition == :active and event.kind == :retraction and
             MapSet.member?(eligible, event.parent_id))
      end)

    parents_with_hidden_children = MapSet.new(hidden, & &1.parent_id)

    Enum.map(visible, fn event ->
      row =
        Map.take(event, [
          :id,
          :kind,
          :value,
          :parent_id,
          :effective_at,
          :version,
          :operation_at,
          :recorded_at
        ])

      row =
        if event.parent_id && not MapSet.member?(eligible, event.parent_id) do
          Map.merge(row, %{parent_id: nil, parent_gap: true})
        else
          row
        end

      if MapSet.member?(parents_with_hidden_children, event.id) do
        Map.put(row, :child_gap, true)
      else
        row
      end
    end)
  end

  defp export_projection(subject) do
    # This fixture excludes pending removal from export even while ordinary
    # history remains active. A hold alone is fenced by the active filter.
    policies =
      Policy |> Ash.Query.filter(subject_id == ^subject) |> Ash.Query.select([:family_id])

    with {:ok, events} <- events(subject),
         {:ok, decisions} <- Ash.read(policies, authorize?: false) do
      roots = MapSet.new(decisions, & &1.family_id)
      excluded = Enum.reduce(events, roots, &include_descendant/2)

      {:ok,
       events
       |> Enum.reject(&MapSet.member?(excluded, &1.id))
       |> export_history()}
    else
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

  @doc "Checks account closure and deletion inside the dependent TEST transaction. Never grants Health access."
  @spec account_open(String.t()) :: :ok | {:error, :denied}
  def account_open(subject) do
    with true <- Ash.DataLayer.in_transaction?(Authority),
         {:ok, %Authority{} = authority} <- locked(subject),
         true <- open?(authority) do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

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

      {:error, :lock_order} = error ->
        error

      {:error, _} ->
        {:error, :unavailable}

      _ ->
        {:error, :denied}
    end
  end

  defp authorized(_, _), do: {:error, :denied}

  defp locked(subject) do
    # PostgreSQL clears the local marker at transaction end, including rollback.
    case NewYou.Repo.query!("SELECT current_setting('fp004.scope_locked', true)") do
      %{rows: [["yes"]]} ->
        {:error, :lock_order}

      _ ->
        Authority
        |> Ash.Query.filter(subject_id == ^subject)
        |> Ash.Query.lock(:for_update)
        |> Ash.read_one(authorize?: false)
    end
  end

  defp events(subject) do
    Event
    |> Ash.Query.filter(subject_id == ^subject)
    |> Ash.Query.sort(version: :asc)
    |> Ash.read(authorize?: false)
  end

  defp intake_transaction(fun) do
    # Preserve expected pre-write rejections. Ash wraps rollback reasons in Ash.Error.
    operation = fn ->
      case fun.() do
        {:error, reason}
        when reason in [:invalid_payload, :invalid_lineage, :replay_mismatch, :invalid_catalogue] ->
          {:rejected, reason}

        result ->
          result
      end
    end

    case transaction(operation) do
      {:rejected, reason} -> {:error, reason}
      result -> result
    end
  end

  defp transaction(fun) do
    case Ash.transact(Authority, fun) do
      {:ok, result} -> result
      {:error, _} -> {:error, :denied}
    end
  end
end
