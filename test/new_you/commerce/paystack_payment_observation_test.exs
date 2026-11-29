defmodule NewYou.Commerce.PaystackPaymentObservationTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PaystackPaymentObservation

  @raw ~s({"event":"charge.success", "data":{"amount":39900}})
  @now 1_800_000_000
  @secret "whsec_offline_synthetic_signing_key"

  test "authenticates raw timestamped payloads across signing-key rotation" do
    header = sign(@raw, @now, @secret)

    assert PaystackPaymentObservation.authenticated?(
             @raw,
             [header],
             [],
             {:v1, ["whsec_unused_test_key", @secret]},
             @now
           )

    refute PaystackPaymentObservation.authenticated?(
             String.replace(@raw, ", ", ","),
             [header],
             [],
             {:v1, [@secret]},
             @now
           )

    refute PaystackPaymentObservation.authenticated?(
             @raw,
             [header],
             [],
             {:v1, [@secret]},
             @now + 301
           )

    refute PaystackPaymentObservation.authenticated?(
             @raw,
             [header, header],
             [],
             {:v1, [@secret]},
             @now
           )
  end

  test "an invalid new header never falls back to a valid legacy signature" do
    key = "sk_test_local_fake_key_material"
    legacy = mac(@raw, key)
    assert PaystackPaymentObservation.authenticated?(@raw, [], [legacy], {:legacy, key}, @now)

    refute PaystackPaymentObservation.authenticated?(
             @raw,
             ["invalid"],
             [legacy],
             {:legacy, key},
             @now
           )
  end

  test "normalizes only successful TEST card evidence with exact requested amount" do
    data = %{
      "id" => 18_446_744_073_709_551_615,
      "reference" => String.duplicate("a", 32),
      "domain" => "test",
      "status" => "success",
      "amount" => 42_000,
      "requested_amount" => 42_000,
      "currency" => "ZAR",
      "channel" => "card",
      "customer" => %{"email" => "unused@example.test"},
      "authorization" => %{"authorization_code" => "discard-me"}
    }

    assert %{outcome: :succeeded, transaction_id: "18446744073709551615", amount_minor: 42_000} =
             result = PaystackPaymentObservation.normalize(data)

    refute Map.has_key?(result, :customer)
    refute inspect(result) =~ "discard-me"

    assert %{outcome: :scope_mismatch} =
             PaystackPaymentObservation.normalize(%{data | "domain" => "live"})

    assert %{outcome: :amount_mismatch} =
             PaystackPaymentObservation.normalize(%{data | "requested_amount" => 42_001})

    assert %{outcome: :pending} =
             PaystackPaymentObservation.normalize(%{data | "status" => "abandoned"})

    assert %{outcome: :unknown} =
             PaystackPaymentObservation.normalize(%{data | "status" => "unexpected"})
  end

  defp sign(body, now, key),
    do: "t=#{now},v1=key:" <> mac([Integer.to_string(now), ".", body], key)

  defp mac(body, key), do: :crypto.mac(:hmac, :sha512, key, body) |> Base.encode16(case: :lower)
end
