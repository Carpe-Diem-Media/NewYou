defmodule NewYou.Commerce.PaystackListCompatibilityTest do
  use ExUnit.Case, async: true
  alias NewYou.Commerce.PaystackListPage

  @window %{
    source: :paystack_list,
    feed: :payment,
    from_at: ~U[2026-12-03 18:00:32Z],
    until_at: ~U[2026-12-03 18:00:34Z]
  }
  @payment %{
    "id" => 18_446_744_073_709_551_615,
    "domain" => "test",
    "status" => "success",
    "channel" => "card",
    "currency" => "ZAR",
    "amount" => 39900,
    "requested_amount" => 39900,
    "reference" => String.duplicate("a", 32),
    "created_at" => "2026-12-03T18:00:33Z"
  }

  test "compatibility requires a full bounded row, not scanner fallback or ID coercion" do
    assert {:ok, 1} = PaystackListPage.compatibility(response(@payment), @window)

    for bad <- [
          Map.take(@payment, ["id", "domain"]),
          %{@payment | "id" => 1.0},
          %{@payment | "domain" => "live"},
          %{@payment | "status" => "unknown"},
          %{@payment | "created_at" => "2026-12-03T18:00:35Z"}
        ] do
      assert {:error, :invalid_page} = PaystackListPage.compatibility(response(bad), @window)
    end
  end

  test "TEST cannot load the DEV transport and a refund needs its lossless source" do
    refute Code.ensure_loaded?(NewYou.Commerce.PaystackListCompatibility)
    window = %{@window | feed: :refund}

    row = %{
      "id" => "18446744073709551615",
      "transaction" => @payment["id"],
      "domain" => "test",
      "reference" => "refund-test-42",
      "currency" => "ZAR",
      "amount" => 100,
      "status" => "processed",
      "createdAt" => @payment["created_at"]
    }

    assert {:ok, 1} = PaystackListPage.compatibility(response(row), window)

    for bad <- [
          Map.drop(row, ["transaction"]),
          Map.drop(row, ["amount"]),
          %{row | "transaction" => 1.0},
          %{row | "id" => "18446744073709551616"},
          %{row | "status" => "new_status"}
        ] do
      assert {:error, :invalid_page} = PaystackListPage.compatibility(response(bad), window)
    end
  end

  defp response(row) do
    %Req.Response{
      status: 200,
      body:
        Jason.encode!(%{
          status: true,
          data: [row],
          meta: %{page: 1, perPage: 20, total: 1, pageCount: 1}
        })
    }
  end
end
