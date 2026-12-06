defmodule NewYou.Commerce.PaystackCampaignTransportTest do
  use ExUnit.Case, async: false

  alias NewYou.Commerce.{HostedCheckoutReceiver, PaystackCampaignTransport, PaystackCheckout}

  @primary String.duplicate("a", 32)
  @secondary "excess-" <> String.duplicate("b", 32)
  @refund String.duplicate("c", 32)
  @denied %Req.TransportError{reason: :campaign_budget_unavailable}

  setup do
    root = Path.join(System.tmp_dir!(), "newyou-campaign-#{System.unique_integer([:positive])}")
    directory = Path.join(root, "ledger")
    File.mkdir_p!(directory)
    File.chmod!(root, 0o700)
    File.chmod!(directory, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    %{binding: %{ledger_directory: directory, expires_at: System.system_time(:second) + 90}}
  end

  test "dispute reads cannot consume the legacy campaign ledger", %{binding: binding} do
    previous_binding = Application.get_env(:new_you, :campaign_binding)
    previous_scope = System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE")

    try do
      Application.put_env(:new_you, :campaign_binding, binding)
      System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE", "731:1")
      request = Req.new(method: :get, url: "https://api.paystack.co/dispute/731")

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.attach_dispute_read(request, 1)

      assert [] = File.ls!(binding.ledger_directory)
    after
      if is_nil(previous_binding),
        do: Application.delete_env(:new_you, :campaign_binding),
        else: Application.put_env(:new_you, :campaign_binding, previous_binding)

      if is_nil(previous_scope),
        do: System.delete_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE"),
        else: System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE", previous_scope)
    end
  end

  test "generic campaign transport rejects dispute reads before reservation and IO", %{
    binding: binding
  } do
    previous_binding = Application.get_env(:new_you, :campaign_binding)
    parent = self()

    try do
      Application.put_env(:new_you, :campaign_binding, binding)
      request = Req.new(method: :get, url: "https://api.paystack.co/dispute/731")

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.attach(request, {:dispute_read, 1})

      reply = fn conn, _ ->
        send(parent, {:unexpected_dispute_request, conn.method, conn.request_path})
        HostedCheckoutReceiver.json(conn, 200, %{status: true})
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        request =
          request(
            listener,
            binding,
            {:dispute_read, 1},
            :get,
            "/dispute/731",
            "dispute_read_1"
          )

        denied(request)
        assert drain(tag, false) == %{}
        refute_receive {:unexpected_dispute_request, _, _}
        assert [] = File.ls!(binding.ledger_directory)
      end)
    after
      if is_nil(previous_binding),
        do: Application.delete_env(:new_you, :campaign_binding),
        else: Application.put_env(:new_you, :campaign_binding, previous_binding)
    end
  end

  test "counts the exact 19 exchanges in Finch and rejects further phases, pages and completions",
       %{
         binding: binding
       } do
    owner = self()

    reply = fn conn, _ ->
      [slot] = Plug.Conn.get_req_header(conn, "x-test-slot")
      reserved = File.read(Path.join(binding.ledger_directory, slot))
      send(owner, {:receiver_reservation, conn.method, slot, reserved})

      if slot == "refund_create" do
        send(owner, {:refund_pending, self()})

        receive do
          :release_refund -> :ok
        after
          1_500 -> raise "test did not release the refund response"
        end
      end

      HostedCheckoutReceiver.json(conn, 200, %{status: true})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      init = "/transaction/initialize"

      denied(
        request(listener, binding, :secondary_initialize, :post, init, "secondary_initialize")
      )

      denied(
        request(
          listener,
          binding,
          :primary_verify,
          :get,
          "/transaction/verify/" <> @primary,
          "primary_verify"
        )
      )

      accepted(request(listener, binding, :primary_initialize, :post, init, "primary_initialize"))
      accepted_hosted(binding, :primary)

      accepted(
        request(
          listener,
          binding,
          :primary_verify,
          :get,
          "/transaction/verify/" <> @primary,
          "primary_verify"
        )
      )

      accepted(
        request(listener, binding, :secondary_initialize, :post, init, "secondary_initialize")
      )

      accepted_hosted(binding, :secondary)

      accepted(
        request(
          listener,
          binding,
          :secondary_verify,
          :get,
          "/transaction/verify/" <> @secondary,
          "secondary_verify"
        )
      )

      create =
        request(listener, binding, :refund_create, :post, "/refund", "refund_create")
        |> Req.Request.merge_options(receive_timeout: 2_000, request_timeout: 3_000)

      task = Task.async(fn -> Req.Request.run_request(create) end)
      assert_receive {:refund_pending, receiver}, 1_000
      refute PaystackCampaignTransport.scheduled_ready?(binding)
      assert :not_started = PaystackCampaignTransport.scheduled_disposition(binding)
      assert {:ok, 0} = PaystackCampaignTransport.scheduled_exchange_count(binding)

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.open_round(:scheduled, binding)

      send(receiver, :release_refund)
      assert {_, %Req.Response{status: 200}} = Task.await(task)
      assert PaystackCampaignTransport.scheduled_ready?(binding)

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.open_round(:manual, binding)

      for round <- [:scheduled, :manual] do
        assert :ok = PaystackCampaignTransport.open_round(round, binding)

        if round == :scheduled,
          do: assert(:started = PaystackCampaignTransport.scheduled_disposition(binding))

        assert {:error, :campaign_budget_unavailable} =
                 PaystackCampaignTransport.open_round(round, binding)

        denied(list_request(listener, binding, round, "reference", @refund, 2))
        duplicate_query = "/refund?reference=#{@refund}&reference=#{@refund}&page=1&perPage=10"
        denied(request(listener, binding, round, :get, duplicate_query, "duplicate_query"))

        for {filter, value} <- [{"reference", @refund}, {"transaction", "71"}], page <- 1..3 do
          accepted(list_request(listener, binding, round, filter, value, page))
        end

        denied(list_request(listener, binding, round, "transaction", "71", 4))
        accepted(request(listener, binding, round, :get, "/refund/91", "#{round}_fetch"))
        denied(request(listener, binding, round, :get, "/refund/92", "#{round}_fetch"))

        if round == :scheduled,
          do: assert(:ok = PaystackCampaignTransport.finish_scheduled(binding))
      end

      denied(request(listener, binding, :refund_create, :post, "/refund", "refund_create"))
      denied(request(listener, binding, :primary_initialize, :post, init, "primary_initialize"))
      assert :finished = PaystackCampaignTransport.scheduled_disposition(binding)
      assert {:ok, 7} = PaystackCampaignTransport.scheduled_exchange_count(binding)
      assert drain(tag) == %{"POST" => 3, "GET" => 16}

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.open_settlement_recovery(binding)
    end)
  end

  test "recovery spends three of the remaining legacy GET slots without rewriting any", %{
    binding: binding
  } do
    seed_get_slots(binding, 1)
    before = ledger_bytes(binding)

    reply = fn conn, _ -> HostedCheckoutReceiver.json(conn, 200, %{status: true}) end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      recovery = {:settlement_recovery, @refund, "71", "91"}
      assert :ok = PaystackCampaignTransport.open_settlement_recovery(binding)

      assert {:error, :campaign_budget_unavailable} =
               PaystackCampaignTransport.open_settlement_recovery(binding)

      denied(request(listener, binding, recovery, :post, "/refund", "unexpected"))
      denied(request(listener, binding, recovery, :get, "/refund/91", "unexpected"))

      denied(
        request(
          listener,
          binding,
          recovery,
          :get,
          "/refund?reference=#{@refund}&page=2&perPage=10",
          "unexpected"
        )
      )

      denied(
        request(
          listener,
          binding,
          recovery,
          :get,
          "/refund?transaction=72&page=1&perPage=10",
          "unexpected"
        )
      )

      accepted(
        request(
          listener,
          binding,
          recovery,
          :get,
          "/refund?reference=#{@refund}&page=1&perPage=10",
          "settlement_recovery_reference"
        )
      )

      accepted(
        request(
          listener,
          binding,
          recovery,
          :get,
          "/refund?transaction=71&page=1&perPage=10",
          "settlement_recovery_transaction"
        )
      )

      denied(request(listener, binding, recovery, :get, "/refund/92", "unexpected"))

      accepted(
        request(listener, binding, recovery, :get, "/refund/91", "settlement_recovery_fetch")
      )

      denied(request(listener, binding, recovery, :get, "/refund/91", "unexpected"))
      assert drain(tag, false) == %{"GET" => 3}

      for round <- [:scheduled, :manual],
          filter <- ["reference", "transaction"],
          page <- [2, 3] do
        value = if filter == "reference", do: @refund, else: "71"
        _ = Req.Request.run_request(list_request(listener, binding, round, filter, value, page))
      end

      assert drain(tag, false) == %{"GET" => 5}
      assert Map.take(ledger_bytes(binding), Map.keys(before)) == before
    end)
  end

  test "recovery with only two remaining GET slots leaves the ledger unchanged", %{
    binding: binding
  } do
    seed_get_slots(binding, 3, ~w(manual_reference_3 manual_transaction_3))
    before = ledger_bytes(binding)

    assert {:error, :campaign_budget_unavailable} =
             PaystackCampaignTransport.open_settlement_recovery(binding)

    assert ledger_bytes(binding) == before
  end

  test "a historical recovery without parked capacity denies remaining legacy GETs", %{
    binding: binding
  } do
    seed_get_slots(binding, 1)

    for slot <-
          ~w(settlement_recovery settlement_recovery_reference settlement_recovery_transaction settlement_recovery_fetch) do
      path = Path.join(binding.ledger_directory, slot)
      File.write!(path, "retained")
      File.chmod!(path, 0o600)
    end

    before = ledger_bytes(binding)
    reply = fn conn, _ -> HostedCheckoutReceiver.json(conn, 200, %{status: true}) end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      denied(list_request(listener, binding, :manual, "reference", @refund, 2))
      assert drain(tag, false) == %{}
      assert ledger_bytes(binding) == before
    end)
  end

  defp seed_get_slots(binding, pages, excluded \\ []) do
    lists =
      for round <- [:scheduled, :manual],
          filter <- ["reference", "transaction"],
          page <- 1..pages,
          do: "#{round}_#{filter}_#{page}"

    for slot <-
          ~w(primary_verify secondary_verify scheduled_finished scheduled_fetch manual manual_fetch) ++
            (lists -- excluded) do
      path = Path.join(binding.ledger_directory, slot)
      File.write!(path, "retained")
      File.chmod!(path, 0o600)
    end
  end

  defp ledger_bytes(binding) do
    Map.new(File.ls!(binding.ledger_directory), fn name ->
      {name, File.read!(Path.join(binding.ledger_directory, name))}
    end)
  end

  test "a redirect or retryable upstream error consumes one send and cannot redirect or retry", %{
    binding: binding
  } do
    reply = fn conn, _ ->
      case Plug.Conn.get_req_header(conn, "x-test-slot") do
        ["primary_initialize"] ->
          conn
          |> Plug.Conn.put_resp_header("location", "/no-second-send")
          |> Plug.Conn.send_resp(307, "")

        ["primary_verify"] ->
          conn
          |> Plug.Conn.put_resp_header("retry-after", "0")
          |> Plug.Conn.send_resp(503, "")
      end
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      init =
        request(
          listener,
          binding,
          :primary_initialize,
          :post,
          "/transaction/initialize",
          "primary_initialize"
        )

      assert {_, %Req.Response{status: 307}} = Req.Request.run_request(init)
      denied(init)
      accepted_hosted(binding, :primary)

      verify =
        request(
          listener,
          binding,
          :primary_verify,
          :get,
          "/transaction/verify/" <> @primary,
          "primary_verify"
        )

      assert {_, %Req.Response{status: 503}} = Req.Request.run_request(verify)
      denied(verify)

      assert drain(tag, false) == %{"POST" => 1, "GET" => 1}
    end)
  end

  @tag capture_log: true
  test "only one concurrent sender reaches the receiver and a lost response stays spent", %{
    binding: binding
  } do
    reply = fn _conn, _ -> Process.exit(self(), :kill) end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      req =
        request(
          listener,
          binding,
          :primary_initialize,
          :post,
          "/transaction/initialize",
          "primary_initialize"
        )

      results =
        1..8
        |> Task.async_stream(fn _ -> Req.Request.run_request(req) |> elem(1) end,
          max_concurrency: 8,
          timeout: 6_000
        )
        |> Enum.to_list()

      assert Enum.count(results, &(&1 == {:ok, @denied})) == 7
      assert Enum.count(results, fn {:ok, result} -> is_exception(result) end) == 8

      assert Task.async(fn -> Req.Request.run_request(req) |> elem(1) end) |> Task.await() ==
               @denied

      assert_fresh_beam_denies(binding, listener)
      assert drain(tag, false) == %{"POST" => 1}
    end)
  end

  test "an unsafe option, wrong destination or expired record causes zero egress", %{
    binding: binding
  } do
    HostedCheckoutReceiver.with_bound_receiver(
      fn conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{})
      end,
      fn listener, tag ->
        req =
          request(
            listener,
            binding,
            :primary_initialize,
            :post,
            "/transaction/initialize",
            "primary_initialize"
          )

        denied(Req.Request.merge_options(req, retry: :safe_transient))
        denied(Req.Request.merge_options(req, redirect: true))

        denied(
          Req.Request.merge_options(req, finch: [unix_socket: "/unapproved"] ++ req.options.finch)
        )

        denied(%{req | url: %{req.url | host: "invalid.example"}})

        expired = %{binding | expires_at: System.system_time(:second)}

        denied(
          request(
            listener,
            expired,
            :primary_initialize,
            :post,
            "/transaction/initialize",
            "primary_initialize"
          )
        )

        assert drain(tag, false) == %{}
      end
    )
  end

  test "the application opt-in installs a fail-closed adapter before a provider send", %{
    binding: binding
  } do
    req =
      Req.Request.new(
        method: :get,
        url: "https://api.paystack.co/transaction/verify/" <> @primary
      )

    assert PaystackCampaignTransport.attach(req, :primary_verify) == req

    Application.put_env(:new_you, :campaign_binding, binding)
    on_exit(fn -> Application.delete_env(:new_you, :campaign_binding) end)

    guarded = PaystackCampaignTransport.attach(req, :primary_verify)
    assert guarded.adapter == PaystackCampaignTransport
    denied(guarded)
    assert File.ls!(binding.ledger_directory) == []
  end

  defp request(listener, binding, op, method, path, slot, options \\ []) do
    {origin, connect_options} = PaystackCheckout.loopback_connection(listener)
    {transport, collect} = PaystackCheckout.transport_options(connect_options, 500)

    Req.Request.new(
      method: method,
      url: origin <> path,
      headers: [{"x-test-slot", slot}],
      options: options ++ transport
    )
    |> Req.Steps.attach()
    |> Map.replace!(:into, collect)
    |> PaystackCampaignTransport.attach_loopback(op, binding, URI.parse(origin))
  end

  defp list_request(listener, binding, round, filter, value, page) do
    request(listener, binding, round, :get, "/refund", "#{round}_#{filter}_#{page}",
      params: [{filter, value}, {"page", page}, {"perPage", 10}]
    )
  end

  defp accepted(req), do: assert({_, %Req.Response{status: 200}} = Req.Request.run_request(req))
  defp denied(req), do: assert({_, @denied} = Req.Request.run_request(req))

  defp accepted_hosted(binding, source) do
    assert :ok = PaystackCampaignTransport.reserve_hosted_completion(source, binding)

    assert {:error, :campaign_budget_unavailable} =
             PaystackCampaignTransport.reserve_hosted_completion(source, binding)
  end

  defp assert_fresh_beam_denies(binding, listener) do
    paths =
      :code.get_path()
      |> Enum.map(&List.to_string/1)
      |> Enum.flat_map(&["-pa", &1])

    probe = """
    [directory, expiry, port] = System.argv()
    origin = URI.parse("https://127.0.0.1:" <> port)
    binding = %{ledger_directory: directory, expires_at: String.to_integer(expiry)}
    {options, collect} = NewYou.Commerce.PaystackCheckout.transport_options(
      [transport_opts: [verify: :verify_peer]], 500
    )
    request =
      Req.Request.new(method: :post, url: URI.to_string(origin) <> "/transaction/initialize", options: options)
      |> Req.Steps.attach()
      |> Map.replace!(:into, collect)
      |> NewYou.Commerce.PaystackCampaignTransport.attach_loopback(:primary_initialize, binding, origin)
    {_, %Req.TransportError{reason: :campaign_budget_unavailable}} = Req.Request.run_request(request)
    """

    assert {"", 0} =
             System.cmd(
               "elixir",
               paths ++
                 [
                   "-e",
                   probe,
                   "--",
                   binding.ledger_directory,
                   Integer.to_string(binding.expires_at),
                   Integer.to_string(listener.port)
                 ],
               env: [{"ERL_FLAGS", "+S 2:2"}],
               stderr_to_stdout: true
             )
  end

  defp drain(tag, check_reservation? \\ true) do
    messages = observations(tag, check_reservation?, [])
    Enum.frequencies(messages)
  end

  defp observations(tag, check_reservation?, methods) do
    receive do
      {^tag, method, _path, _headers, _payload} ->
        if check_reservation? do
          assert_receive {:receiver_reservation, ^method, _slot, {:ok, timestamp}}
          assert {:ok, _, 0} = DateTime.from_iso8601(String.trim(timestamp))
        end

        observations(tag, check_reservation?, [method | methods])
    after
      100 -> methods
    end
  end
end
