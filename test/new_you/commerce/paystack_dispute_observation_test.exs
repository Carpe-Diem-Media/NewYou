defmodule NewYou.Commerce.PaystackDisputeObservationTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PaystackDisputeObservation
  alias NewYou.Commerce.PaystackCheckout

  test "deadline qualification preserves malformed evidence and distinguishes overdue deadlines" do
    now = ~U[2026-12-08 12:00:00Z]
    assert :missing = PaystackDisputeObservation.deadline_status(nil, now)
    assert :invalid = PaystackDisputeObservation.deadline_status("not-a-date", now)
    assert "invalid" = PaystackDisputeObservation.safe_deadline("private participant note")
    assert nil == PaystackDisputeObservation.safe_deadline(nil)
    assert :overdue = PaystackDisputeObservation.deadline_status("2026-12-08T11:59:59Z", now)
    assert :due = PaystackDisputeObservation.deadline_status("2026-12-08T12:00:00Z", now)
    assert :upcoming = PaystackDisputeObservation.deadline_status("2026-12-08T12:00:01Z", now)
  end

  test "normalizes only documented dispute identity and status as provider evidence" do
    event = %{
      "event" => "charge.dispute.resolve",
      "data" => %{
        "id" => 123,
        "status" => "resolved",
        "resolution" => "merchant-accepted",
        "refund_amount" => 47500,
        "currency" => "zar",
        "dueAt" => "2026-12-08T12:00:00.000Z",
        "domain" => "test",
        "transaction" => %{
          "id" => 456,
          "reference" => "known-reference",
          "amount" => 50000,
          "currency" => "ZAR",
          "domain" => "test"
        },
        "email" => "must-not-be-retained@example.invalid",
        "history" => [%{"status" => "pending"}]
      }
    }

    assert {:ok, evidence} = PaystackDisputeObservation.webhook(event)

    assert evidence == %{
             event: "charge.dispute.resolve",
             dispute_id: "123",
             transaction_id: "456",
             reference: "known-reference",
             refund_amount_minor: 47500,
             dispute_currency: "ZAR",
             transaction_amount_minor: 50000,
             transaction_currency: "ZAR",
             provider_domain: "test",
             provider_status: "resolved",
             resolution: "merchant-accepted",
             due_at: "2026-12-08T12:00:00.000Z"
           }

    refute Map.has_key?(evidence, :revision)
    refute Map.has_key?(evidence, :email)
  end

  test "API reads retain unknown terminal meaning as evidence without assigning an outcome" do
    assert {:ok, evidence} =
             PaystackDisputeObservation.api_read(%{
               "id" => "77",
               "status" => "resolved",
               "resolution" => "unrecognized-provider-value",
               "domain" => "test",
               "transaction" => %{
                 "id" => "88",
                 "reference" => "ref",
                 "amount" => 100,
                 "currency" => "ZAR",
                 "domain" => "test"
               }
             })

    assert evidence.provider_status == "resolved"
    assert evidence.resolution == "unknown"
    assert evidence.refund_amount_minor == nil
    assert evidence.transaction_amount_minor == 100
    assert evidence.provider_domain == "test"
  end

  test "unrecognized status and resolution text is not retained as sensitive evidence" do
    assert {:ok, evidence} =
             PaystackDisputeObservation.api_read(%{
               "id" => 77,
               "status" => "private-participant-note",
               "resolution" => "personal-health-note",
               "dueAt" => "private-support-note",
               "domain" => "test",
               "transaction" => %{
                 "id" => 88,
                 "reference" => "ref",
                 "amount" => 100,
                 "currency" => "ZAR",
                 "domain" => "test"
               }
             })

    assert evidence.provider_status == "unknown"
    assert evidence.resolution == "unknown"
    assert evidence.due_at == "invalid"
  end

  test "deadline precision and currency inputs are bounded before retention" do
    data = %{
      "id" => 77,
      "status" => "pending",
      "dueAt" => "2026-12-08T12:00:00." <> String.duplicate("1234567890", 20) <> "Z",
      "currency" => "zar",
      "domain" => "test",
      "transaction" => %{
        "id" => 88,
        "reference" => "ref",
        "amount" => 100,
        "currency" => "ZAR",
        "domain" => "test"
      }
    }

    assert {:ok, evidence} = PaystackDisputeObservation.api_read(data)
    assert evidence.due_at == "2026-12-08T12:00:00.123456Z"
    assert evidence.dispute_currency == "ZAR"

    assert {:error, :unsupported} =
             PaystackDisputeObservation.api_read(%{data | "currency" => "?%1"})
  end

  test "documented archived status is retained without becoming a terminal outcome" do
    assert {:ok, evidence} =
             PaystackDisputeObservation.api_read(%{
               "id" => 12,
               "status" => "archived",
               "resolution" => nil,
               "refund_amount" => nil,
               "currency" => nil,
               "transaction" => %{
                 "id" => 34,
                 "reference" => "ref",
                 "amount" => 10_000,
                 "currency" => "ZAR",
                 "domain" => "test"
               },
               "domain" => "test"
             })

    assert evidence.provider_status == "archived"
    assert evidence.refund_amount_minor == nil
    assert evidence.resolution == nil
  end

  test "unsupported events, statuses, and lossy identifiers fail closed" do
    base = %{
      "id" => "1",
      "status" => "pending",
      "transaction" => %{"id" => "2", "reference" => "ref"}
    }

    assert {:error, :unsupported} =
             PaystackDisputeObservation.webhook(%{"event" => "charge.success", "data" => base})

    assert {:error, :unsupported} =
             PaystackDisputeObservation.api_read(%{base | "status" => "archived"})

    assert {:error, :unsupported} =
             PaystackDisputeObservation.api_read(%{
               base
               | "transaction" => %{"id" => "0002", "reference" => "ref"}
             })

    assert {:error, :unsupported} =
             PaystackDisputeObservation.api_read(%{
               "id" => "1",
               "status" => "pending",
               "domain" => "live",
               "transaction" => %{
                 "id" => "2",
                 "reference" => "ref",
                 "amount" => 100,
                 "currency" => "ZAR",
                 "domain" => "test"
               }
             })

    valid = %{
      "id" => 99_999_999_999_999_999_999,
      "status" => "pending",
      "domain" => "test",
      "transaction" => %{
        "id" => 99_999_999_999_999_999_999,
        "reference" => "ref",
        "amount" => 100,
        "currency" => "ZAR",
        "domain" => "test"
      }
    }

    # Numeric identifiers share the persisted 20-digit bound with string ones.
    assert {:ok, _} =
             PaystackDisputeObservation.webhook(%{
               "event" => "charge.dispute.create",
               "data" => valid
             })

    for oversized <- [
          %{valid | "id" => 100_000_000_000_000_000_000},
          put_in(valid, ["transaction", "id"], 100_000_000_000_000_000_000)
        ] do
      assert {:error, :unsupported} =
               PaystackDisputeObservation.webhook(%{
                 "event" => "charge.dispute.create",
                 "data" => oversized
               })

      assert {:error, :unsupported} = PaystackDisputeObservation.api_read(oversized)
    end

    # Amounts share the persisted PostgreSQL bigint bound.
    max_bigint = 9_223_372_036_854_775_807

    assert {:ok, %{refund_amount_minor: ^max_bigint, transaction_amount_minor: ^max_bigint}} =
             valid
             |> Map.put("refund_amount", max_bigint)
             |> put_in(["transaction", "amount"], max_bigint)
             |> PaystackDisputeObservation.api_read()

    for oversized <- [
          Map.put(valid, "refund_amount", max_bigint + 1),
          put_in(valid, ["transaction", "amount"], max_bigint + 1)
        ] do
      assert {:error, :unsupported} =
               PaystackDisputeObservation.webhook(%{
                 "event" => "charge.dispute.create",
                 "data" => oversized
               })

      assert {:error, :unsupported} = PaystackDisputeObservation.api_read(oversized)
    end
  end

  test "known dispute GET builder is read-only, bounded, and rejects path injection" do
    listener = %{port: 15_432, certificate: "unused-by-request-construction"}
    dispute = PaystackCheckout.build_dispute_read("123", listener)

    assert dispute.method == :get
    assert dispute.url.path == "/__test/dispute/123"
    assert dispute.options[:retry] == false
    assert dispute.options[:redirect] == false

    assert {:error, :invalid_dispute_id} =
             PaystackCheckout.build_dispute_read("1/../../refund", listener)
  end
end
