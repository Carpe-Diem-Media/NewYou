defmodule NewYou.Commerce.PaystackPaymentObservation do
  @moduledoc false

  alias NewYou.Commerce.PaystackResponse

  @max_amount 9_223_372_036_854_775_807
  if Mix.env() in [:dev, :test] do
    @unix_seconds_floor 1_000_000_000

    @doc """
    Return a conservative Verify cooldown for a rate-limited response.

    Paystack documents reset seconds without an example that distinguishes a
    Unix timestamp from a relative delay. Treat Unix-shaped integers as epoch
    seconds and smaller integers as relative seconds. The longest valid hint
    wins. Allow at least one documented TEST rate-limit window if hints are
    missing, invalid or stale.
    """
    @spec verify_retry_delay(Req.Response.t(), DateTime.t()) :: non_neg_integer()
    def verify_retry_delay(response, now) do
      Enum.max([
        60,
        reset_delay(Req.Response.get_header(response, "x-ratelimit-reset"), now),
        retry_after_delay(Req.Response.get_header(response, "retry-after"), now)
      ])
    end

    defp reset_delay([value], now) do
      case seconds(value) do
        number when is_integer(number) and number >= @unix_seconds_floor ->
          max(number - DateTime.to_unix(now), 0)

        number ->
          number || 0
      end
    end

    defp reset_delay(_, _), do: 0

    defp retry_after_delay([value], now) when byte_size(value) <= 64 do
      case seconds(value) do
        nil ->
          case Req.Utils.parse_http_date(value) do
            {:ok, date} ->
              max(DateTime.diff(date, now, :millisecond), 0) |> then(&div(&1 + 999, 1_000))

            {:error, _} ->
              0
          end

        delay ->
          delay
      end
    end

    defp retry_after_delay(_, _), do: 0

    defp seconds(value) when byte_size(value) in 1..10 do
      if value =~ ~r/\A[0-9]+\z/, do: String.to_integer(value)
    end

    defp seconds(_), do: nil
  end

  @doc false
  def authenticated?(raw, [header], _, {:v1, secrets}, now) when byte_size(header) <= 2048 do
    parts = String.split(header, ",") |> Enum.map(&String.trim/1)
    timestamps = for "t=" <> time <- parts, do: time
    signatures = for "v1=" <> entry <- parts, do: String.split(entry, ":", parts: 2)

    with [timestamp] <- timestamps,
         true <- timestamp =~ ~r/\A[0-9]{1,12}\z/,
         time <- String.to_integer(timestamp),
         true <- abs(time - now) <= 300 do
      Enum.any?(secrets, &valid_v1?(&1, signatures, timestamp, raw))
    else
      _ -> false
    end
  end

  def authenticated?(raw, [], [signature], {:legacy, key}, _now),
    do: matches?(signature, :crypto.mac(:hmac, :sha512, key, raw))

  def authenticated?(_, _, _, _, _), do: false

  defp valid_v1?(key, signatures, timestamp, raw) do
    expected = :crypto.mac(:hmac, :sha512, key, [timestamp, ".", raw])

    Enum.any?(signatures, fn
      [kid, digest] when byte_size(kid) in 1..128 -> matches?(digest, expected)
      _ -> false
    end)
  end

  defp matches?(hex, expected) when byte_size(hex) == 128 do
    case Base.decode16(hex, case: :lower) do
      {:ok, digest} -> Plug.Crypto.secure_compare(digest, expected)
      :error -> false
    end
  end

  defp matches?(_, _), do: false

  @doc false
  def normalize(
        %{
          "reference" => reference,
          "id" => id,
          "amount" => amount,
          "currency" => currency,
          "status" => status
        } = data
      )
      when is_binary(reference) and byte_size(reference) in [32, 39] and is_integer(amount) and
             amount in 1..@max_amount and is_binary(currency) and byte_size(currency) == 3 do
    diagnostic = PaystackResponse.transaction(data)

    with true <- reference =~ ~r/\A(?:excess-)?[0-9a-f]{32}\z/,
         true <- currency =~ ~r/\A[A-Z]{3}\z/,
         {:ok, transaction_id} <- lossless_id(id) do
      %{
        reference: reference,
        transaction_id: transaction_id,
        amount_minor: amount,
        currency: currency,
        outcome: outcome(data, status, amount, diagnostic),
        diagnostic: diagnostic
      }
    else
      _ -> %{outcome: :unknown, diagnostic: diagnostic}
    end
  end

  def normalize(data), do: %{outcome: :unknown, diagnostic: PaystackResponse.transaction(data)}

  defp outcome(
         %{"domain" => "test", "channel" => "card", "currency" => "ZAR"} = data,
         "success",
         amount,
         diagnostic
       ) do
    case Map.fetch(data, "requested_amount") do
      {:ok, ^amount} ->
        if PaystackResponse.compatible_success?(diagnostic),
          do: :succeeded,
          else: :inconsistent_response

      {:ok, requested} when is_integer(requested) and requested in 1..@max_amount ->
        :amount_mismatch

      _ ->
        :unknown
    end
  end

  defp outcome(%{"domain" => "test", "channel" => "card", "currency" => "ZAR"}, "failed", _, _),
    do: :failed

  defp outcome(
         %{"domain" => "test", "channel" => "card", "currency" => "ZAR"},
         "abandoned",
         _,
         _
       ),
       do: :abandoned

  defp outcome(%{"domain" => "test", "channel" => "card", "currency" => "ZAR"}, status, _, _)
       when status in ~w(ongoing pending processing queued),
       do: :pending

  defp outcome(%{"domain" => "test", "channel" => "card", "currency" => "ZAR"}, _, _, _),
    do: :unknown

  defp outcome(_, _, _, _), do: :scope_mismatch

  @doc false
  def lossless_id(id) when is_integer(id) and id in 1..18_446_744_073_709_551_615,
    do: {:ok, Integer.to_string(id)}

  def lossless_id(id) when is_binary(id) and byte_size(id) in 1..20 do
    with {value, ""} <- Integer.parse(id),
         {:ok, ^id} <- lossless_id(value) do
      {:ok, id}
    else
      _ -> :error
    end
  end

  def lossless_id(_), do: :error
end
