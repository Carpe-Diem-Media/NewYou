defmodule NewYou.Temperament.Declarations do
  @moduledoc false

  alias NewYou.Temperament.{Declaration, ProfileSelection}
  require Ash.Query

  @unavailable {:error, :profile_unavailable}
  @colours [:red, :yellow, :green, :blue]

  def declare(
        credentials,
        purchase,
        %{operation_id: op, origin: origin, primary: primary} = input
      )
      when map_size(input) <= 4 and origin in [:self_reported, :book_derived] and
             primary in @colours do
    secondary = Map.get(input, :secondary)

    if uuid?(op) and (map_size(input) == 3 or Map.has_key?(input, :secondary)) and
         (is_nil(secondary) or (secondary in @colours and secondary != primary)) do
      attrs = input |> Map.put(:secondary, secondary) |> Map.put(:purchase_id, purchase)
      authorized(credentials, purchase, &declare_for(&1, attrs))
    else
      @unavailable
    end
  end

  def declare(_, _, _), do: @unavailable

  defp declare_for(recipient, attrs) do
    with {:ok, row} <- append(Declaration, :declare, Map.put(attrs, :recipient_id, recipient)),
         do: row.id
  end

  def select_profile(credentials, purchase, id, operation) do
    if uuid?(id) and uuid?(operation),
      do: authorized(credentials, purchase, &select_for(&1, purchase, id, operation)),
      else: @unavailable
  end

  defp select_for(recipient, purchase, id, operation) do
    attrs = %{recipient_id: recipient, operation_id: operation, declaration_id: id}

    with {:ok, %Declaration{}} <- owned(recipient, purchase, id),
         {:ok, _} <- append(ProfileSelection, :select_profile, attrs) do
      id
    else
      _ -> @unavailable
    end
  end

  def selected_profile(credentials, purchase) do
    authorized(credentials, purchase, fn recipient ->
      # The locked recipient orders inserts. Resolve the last choice globally
      # before checking its purchase, so a stale source never reveals a prior one.
      with {:ok, %ProfileSelection{declaration_id: id}} <-
             ProfileSelection
             |> Ash.Query.filter(recipient_id == ^recipient)
             |> Ash.Query.sort(id: :desc)
             |> Ash.Query.limit(1)
             |> Ash.read_one(authorize?: false),
           {:ok, %Declaration{} = row} <- owned(recipient, purchase, id) do
        Map.take(row, [:id, :origin, :primary, :secondary])
      else
        _ -> @unavailable
      end
    end)
  end

  defp owned(recipient, purchase, id) do
    Declaration
    |> Ash.Query.filter(id == ^id and recipient_id == ^recipient and purchase_id == ^purchase)
    |> Ash.read_one(authorize?: false)
  end

  defp append(resource, action, %{recipient_id: recipient, operation_id: op} = attrs) do
    query = Ash.Query.filter(resource, recipient_id == ^recipient and operation_id == ^op)

    case Ash.read_one(query, authorize?: false) do
      {:ok, nil} -> Ash.create(resource, attrs, action: action, authorize?: false)
      {:ok, row} -> if Map.take(row, Map.keys(attrs)) == attrs, do: {:ok, row}, else: @unavailable
      _ -> @unavailable
    end
  end

  # Only the isolated TEST adapter has an approved source and purpose.
  if Mix.env() == :test do
    defp authorized(credentials, purchase, operation) do
      run = fn -> apply_locked(credentials, purchase, operation) end

      with true <- uuid?(purchase),
           {:ok, result} <-
             NewYou.Repo.without_query_telemetry(fn ->
               Ash.transact(Declaration, run)
             end) do
        {:ok, result}
      else
        _ -> @unavailable
      end
    end

    defp apply_locked(credentials, purchase, operation) do
      with {:ok, recipient} <- NewYou.Entitlements.locked_declaration_recipient(purchase),
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           :allowed <- NewYou.Privacy.SyntheticSuppression.declaration_status_locked(recipient),
           # The session or token can expire while we wait for the Privacy lock.
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials) do
        operation.(recipient)
      else
        _ -> @unavailable
      end
    end
  else
    defp authorized(_, _, _), do: @unavailable
  end

  defp uuid?(value),
    do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}
end
