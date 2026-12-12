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
  alias NewYou.FP004Lab.{Authority, Event, Intake}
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

  defp open?(a), do: not a.suppressed and not a.retired and is_nil(a.closed_at)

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
      if a.purpose_active and a.purpose_id == purpose and not a.suppressed and
           not a.retired,
         do: %{purpose_active: false, review_id: nil, used_purposes: [purpose | a.used_purposes]}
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
    not a.suppressed and not a.retired and not is_nil(a.closed_at) and
      within_window?(a.closed_at, DateTime.utc_now())
  end

  def within_window?(closed_at, now) do
    DateTime.diff(now, closed_at, :microsecond) < 30 * 86_400 * 1_000_000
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
            purpose_active: true,
            generation: g,
            reviewed_generation: g
          } = a} <-
           locked(subject),
         {:ok, []} <- events(subject) do
      {:ok, a}
    else
      _ -> {:error, :denied}
    end
  end

  defp change_authority(subject, owner, fun) do
    transaction(fn ->
      with {:ok, %Authority{owner_id: ^owner} = a} <- locked(subject),
           attrs when is_map(attrs) <- fun.(a),
           {:ok, _} <- Ash.update(a, attrs, action: :change, authorize?: false) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def write(subject, credentials, input) do
    transaction(fn ->
      with {:ok, authority} <- authorized(subject, credentials),
           {:ok, events} <- events(subject) do
        record(authority, input, events)
      end
    end)
  end

  @doc "Observations are independent. Replacements and retractions require a live parent ID."
  def save_intake(subject, credentials, input) do
    intake_transaction(fn ->
      with {:ok, authority} <- authorized(subject, credentials),
           {:ok, history} <- events(subject) do
        record_intake(authority, input, history)
      end
    end)
  end

  @doc "Derive synthetic participation progress from current accepted events."
  def progress(subject, credentials, catalogue) do
    intake_transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials),
           {:ok, history} <- events(subject) do
        Intake.status(history, catalogue)
      end
    end)
  end

  defp record_intake(
         authority,
         %{operation_id: op, field: field, kind: kind, effective_at: %DateTime{}} =
           input,
         history
       )
       when is_binary(op) and kind in [:observation, :correction, :retraction] do
    with [] <-
           Map.keys(input) --
             [:operation_id, :field, :value, :kind, :effective_at, :parent_id, :activation_id],
         {:ok, ^op} <- Ecto.UUID.cast(op),
         true <- Intake.allowed?(field, kind, Map.get(input, :value)) do
      attrs =
        input
        |> Map.put_new(:value, nil)
        |> Map.put_new(:parent_id, nil)
        |> Map.put_new(:activation_id, nil)

      case Enum.find(history, &(&1.operation_id == op)) do
        nil -> append_intake(authority, attrs, history)
        existing -> replay(existing, attrs)
      end
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp record_intake(_, _, _), do: {:error, :invalid_payload}

  defp append_intake(authority, attrs, history) do
    valid_activation =
      case attrs do
        %{field: :conditional_detail, activation_id: id} ->
          is_binary(id) and id == Intake.activation_id(history)

        _ ->
          is_nil(attrs.activation_id)
      end

    if valid_activation do
      append(authority, attrs, history)
    else
      {:error, :invalid_lineage}
    end
  end

  def history(subject, credentials) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials), do: events(subject)
    end)
  end

  @fields [:operation_id, :kind, :value, :parent_id, :effective_at]

  defp record(authority, %{operation_id: op, effective_at: %DateTime{}} = input, events)
       when is_binary(op) do
    attrs = input |> Map.put_new(:parent_id, nil) |> Map.put_new(:value, nil)

    with [] <- Map.keys(input) -- @fields,
         {:ok, ^op} <- Ecto.UUID.cast(op),
         true <- valid_payload?(attrs) do
      case Enum.find(events, &(&1.operation_id == op)) do
        nil -> append(authority, attrs, events)
        existing -> replay(existing, attrs)
      end
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp record(_, _, _), do: {:error, :invalid_payload}

  defp valid_payload?(%{kind: :retraction, value: nil}), do: true

  defp valid_payload?(%{kind: kind, value: value}) when kind in [:observation, :correction],
    do: value in ["synthetic", "synthetic-a", "synthetic-b"]

  defp valid_payload?(_), do: false

  defp replay(existing, attrs) do
    if existing.field == Map.get(attrs, :field) and
         Enum.all?(attrs, fn {key, val} -> equivalent?(Map.fetch!(existing, key), val) end),
       do: {:ok, existing},
       else: {:error, :replay_mismatch}
  end

  defp append(authority, attrs, events) do
    if valid_parent?(attrs, events) do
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
      &(&1.id == parent and &1.kind != :retraction and &1.field == Map.get(attrs, :field) and
          &1.activation_id == Map.get(attrs, :activation_id))
    ) and
      not Enum.any?(events, &(&1.parent_id == parent))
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
