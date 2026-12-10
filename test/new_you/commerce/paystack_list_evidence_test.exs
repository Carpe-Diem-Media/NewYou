defmodule NewYou.Commerce.PaystackListEvidenceTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PaystackListEvidence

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
