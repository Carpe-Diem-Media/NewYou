defmodule NewYou.Commerce.PaystackRefundObservationTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.{HostedCheckoutReceiver, PaystackCheckout, PaystackRefundObservation}

  @expected %{
    transaction_id: "9007199254740993",
    reference: "refund-synthetic-01",
    amount_minor: 10_000,
    currency: "ZAR"
  }

  test "qualifies only the exact TEST refund and preserves a lossless provider ID" do
    data = refund()

    assert {:ok,
            %{
              provider_refund_id: "9007199254740995",
              status: :needs_attention,
              reference: "refund-synthetic-01"
            }} = PaystackRefundObservation.fetch(response(200, data), @expected)

    for {key, changed} <- [
          {"id", 9_007_199_254_740_995.0},
          {"domain", "live"},
          {"reference", "refund-synthetic-02"},
          {"transaction", 9_007_199_254_740_994},
          {"currency", "USD"},
          {"amount", 39_900},
          {"status", "reversed"}
        ] do
      assert {:unresolved, :unqualified_refund} =
               PaystackRefundObservation.fetch(
                 response(200, Map.put(data, key, changed)),
                 @expected
               )
    end
  end

  test "qualifies the signed-event shape separately from numeric List and Fetch evidence" do
    webhook = %{
      "id" => "9007199254740995",
      "reference" => "refund-synthetic-01",
      "refund_reference" => nil,
      "transaction_reference" => "excess-synthetic",
      "integration" => 123,
      "amount" => 10_000,
      "currency" => "ZAR",
      "domain" => "test",
      "status" => "processed"
    }

    expected =
      Map.merge(@expected, %{
        transaction_reference: "excess-synthetic",
        provider_refund_id: "9007199254740995",
        provider_integration: 123
      })

    assert {:ok, %{status: :processed}} =
             PaystackRefundObservation.qualify_webhook(webhook, expected)

    assert {:unresolved, {:unknown_status, %{provider_refund_id: "9007199254740995"}}} =
             PaystackRefundObservation.qualify_webhook(
               Map.put(webhook, "status", "new-provider-state"),
               expected
             )

    assert {:unresolved, :unqualified_refund} =
             PaystackRefundObservation.qualify_webhook(
               webhook |> Map.put("status", "new-provider-state") |> Map.put("amount", 10_001),
               expected
             )

    assert {:unresolved, :unqualified_refund} =
             PaystackRefundObservation.fetch(response(200, webhook), expected)

    different_id = Map.put(webhook, "id", "9007199254740996")

    assert {:unresolved, :unqualified_refund} =
             PaystackRefundObservation.qualify_webhook(different_id, expected)

    assert {:unresolved, {:unknown_conflicting_id, %{provider_refund_id: "9007199254740996"}}} =
             PaystackRefundObservation.qualify_webhook(
               Map.put(different_id, "status", "new-provider-state"),
               expected
             )

    for {key, value} <- [
          {"integration", 124},
          {"transaction_reference", "excess-other"},
          {"reference", "refund-synthetic-02"},
          {"amount", 10_001},
          {"currency", "USD"},
          {"domain", "live"}
        ] do
      assert {:unresolved, :unqualified_refund} =
               PaystackRefundObservation.qualify_webhook(Map.put(webhook, key, value), expected)

      assert {:unresolved, :unqualified_refund} =
               PaystackRefundObservation.qualify_webhook(
                 webhook |> Map.put("status", "new-provider-state") |> Map.put(key, value),
                 expected
               )
    end
  end

  test "refund schema additions are tolerated while missing or malformed match fields stay unresolved" do
    data = refund()
    assert {:ok, accepted} = PaystackRefundObservation.fetch(response(200, data), @expected)

    for addition <- [%{"future_field" => %{"private" => "not retained"}}, %{"optional" => nil}] do
      assert {:ok, ^accepted} =
               PaystackRefundObservation.fetch(
                 response(200, Map.merge(data, addition)),
                 @expected
               )
    end

    for key <- ~w(id reference transaction domain currency amount status),
        invalid <- [Map.delete(data, key), Map.put(data, key, nil), Map.put(data, key, %{})] do
      assert {:unresolved, :unqualified_refund} =
               PaystackRefundObservation.fetch(response(200, invalid), @expected)
    end

    assert {:unresolved, :unqualified_refund} =
             PaystackRefundObservation.fetch(
               response(200, Map.put(data, "status", "future")),
               @expected
             )
  end

  test "keeps the documented duplicate and observed in-progress response fenced" do
    for {status, message, result} <- [
          {409, "A refund with reference refund-synthetic-01 already exists",
           :duplicate_reference},
          {403, "A refund for this transaction is already in progress", :refund_in_progress},
          {403, "Request forbidden", :unrecognized_response}
        ] do
      body = Jason.encode!(%{"status" => false, "message" => message})

      assert {:unresolved, ^result} =
               PaystackRefundObservation.fetch(
                 %Req.Response{status: status, body: body},
                 @expected
               )
    end
  end

  test "accepts only a complete filtered page sequence, including empty pages" do
    data = refund()

    assert {:ok, [^data], nil} =
             PaystackRefundObservation.page(list_response([data], 1, 1), 1, 20)

    assert {:ok, [], nil} = PaystackRefundObservation.page(list_response([], 0, 0), 1, 20)

    assert {:unresolved, :invalid_page} =
             PaystackRefundObservation.page(list_response([], 1, 1), 1, 20)
  end

  test "corroborates the same refund across both filters and numeric fetch" do
    accepted = refund()

    other_component = %{
      accepted
      | "id" => 9_007_199_254_740_997,
        "reference" => "other-component"
    }

    processed = %{accepted | "status" => "processed"}

    assert {:ok, %{provider_refund_id: "9007199254740995", status: :processed}} =
             PaystackRefundObservation.reconcile(
               [accepted],
               [other_component, accepted],
               response(200, processed),
               @expected
             )

    conflicting = %{accepted | "id" => 9_007_199_254_740_996}

    for {by_reference, by_source, fetched} <- [
          {[], [], processed},
          {[accepted], [conflicting], processed},
          {[accepted], [accepted, conflicting], processed},
          {[accepted], [accepted, %{other_component | "id" => "9007199254740995"}], processed},
          {[%{accepted | "status" => "failed"}], [accepted], processed},
          {[accepted], [accepted], %{processed | "id" => conflicting["id"]}}
        ] do
      assert {:unresolved, :uncorroborated_refund} =
               PaystackRefundObservation.reconcile(
                 by_reference,
                 by_source,
                 response(200, fetched),
                 @expected
               )
    end
  end

  test "never fetches a refund on the strength of one filter" do
    accepted = refund()
    fetch = fn _ -> flunk("sent uncorroborated numeric Fetch") end

    for source <- [[], [%{accepted | "id" => "9007199254740996"}]] do
      assert {:unresolved, :uncorroborated_refund} =
               PaystackRefundObservation.reconcile_with_fetch(
                 [accepted],
                 source,
                 @expected,
                 fetch
               )
    end
  end

  test "collects complete bounded pages and fences missing pages, drift and repeated identities" do
    first = refund()
    second = %{first | "id" => 9_007_199_254_740_996, "reference" => "second-refund"}
    page_one = paginated(first, 1, 2)
    page_two = paginated(second, 2, 2)

    read = fn
      1 -> page_one
      2 -> page_two
    end

    assert {:ok, [^first, ^second]} = PaystackRefundObservation.collect(read, 1, 2)

    assert {:unresolved, :collection_limit} =
             PaystackRefundObservation.collect(fn 1 -> page_one end, 1, 1)

    for invalid <- [
          nil,
          paginated(second, 2, 3),
          paginated(second, 1, 2),
          paginated(%{second | "id" => "9007199254740995"}, 2, 2),
          paginated(%{second | "reference" => String.upcase(first["reference"])}, 2, 2)
        ] do
      read = fn
        1 -> page_one
        2 -> invalid
      end

      assert {:unresolved, _} = PaystackRefundObservation.collect(read, 1, 2)
    end
  end

  defp paginated(row, page, total) do
    body = %{
      "status" => true,
      "data" => [row],
      "meta" => %{"page" => page, "perPage" => 1, "total" => total, "pageCount" => total}
    }

    %Req.Response{status: 200, body: Jason.encode!(body)}
  end

  test "requires fresh v1 authentication and matching refund event status before qualification" do
    secret = "whsec_synthetic_refund_proof"
    epoch = 1_800_000_000
    raw = Jason.encode!(%{"event" => "refund.needs-attention", "data" => refund()})
    signature = signed_header(raw, secret, epoch)
    mode = {:v1, [secret]}

    assert {:ok, %{status: :needs_attention, provider_refund_id: "9007199254740995"}} =
             PaystackRefundObservation.signed(raw, [signature], mode, epoch, @expected)

    assert {:error, :unauthenticated} =
             PaystackRefundObservation.signed(raw <> " ", [signature], mode, epoch, @expected)

    assert {:error, :unauthenticated} =
             PaystackRefundObservation.signed(raw, [signature], mode, epoch + 301, @expected)

    mismatched = Jason.encode!(%{"event" => "refund.processed", "data" => refund()})

    assert {:unresolved, :event_status_mismatch} =
             PaystackRefundObservation.signed(
               mismatched,
               [signed_header(mismatched, secret, epoch)],
               mode,
               epoch,
               @expected
             )
  end

  defp signed_header(raw, secret, epoch) do
    digest = :crypto.mac(:hmac, :sha512, secret, [Integer.to_string(epoch), ".", raw])
    "t=#{epoch},v1=key:" <> Base.encode16(digest, case: :lower)
  end

  test "uses the pinned HTTP stack for exact reference, transaction and numeric lookups" do
    refund = refund()
    test_pid = self()

    reply = fn conn, _ ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {conn.request_path, conn.query_params})

      data =
        if conn.request_path == "/refund" do
          %{
            status: true,
            data: [refund],
            meta: %{page: 1, perPage: 20, total: 1, pageCount: 1}
          }
        else
          %{status: true, data: refund}
        end

      HostedCheckoutReceiver.json(conn, 200, data)
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      for {filter, value} <- [
            {:reference, @expected.reference},
            {:transaction, @expected.transaction_id}
          ] do
        read_page = fn page ->
          request = PaystackCheckout.build_refund_lookup({filter, value, page, 20}, listener)
          assert {_, %Req.Response{} = response} = Req.Request.run_request(request)
          response
        end

        assert {:ok, [^refund]} = PaystackRefundObservation.collect(read_page, 20, 3)
        assert_receive {^tag, "GET", "/refund", _, %{}}

        query = %{Atom.to_string(filter) => value, "page" => "1", "perPage" => "20"}
        assert_receive {"/refund", ^query}
      end

      request = PaystackCheckout.build_refund_lookup({:id, "9007199254740995"}, listener)
      assert {_, %Req.Response{} = response} = Req.Request.run_request(request)

      assert {:ok, %{provider_refund_id: "9007199254740995"}} =
               PaystackRefundObservation.fetch(response, @expected)

      assert_receive {^tag, "GET", "/refund/9007199254740995", _, %{}}
      assert_receive {"/refund/9007199254740995", %{}}
    end)
  end

  test "the configured HTTP stack emits one refund POST when the receiver drops its response" do
    {:ok, listener} =
      :gen_tcp.listen(0, [:binary, active: false, packet: :raw, ip: {127, 0, 0, 1}])

    on_exit(fn -> :gen_tcp.close(listener) end)
    {:ok, port} = :inet.port(listener)

    receiver =
      Task.async(fn ->
        # The client owns the connection deadline and Task.await bounds the
        # assertion. Do not start a second deadline before the request starts.
        {:ok, socket} = :gen_tcp.accept(listener)
        {headers, body} = read_request(socket, "")
        :ok = :gen_tcp.close(socket)
        {headers, Jason.decode!(body), :gen_tcp.accept(listener, 600)}
      end)

    {options, collect} = PaystackCheckout.transport_options([], 500)

    {_, %Req.TransportError{}} =
      Req.Request.new(
        method: :post,
        url: "http://127.0.0.1:#{port}/refund",
        options: [json: %{reference: @expected.reference, amount: 10_000}] ++ options
      )
      |> Req.Steps.attach()
      |> Map.replace!(:into, collect)
      |> Req.Request.run_request()

    assert {"POST /refund HTTP/1.1" <> _, %{"amount" => 10_000, "reference" => reference},
            {:error, :timeout}} = Task.await(receiver)

    assert reference == @expected.reference
  end

  defp read_request(socket, received) do
    with [headers, body] <- :binary.split(received, "\r\n\r\n"),
         [_, length] <- Regex.run(~r/\r\ncontent-length: (\d+)/i, headers),
         true <- byte_size(body) == String.to_integer(length) do
      {headers, body}
    else
      _ ->
        {:ok, chunk} = :gen_tcp.recv(socket, 0, 1_000)
        read_request(socket, received <> chunk)
    end
  end

  defp refund do
    %{
      "id" => 9_007_199_254_740_995,
      "domain" => "test",
      "reference" => @expected.reference,
      "transaction" => %{"id" => 9_007_199_254_740_993},
      "currency" => "ZAR",
      "amount" => 10_000,
      "status" => "needs-attention"
    }
  end

  defp response(status, data) do
    %Req.Response{status: status, body: Jason.encode!(%{"status" => true, "data" => data})}
  end

  defp list_response(rows, total, pages) do
    body = %{
      "status" => true,
      "data" => rows,
      "meta" => %{"page" => 1, "perPage" => 20, "total" => total, "pageCount" => pages}
    }

    %Req.Response{status: 200, body: Jason.encode!(body)}
  end
end
