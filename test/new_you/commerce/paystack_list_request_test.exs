defmodule NewYou.Commerce.PaystackListRequestTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.{HostedCheckoutReceiver, PaystackCheckout}

  test "list requests map local positions to one-based pages on the pinned loopback" do
    test_pid = self()

    reply = fn conn, _ ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {conn.request_path, conn.query_params})
      HostedCheckoutReceiver.json(conn, 200, %{status: true, data: []})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      from = ~U[2026-01-01 00:00:00Z]
      until_at = ~U[2026-01-02 00:00:00Z]

      for {feed, path} <- [payment: "/transaction", refund: "/refund", dispute: "/dispute"] do
        request = PaystackCheckout.build_list_page(feed, from, until_at, 0, listener)
        assert {_, %Req.Response{status: 200}} = Req.Request.run_request(request)
        assert_receive {^tag, "GET", ^path, _, %{}}

        assert_receive {^path,
                        %{
                          "page" => "1",
                          "perPage" => "20",
                          "from" => "2026-01-01T00:00:00Z",
                          "to" => "2026-01-02T00:00:00Z"
                        }}
      end
    end)
  end

  test "rejects reversed and overlong windows before constructing a request" do
    listener = %{port: 15_432, certificate: "unused"}
    from = ~U[2026-01-01 00:00:00Z]

    assert {:error, :invalid_list_request} =
             PaystackCheckout.build_list_page(:payment, from, from, 0, listener)

    assert {:error, :invalid_list_request} =
             PaystackCheckout.build_list_page(
               :refund,
               from,
               ~U[2026-01-03 00:00:00Z],
               0,
               listener
             )
  end

  test "reads a list page through the real loopback transport" do
    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: [%{id: 42, domain: "test"}],
        meta: %{page: 1, perPage: 20, total: 1, pageCount: 1}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
      assert {:ok, [%{"id" => 42}], :terminal} =
               NewYou.Commerce.PaystackListPage.fetch(
                 :payment,
                 ~U[2026-01-01 00:00:00Z],
                 ~U[2026-01-02 00:00:00Z],
                 0,
                 listener
               )
    end)
  end

  test "accepts a bounded page larger than a single-object response" do
    rows = for id <- 1..20, do: %{id: id, domain: "test", extra: String.duplicate("x", 1_000)}

    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: rows,
        meta: %{page: 1, perPage: 20, total: 21, pageCount: 2}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
      assert {:ok, rows, 1} =
               NewYou.Commerce.PaystackListPage.fetch(
                 :payment,
                 ~U[2026-01-01 00:00:00Z],
                 ~U[2026-01-02 00:00:00Z],
                 0,
                 listener
               )

      assert length(rows) == 20
    end)
  end

  test "rejects an oversized response at the loopback transport boundary" do
    reply = fn conn, _ -> Plug.Conn.send_resp(conn, 200, String.duplicate("x", 262_145)) end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
      assert {:error, :invalid_page} =
               NewYou.Commerce.PaystackListPage.fetch(
                 :payment,
                 ~U[2026-01-01 00:00:00Z],
                 ~U[2026-01-02 00:00:00Z],
                 0,
                 listener
               )
    end)
  end
end
