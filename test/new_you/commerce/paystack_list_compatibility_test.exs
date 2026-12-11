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

  @payment_json ~S"""
  {"status":true,"data":[{"id":18446744073709551615,"domain":"test","status":"success",
    "channel":"card","currency":"ZAR","amount":39900,"requested_amount":39900,
    "reference":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","created_at":"2026-12-03T18:00:33Z"}],
    "meta":{"page":1,"perPage":20,"total":1,"pageCount":1}}
  """
  @refund_json ~S"""
  {"status":true,"data":[{"id":42,"transaction":{"id":18446744073709551615},
    "reference":"refund-test-42","domain":"test","currency":"ZAR","amount":100,
    "status":"processed","createdAt":"2026-12-03T18:00:33Z"}],
    "meta":{"page":1,"perPage":20,"total":1,"pageCount":1}}
  """

  test "raw List pages reject duplicate members before either value can win" do
    assert {:ok, 1} = compatibility(@payment_json, :payment)
    assert {:ok, 1} = compatibility(@refund_json, :refund)

    for {feed, body, member, conflicting} <- [
          {:payment, @payment_json, ~s("domain":"test"), ~s("domain":"live")},
          {:payment, @payment_json, ~s("status":true), ~s("status":false)},
          {:payment, @payment_json, ~s("page":1), ~s("page":2)},
          {:refund, @refund_json, ~s("id":42), ~s("id":43)},
          {:refund, @refund_json, ~s("id":18446744073709551615), ~s("id":1)}
        ],
        pair <- [member <> "," <> conflicting, conflicting <> "," <> member] do
      assert {:error, :invalid_page} = compatibility(String.replace(body, member, pair), feed)
    end
  end

  defp compatibility(body, feed) do
    PaystackListPage.compatibility(%Req.Response{status: 200, body: body}, %{@window | feed: feed})
  end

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
