defmodule NewYou.FP004Lab do
  @moduledoc """
  Disposable TEST reference only. Registration and review simulate upstream
  fixture controls. No real grants, participant paths or Safety decisions.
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
    replacement = Ash.UUID.generate()

    result =
      change_authority(subject, owner, fn a ->
        unless a.suppressed or a.retired or a.generation != a.reviewed_generation do
          %{Map.fetch!(@credentials, key) => replacement, :review_id => nil}
        end
      end)

    case result do
      :ok -> {:ok, replacement}
      error -> error
    end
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
    transaction(fn -> record(subject, credentials, input, :generic) end)
  end

  @doc "Observations are independent. Replacements and retractions require a live parent ID."
  def save_intake(subject, credentials, input) do
    intake_transaction(fn -> record(subject, credentials, input, :intake) end)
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

  def history(subject, credentials) do
    transaction(fn ->
      with {:ok, _} <- authorized(subject, credentials), do: events(subject)
    end)
  end

  @fields [:operation_id, :kind, :value, :parent_id, :effective_at]

  @intake_fields @fields ++ [:field, :activation_id]

  defp record(subject, credentials, input, scope) do
    with {:ok, authority} <- authorized(subject, credentials),
         {:ok, events} <- events(subject),
         {:ok, attrs} <- payload(input, scope) do
      case Enum.find(events, &(&1.operation_id == attrs.operation_id)) do
        nil -> append(authority, attrs, events)
        existing -> replay(existing, attrs)
      end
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

  defp valid_activation?(%{field: :conditional_detail, activation_id: id}, events),
    do: is_binary(id) and id == Intake.activation_id(events)

  defp valid_activation?(attrs, _events), do: is_nil(attrs.activation_id)

  defp replay(existing, attrs) do
    if Enum.all?(attrs, fn {key, val} -> equivalent?(Map.fetch!(existing, key), val) end),
      do: {:ok, existing},
      else: {:error, :replay_mismatch}
  end

  defp append(authority, attrs, events) do
    if valid_activation?(attrs, events) and valid_parent?(attrs, events) do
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
      &(&1.id == parent and &1.kind != :retraction and &1.field == attrs.field and
          &1.activation_id == attrs.activation_id)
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
