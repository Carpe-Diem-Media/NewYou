defmodule NewYou.Commerce.PaystackResponseTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.{PaystackPaymentObservation, PaystackResponse}

  @payment %{
    "domain" => "test",
    "channel" => "card",
    "currency" => "ZAR",
    "status" => "success",
    "reference" => String.duplicate("a", 32),
    "id" => 100,
    "amount" => 39_900,
    "requested_amount" => 39_900
  }

  test "maps all published processor codes and their gateway classifications independently" do
    matrix = File.read!("docs/development/paystack-payment-response-matrix.md")
    rows = Regex.scan(~r/^\| `([A-Z0-9]{2,3})` \| `([a-z_0-9]+)` \|$/m, matrix)
    assert length(rows) == 107

    for [_, code, gateway] <- rows do
      assert %{"processor" => ^code, "processor_class" => ^gateway, "gateway" => ^gateway} =
               PaystackResponse.transaction(%{
                 "response_code" => code,
                 "gateway_response_code" => gateway
               })
    end
  end

  test "bounds dimensions and separates the API envelope from the transaction" do
    assert %{
             "http_status" => 200,
             "api_status" => "error",
             "api_type" => "processor_error",
             "api_code" => "unrecognized"
           } =
             PaystackResponse.http(200, %{
               "status" => false,
               "type" => "processor_error",
               "code" => "private-canary",
               "data" => @payment
             })

    for value <- [0, %{}, String.duplicate("x", 256)] do
      assert %{"processor" => "malformed", "gateway" => "malformed"} =
               PaystackResponse.transaction(%{
                 "response_code" => value,
                 "gateway_response_code" => value
               })
    end

    assert %{"processor" => "absent", "gateway" => "absent"} =
             PaystackResponse.transaction(%{"response_code" => nil})

    assert %{"processor" => "unrecognized", "gateway" => "unrecognized"} =
             PaystackResponse.transaction(%{
               "response_code" => "XY",
               "gateway_response_code" => "future_code"
             })
  end

  test "only compatible card diagnostics may accompany an otherwise qualified success" do
    assert %{outcome: :succeeded} = PaystackPaymentObservation.normalize(@payment)

    for code <- ["00", "000"] do
      assert %{outcome: :succeeded} =
               PaystackPaymentObservation.normalize(
                 Map.merge(@payment, %{
                   "response_code" => code,
                   "gateway_response_code" => "approved"
                 })
               )
    end

    for fields <- [
          %{"response_code" => "51", "gateway_response_code" => "approved"},
          %{"response_code" => "00", "gateway_response_code" => "insufficient_funds"},
          %{"response_code" => "002"},
          %{"gateway_response_code" => "completed_partially"},
          %{"response_code" => "XY"},
          %{"response_code" => 0}
        ] do
      assert %{outcome: :inconsistent_response} =
               PaystackPaymentObservation.normalize(Map.merge(@payment, fields))
    end
  end

  test "failed and abandoned status are distinct non-success observations" do
    assert %{outcome: :failed, diagnostic: %{"processor_class" => "insufficient_funds"}} =
             PaystackPaymentObservation.normalize(
               Map.merge(@payment, %{"status" => "failed", "response_code" => "51"})
             )

    assert %{outcome: :abandoned} =
             PaystackPaymentObservation.normalize(%{@payment | "status" => "abandoned"})

    assert %{outcome: :pending} =
             PaystackPaymentObservation.normalize(%{@payment | "status" => "pending"})
  end
end
