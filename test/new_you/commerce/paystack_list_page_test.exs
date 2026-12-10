defmodule NewYou.Commerce.PaystackListPageTest do
  use ExUnit.Case, async: true
  alias NewYou.Commerce.PaystackListPage

  test "validates current page metadata and returns the next local position" do
    rows = for id <- 1..20, do: %{"id" => id}
    response = response(rows, 1, 21, 2)
    assert {:ok, ^rows, 1} = PaystackListPage.decode(response, 0)
    final = [%{"id" => 21}]
    assert {:ok, ^final, :terminal} = PaystackListPage.decode(response(final, 2, 21, 2), 1)
    assert {:empty, :terminal} = PaystackListPage.decode(response([], 1, 0, 0), 0)
  end

  test "rejects inconsistent metadata and transient empty pages" do
    assert {:error, :invalid_page} = PaystackListPage.decode(response([], 1, 21, 2), 0)
    assert {:error, :invalid_page} = PaystackListPage.decode(response([%{"id" => 1}], 2, 1, 1), 0)

    assert {:error, :invalid_page} =
             PaystackListPage.decode(%Req.Response{status: 500, body: "{}"}, 0)
  end

  test "preserves a rate-limit cooldown rather than advancing the page" do
    response = %Req.Response{status: 429, headers: %{"x-ratelimit-reset" => ["120"]}}
    assert {:rate_limited, 120} = PaystackListPage.decode(response, 0)

    assert {:rate_limited, 100_000} =
             PaystackListPage.decode(
               %Req.Response{status: 429, headers: %{"retry-after" => ["100000"]}},
               0
             )
  end

  defp response(rows, page, total, pages) do
    %Req.Response{
      status: 200,
      body:
        Jason.encode!(%{
          status: true,
          data: rows,
          meta: %{page: page, perPage: 20, total: total, pageCount: pages}
        })
    }
  end
end
