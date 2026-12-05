defmodule NewYou.Commerce.PaystackDisputeObservation do
  @moduledoc false

  @events ["charge.dispute.create", "charge.dispute.remind", "charge.dispute.resolve"]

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
  Normalizes documented Paystack dispute fields into evidence only.

  This function does not decide a Commerce outcome or assign an ordering revision.
  Provider status and resolution values remain evidence, including unknown values.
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
         {:ok, due_at} <- optional_string(data["dueAt"]),
         {:ok, resolution} <- optional_string(data["resolution"]) do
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
         provider_status: status,
         resolution: resolution,
         due_at: due_at
       }}
    else
      _ -> {:error, :unsupported}
    end
  end

  defp normalize(_, _), do: {:error, :unsupported}

  defp lossless_id(value) when is_integer(value) and value > 0,
    do: {:ok, Integer.to_string(value)}

  defp lossless_id(value) when is_binary(value) and byte_size(value) in 1..20 do
    if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value), do: {:ok, value}, else: :error
  end

  defp lossless_id(_), do: :error

  defp reference(value) when is_binary(value) and byte_size(value) in 1..128, do: {:ok, value}
  defp reference(_), do: :error

  defp optional_amount(nil), do: {:ok, nil}
  defp optional_amount(value) when is_integer(value) and value >= 0, do: {:ok, value}
  defp optional_amount(_), do: :error

  defp positive_amount(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp positive_amount(_), do: :error

  defp optional_currency(nil), do: {:ok, nil}

  defp optional_currency(value) when is_binary(value) and byte_size(value) == 3,
    do: {:ok, String.upcase(value)}

  defp optional_currency(_), do: :error

  defp required_currency(value) when is_binary(value) and byte_size(value) == 3,
    do: {:ok, String.upcase(value)}

  defp required_currency(_), do: :error

  defp optional_string(nil), do: {:ok, nil}

  defp optional_string(value) when is_binary(value) and byte_size(value) in 1..256,
    do: {:ok, value}

  defp optional_string(_), do: :error
end
