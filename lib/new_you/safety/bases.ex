defmodule NewYou.Safety.Bases do
  @moduledoc false

  if Mix.env() == :test do
    alias NewYou.Safety.EvidenceBasis
    require Ash.Query
    @unavailable {:error, :safety_unavailable}

    def basis_candidate(credentials, purchase) do
      authorized(credentials, purchase, fn _, pin -> pin end)
    end

    def retain_basis(credentials, purchase, expected) do
      if valid_pin?(expected) do
        authorized(credentials, purchase, fn source, current ->
          retain(source, current, expected)
        end)
      else
        @unavailable
      end
    end

    def current_basis(credentials, purchase) do
      authorized(credentials, purchase, fn source, pin ->
        case lookup(source, pin) do
          {:ok, %EvidenceBasis{id: id}} -> result(id, :current)
          _ -> @unavailable
        end
      end)
    end

    # One actual Repo transaction. Health acquires exact original commercial
    # locks, Account/session and Health Privacy lock before Safety observes its
    # own distinct purpose on the same row; the locks survive this commit.
    defp authorized(credentials, purchase, operation) do
      transaction = fn ->
        with {:ok, %{source: %{recipient_id: recipient} = source, pin: pin}} <-
               NewYou.Health.locked_synthetic_safety_basis(credentials, purchase),
             :allowed <-
               NewYou.Privacy.SyntheticSuppression.safety_preparation_status_locked(recipient),
             {:ok, %{account_id: ^recipient}} <-
               NewYou.Identity.authorize_canonical_session(credentials),
             %{} = result <- operation.(source, pin),
             {:ok, %{account_id: ^recipient}} <-
               NewYou.Identity.authorize_canonical_session(credentials) do
          result
        else
          _ -> @unavailable
        end
      end

      case NewYou.Repo.without_query_telemetry(fn -> Ash.transact(EvidenceBasis, transaction) end) do
        {:ok, result} -> {:ok, result}
        _ -> @unavailable
      end
    end

    defp retain(source, current, expected) do
      case lookup(source, expected) do
        {:ok, %EvidenceBasis{id: id}} ->
          result(id, if(current == expected, do: :current, else: :historical))

        {:ok, nil} when current == expected ->
          case Ash.create(EvidenceBasis, Map.merge(source, current),
                 action: :retain,
                 authorize?: false
               ) do
            {:ok, row} -> result(row.id, :current)
            _ -> @unavailable
          end

        _ ->
          @unavailable
      end
    end

    defp result(id, status), do: %{receipt_id: id, status: status, evaluator: :unavailable}

    defp valid_pin?(%{catalogue_version: :fixture_v1, revision: revision, digest: digest} = pin)
         when map_size(pin) == 3 and not is_struct(pin) and
                is_integer(revision) and revision > 0 and revision <= 9_223_372_036_854_775_807 and
                is_binary(digest) and byte_size(digest) == 64,
         do: Regex.match?(~r/\A[0-9a-f]{64}\z/, digest)

    defp valid_pin?(_), do: false

    defp lookup(
           %{
             recipient_id: recipient,
             purchase_id: purchase,
             right_id: right,
             payment_id: payment
           },
           %{catalogue_version: catalogue, revision: revision, digest: digest}
         ) do
      EvidenceBasis
      |> Ash.Query.filter(
        recipient_id == ^recipient and purchase_id == ^purchase and
          right_id == ^right and payment_id == ^payment and catalogue_version == ^catalogue and
          revision == ^revision and digest == ^digest
      )
      |> Ash.read_one(authorize?: false)
    end
  end
end
