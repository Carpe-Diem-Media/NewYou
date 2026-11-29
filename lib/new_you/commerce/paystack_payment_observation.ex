defmodule NewYou.Commerce.PaystackPaymentObservation do
  @moduledoc false

  @max_amount 9_223_372_036_854_775_807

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
      when is_binary(reference) and byte_size(reference) == 32 and is_integer(amount) and
             amount in 1..@max_amount and is_binary(currency) and byte_size(currency) == 3 do
    with true <- reference =~ ~r/\A[0-9a-f]{32}\z/,
         true <- currency =~ ~r/\A[A-Z]{3}\z/,
         {:ok, transaction_id} <- lossless_id(id) do
      %{
        reference: reference,
        transaction_id: transaction_id,
        amount_minor: amount,
        currency: currency,
        outcome: outcome(data, status, amount)
      }
    else
      _ -> %{outcome: :unknown}
    end
  end

  def normalize(_), do: %{outcome: :unknown}

  defp outcome(
         %{"domain" => "test", "channel" => "card", "currency" => "ZAR"} = data,
         "success",
         amount
       ) do
    if Map.get(data, "requested_amount", amount) == amount,
      do: :succeeded,
      else: :amount_mismatch
  end

  defp outcome(%{"domain" => "test", "currency" => "ZAR"}, status, _)
       when status in ~w(abandoned failed ongoing pending processing queued),
       do: :pending

  defp outcome(%{"domain" => "test", "channel" => "card", "currency" => "ZAR"}, _, _),
    do: :unknown

  defp outcome(_, _, _), do: :scope_mismatch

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
