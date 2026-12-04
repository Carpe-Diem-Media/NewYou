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

  test "bounds HTTP 403 evidence without inferring a credential or permission error from status" do
    canary = "private-denial-canary"

    bodies = [
      {Jason.encode!(%{status: 403, error_code: 1010, type: canary, detail: canary}), "malformed",
       "unrecognized"},
      {Jason.encode!(%{status: false, message: "Restricted key not permitted " <> canary}),
       "error", "absent"},
      {"<html>" <> canary <> "</html>", "absent", "absent"}
    ]

    for {body, api_status, api_type} <- bodies do
      assert %{
               "version" => 1,
               "transport" => "http",
               "http_status" => 403,
               "api_status" => api_status,
               "api_type" => api_type,
               "api_code" => "absent"
             } == PaystackResponse.http(403, PaystackResponse.decode_envelope(body))
    end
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

  test "keeps recognized HTTP codes, error types and API codes in their own fields" do
    for http <- [200, 201, 400, 401, 404, 429, 500, 503],
        type <- ~w(api_error validation_error processor_error),
        code <- ~w(duplicate_reference transaction_not_found invalid_params) do
      assert %{"http_status" => ^http, "api_type" => ^type, "api_code" => ^code} =
               PaystackResponse.http(http, %{"status" => false, "code" => code, "type" => type})
    end

    assert %{"transport" => "timeout"} = PaystackResponse.transport(%{reason: :timeout})
    assert %{"transport" => "unavailable"} = PaystackResponse.transport(:closed)

    assert %{"api_status" => "malformed", "api_type" => "absent", "api_code" => "absent"} =
             PaystackResponse.http(200, %{"status" => "true"})
  end

  test "retains documented transaction vocabulary even when payment binding is incomplete" do
    for status <- ~w(abandoned failed ongoing pending processing queued reversed success timeout) do
      assert %{outcome: :unknown, diagnostic: %{"transaction_status" => ^status}} =
               PaystackPaymentObservation.normalize(%{"status" => status})
    end

    assert %{outcome: :scope_mismatch} =
             PaystackPaymentObservation.normalize(Map.put(@payment, "channel", "bank"))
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
