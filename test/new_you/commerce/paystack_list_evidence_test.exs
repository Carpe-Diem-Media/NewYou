defmodule NewYou.Commerce.PaystackListEvidenceTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PaystackListEvidence

  test "refund creation aliases must identify one valid instant within the half-open window" do
    window = %{
      source: :paystack_list,
      feed: :refund,
      from_at: ~U[2026-12-03 18:15:32.000Z],
      until_at: ~U[2026-12-03 18:15:33.000Z]
    }

    # Sanitized projection of the retained Arm B Refund List row shape.
    row = %{
      "id" => 42,
      "transaction" => 43,
      "reference" => "refund-test-42",
      "domain" => "test",
      "amount" => 100,
      "currency" => "ZAR",
      "status" => "processed"
    }

    lower = "2026-12-03T18:15:32.000Z"
    upper = "2026-12-03T18:15:33.000Z"

    for aliases <- [
          %{"createdAt" => lower},
          %{"created_at" => lower},
          %{"createdAt" => lower, "created_at" => "2026-12-03T20:15:32+02:00"},
          %{"createdAt" => "2026-12-03T18:15:32.999999Z"}
        ] do
      assert {:ok, %{in_window: true, provider_object_id: "42", transaction_id: "43"}} =
               PaystackListEvidence.normalize(window, Map.merge(row, aliases))
    end

    for aliases <- [
          %{},
          %{"createdAt" => upper},
          %{"created_at" => "2026-12-03T18:15:31.999999Z"},
          %{"createdAt" => "2026-12-03T18:15:32"},
          %{"created_at" => 1_764_785_732},
          %{"createdAt" => lower, "created_at" => nil},
          %{"createdAt" => "invalid", "created_at" => lower},
          %{"createdAt" => lower, "created_at" => "2026-12-03T18:15:32.000001Z"},
          %{"createdAt" => lower, "created_at" => "2026-12-03T18:15:32.0000001Z"}
        ] do
      assert {:ok, %{in_window: false, provider_object_id: "42"} = payload} =
               PaystackListEvidence.normalize(window, Map.merge(row, aliases))

      assert Map.get(payload, :upper_boundary_overlap, false) ==
               (aliases == %{"createdAt" => upper})
    end
  end

  test "invalid or contradictory payment endpoints do not become accounted overlap" do
    window = %{
      source: :paystack_list,
      feed: :payment,
      from_at: ~U[2026-12-03 18:00:30Z],
      until_at: ~U[2026-12-03 18:00:32Z]
    }

    endpoint = "2026-12-03T18:00:32Z"

    row = %{
      "id" => 42,
      "reference" => String.duplicate("a", 32),
      "domain" => "test",
      "created_at" => endpoint,
      "createdAt" => endpoint,
      "status" => "success",
      "amount" => 100,
      "requested_amount" => 100,
      "currency" => "ZAR",
      "channel" => "card"
    }

    for unexpected <- [
          Map.drop(row, ["created_at", "createdAt"]),
          Map.put(row, "createdAt", "bad timestamp"),
          Map.put(row, "createdAt", "2026-12-03T18:00:32.000001Z"),
          Map.merge(row, %{
            "createdAt" => "2026-12-03T18:00:33Z",
            "created_at" => "2026-12-03T18:00:33Z"
          }),
          Map.put(row, "requested_amount", 99),
          Map.put(row, "status", "reversed")
        ] do
      assert {:ok, %{in_window: false} = payload} =
               PaystackListEvidence.normalize(window, unexpected)

      refute Map.has_key?(payload, :upper_boundary_overlap)

      assert {:ok, :awaiting_source} =
               PaystackListEvidence.apply(window, %{
                 payload: Jason.decode!(Jason.encode!(payload))
               })
    end
  end

  test "payment validation preserves present contradictions even when status is unknown" do
    window = %{
      source: :paystack_list,
      feed: :payment,
      from_at: ~U[2026-12-10 00:00:00Z],
      until_at: ~U[2026-12-11 00:00:00Z]
    }

    row = %{
      "id" => 42,
      "reference" => String.duplicate("a", 32),
      "domain" => "test",
      "created_at" => "2026-12-10T12:00:00Z",
      "status" => "unknown",
      "amount" => 39_900,
      "requested_amount" => 39_800,
      "currency" => "USD",
      "channel" => "bank"
    }

    assert {:ok, %{amount_minor: 39_900, requested_amount: 39_800, contradictory: true}} =
             PaystackListEvidence.normalize(window, row)

    assert {:ok, :contradictory_evidence} =
             PaystackListEvidence.apply(window, %{
               payload: %{"in_window" => true, "contradictory" => true}
             })
  end

  test "an explicit payment failure is retained as an outcome" do
    row = %{
      "id" => 42,
      "reference" => String.duplicate("a", 32),
      "domain" => "test",
      "created_at" => "2026-12-10T12:00:00Z",
      "status" => "failed",
      "amount" => 39_900,
      "requested_amount" => 39_900,
      "currency" => "ZAR",
      "channel" => "card"
    }

    window = %{
      source: :paystack_list,
      feed: :payment,
      from_at: ~U[2026-12-10 00:00:00Z],
      until_at: ~U[2026-12-11 00:00:00Z]
    }

    assert {:ok, %{outcome: :failed}} = PaystackListEvidence.normalize(window, row)
  end
end
