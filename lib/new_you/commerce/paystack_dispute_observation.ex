defmodule NewYou.Commerce.PaystackDisputeObservation do
  @moduledoc false

  @events ["charge.dispute.create", "charge.dispute.remind", "charge.dispute.resolve"]
  @statuses [
    "awaiting-merchant-feedback",
    "awaiting-bank-feedback",
    "pending",
    "resolved",
    "archived"
  ]
  @resolutions ["merchant-accepted", "declined"]

  @type evidence :: %{
          required(:event) => String.t() | :api_read,
          required(:dispute_id) => String.t(),
          required(:transaction_id) => String.t(),
          required(:reference) => String.t(),
          required(:refund_amount_minor) => non_neg_integer() | nil,
          required(:dispute_currency) => String.t() | nil,
          required(:transaction_amount_minor) => pos_integer(),
          required(:transaction_currency) => String.t(),
          required(:provider_domain) => String.t(),
          required(:provider_status) => String.t(),
          required(:resolution) => String.t() | nil,
          required(:due_at) => String.t() | nil
        }

  @doc """
  Check explicit provider scope against the authenticated receiver before
  retaining even unrecognized dispute events. Missing source fields cannot
  qualify a payment through this check.
  """
  def scoped_data(%{"event" => "charge.dispute." <> _} = envelope, domain, integration)
      when is_binary(domain) and is_integer(integration) and integration > 0 do
    data = object(envelope["data"])
    scopes = [envelope, data, object(data["transaction"])]

    if Enum.all?(scopes, fn scope ->
         Map.get(scope, "domain", domain) == domain and
           Map.get(scope, "integration", integration) === integration
       end) do
      {:ok, data}
    else
      {:error, :unsupported}
    end
  end

  def scoped_data(_, _, _), do: {:error, :unsupported}

  defp object(value) when is_map(value), do: value
  defp object(_), do: %{}

  @doc """
  Normalizes documented Paystack dispute fields into evidence only.

  This function does not decide a Commerce outcome or assign an ordering revision.
  Recognized status and resolution codes remain evidence. Other values are
  represented as unknown, so arbitrary provider text is not retained.
  """
  @spec webhook(map()) :: {:ok, evidence()} | {:error, :unsupported}
  def webhook(%{"event" => event, "data" => data} = envelope)
      when event in @events and map_size(envelope) == 2 and is_map(data) do
    normalize(data, event)
  end

  def webhook(_), do: {:error, :unsupported}

  @doc "Normalizes the data object from an authenticated Paystack dispute read."
  @spec api_read(map()) :: {:ok, evidence()} | {:error, :unsupported}
  def api_read(data) when is_map(data), do: normalize(data, :api_read)
  def api_read(_), do: {:error, :unsupported}

  @doc "Classifies a retained deadline without changing provider evidence."
  @spec deadline_status(String.t() | nil, DateTime.t()) ::
          :missing | :invalid | :overdue | :due | :upcoming
  def deadline_status(nil, %DateTime{}), do: :missing

  def deadline_status(value, %DateTime{} = now) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, deadline, _} ->
        case DateTime.compare(deadline, now) do
          :lt -> :overdue
          :eq -> :due
          :gt -> :upcoming
        end

      _ ->
        :invalid
    end
  end

  def deadline_status(_, %DateTime{}), do: :invalid

  @doc "Return only a normalized deadline or a fixed invalid marker."
  @spec safe_deadline(term()) :: String.t() | nil
  def safe_deadline(nil), do: nil

  def safe_deadline(value) when is_binary(value) and byte_size(value) <= 256 do
    case DateTime.from_iso8601(value) do
      {:ok, deadline, _} -> DateTime.to_iso8601(deadline)
      _ -> "invalid"
    end
  end

  def safe_deadline(_), do: "invalid"

  defp normalize(
         %{
           "id" => id,
           "status" => status,
           "domain" => "test",
           "transaction" => %{
             "id" => transaction,
             "reference" => original_reference,
             "amount" => transaction_amount,
             "currency" => transaction_currency,
             "domain" => "test"
           }
         } = data,
         event
       )
       when is_binary(status) and byte_size(status) in 1..64 do
    with {:ok, dispute_id} <- lossless_id(id),
         {:ok, transaction_id} <- lossless_id(transaction),
         {:ok, reference} <- reference(original_reference),
         {:ok, refund_amount} <- optional_amount(data["refund_amount"]),
         {:ok, dispute_currency} <- optional_currency(data["currency"]),
         {:ok, original_amount} <- positive_amount(transaction_amount),
         {:ok, original_currency} <- required_currency(transaction_currency),
         {:ok, due_at} <- optional_deadline(data["dueAt"]),
         {:ok, resolution} <- optional_resolution(data["resolution"]) do
      {:ok,
       %{
         event: event,
         dispute_id: dispute_id,
         transaction_id: transaction_id,
         reference: reference,
         refund_amount_minor: refund_amount,
         dispute_currency: dispute_currency,
         transaction_amount_minor: original_amount,
         transaction_currency: original_currency,
         provider_domain: "test",
         provider_status: if(status in @statuses, do: status, else: "unknown"),
         resolution: resolution,
         due_at: due_at
       }}
    else
      _ -> {:error, :unsupported}
    end
  end

  defp normalize(_, _), do: {:error, :unsupported}

  # Matches the persisted 20-digit identifier bound for numeric and string IDs.
  @doc false
  def safe_id(value) do
    case lossless_id(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp lossless_id(value) when is_integer(value) and value in 1..99_999_999_999_999_999_999,
    do: {:ok, Integer.to_string(value)}

  defp lossless_id(value) when is_binary(value) and byte_size(value) in 1..20 do
    if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value), do: {:ok, value}, else: :error
  end

  defp lossless_id(_), do: :error

  defp reference(value) when is_binary(value) and byte_size(value) in 1..128, do: {:ok, value}
  defp reference(_), do: :error

  # Amounts are persisted as PostgreSQL bigint.
  @max_amount 9_223_372_036_854_775_807

  defp optional_amount(nil), do: {:ok, nil}
  defp optional_amount(value) when is_integer(value) and value in 0..@max_amount, do: {:ok, value}
  defp optional_amount(_), do: :error

  defp positive_amount(value) when is_integer(value) and value in 1..@max_amount,
    do: {:ok, value}

  defp positive_amount(_), do: :error

  defp optional_currency(nil), do: {:ok, nil}

  defp optional_currency(value) when is_binary(value) and byte_size(value) == 3 do
    if Regex.match?(~r/\A[A-Za-z]{3}\z/, value), do: {:ok, String.upcase(value)}, else: :error
  end

  defp optional_currency(_), do: :error

  defp required_currency(value) when is_binary(value) and byte_size(value) == 3 do
    if Regex.match?(~r/\A[A-Za-z]{3}\z/, value), do: {:ok, String.upcase(value)}, else: :error
  end

  defp required_currency(_), do: :error

  defp optional_deadline(nil), do: {:ok, nil}

  defp optional_deadline(value) when is_binary(value) and byte_size(value) in 1..256 do
    {:ok, safe_deadline(value)}
  end

  defp optional_deadline(_), do: :error

  defp optional_resolution(nil), do: {:ok, nil}

  defp optional_resolution(value) when is_binary(value) and byte_size(value) in 1..256,
    do: {:ok, if(value in @resolutions, do: value, else: "unknown")}

  defp optional_resolution(_), do: :error
end
