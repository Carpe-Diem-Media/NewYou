defmodule NewYou.Proof.PaystackReceiver do
  @moduledoc false
  @host ~c"api.paystack.co"

  def start(directory, plug) do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, @host}]}

    signature = [key: {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}}, digest: :sha256]
    ca = :public_key.pkix_test_root_cert(~c"NewYou DEV checkout proof CA", signature)

    %{server_config: server_config} =
      :public_key.pkix_test_data(%{
        server_chain: %{root: ca, intermediates: [], peer: signature ++ [extensions: [san]]},
        client_chain: %{root: ca, intermediates: [], peer: signature}
      })

    trust = Path.join(directory, "receiver.pem")
    File.write!(trust, :public_key.pem_encode([{:Certificate, ca.cert, :not_encrypted}]))

    {:ok, server} =
      Bandit.start_link(
        plug: {plug, self()},
        scheme: :https,
        ip: {127, 0, 0, 1},
        port: 443,
        startup_log: false,
        thousand_island_options: [transport_options: Keyword.take(server_config, [:cert, :key])]
      )

    server
  end
end

defmodule NewYou.Proof.ListCompatibility do
  @moduledoc false
  alias NewYou.Commerce.PaystackListCompatibility
  @host ~c"api.paystack.co"
  @key "rk_test_offline_list_canary"
  @pin "NEWYOU_LIST_APPROVAL_SHA256"
  @secret "NEW_YOU_TEST_RECON_READ_ONLY"
  @paths %{
    payment:
      "/transaction?page=1&perPage=20&from=2026-12-03T18%3A00%3A32Z&to=2026-12-03T18%3A00%3A34Z",
    refund: "/refund?page=1&perPage=20&from=2026-12-03T18%3A02%3A40Z&to=2026-12-03T18%3A15%3A33Z"
  }

  def run(root) do
    :dev = Mix.env()
    {:ok, {127, 0, 0, 1}} = :inet.getaddr(@host, :inet)
    {:error, _} = :inet.getaddr(@host, :inet6)
    directory = Path.join(root, "well292-fixtures")
    File.mkdir!(directory)
    previous = Application.get_env(:new_you, :campaign_binding)

    env =
      Map.new(
        ["WELL292_REPLY", @pin, @secret, "NEW_YOU_PAYSTACK_TEST_ENABLED"],
        &{&1, System.get_env(&1)}
      )

    System.put_env(@secret, @key)
    System.put_env("NEW_YOU_PAYSTACK_TEST_ENABLED", "true")
    System.delete_env("WELL292_REPLY")
    :ok = :logger.add_handler(:well292, __MODULE__, %{config: %{owner: self()}})

    try do
      before = owner_state()
      denied_cases(directory)

      # First request uses an untrusted CA. The slot is consumed before TLS.
      ledger = approve(directory, :payment)
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      true = File.regular?(Path.join(ledger, "compatibility_payment"))
      quiet()
      :ok = :public_key.cacerts_load(String.to_charlist(Path.join(root, "receiver.pem")))
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)

      approve(directory, :payment)

      results =
        1..4
        |> Task.async_stream(fn _ -> PaystackListCompatibility.observe(:payment) end,
          max_concurrency: 4,
          timeout: 12_000
        )
        |> Enum.frequencies()

      %{{:ok, {:ok, 1}} => 1, {:ok, {:error, :unavailable}} => 3} = results
      expect(:payment)
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      quiet()
      approve(directory, :refund)
      true = PaystackListCompatibility.observe(:refund) == {:ok, %{processed: 2, failed: 1}}
      expect(:refund)

      withdraw_after_reservation(directory)

      # Cut the caller after durable reservation but before transmission.
      approve(directory, :payment)
      binding = Application.fetch_env!(:new_you, :campaign_binding)

      {pid, ref} =
        spawn_monitor(fn ->
          :ok = NewYou.Commerce.PaystackCampaignTransport.reserve_list(binding, :payment)
          exit(:interrupted)
        end)

      receive do
        {:DOWN, ^ref, :process, ^pid, :interrupted} -> :ok
      after
        2000 -> raise "reservation cut failed"
      end

      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      quiet()

      for {mode, reason} <- [
            {"lost", :unavailable},
            {"redirect", :invalid_page},
            {"malformed", :invalid_page},
            {"ambiguous", :invalid_page},
            {"oversized", :invalid_page},
            {"page", :invalid_page},
            {"rate", :rate_limited}
          ] do
        ledger = approve(directory, :payment)
        System.put_env("WELL292_REPLY", mode)
        {:error, ^reason} = PaystackListCompatibility.observe(:payment)
        expect(:payment)
        true = File.regular?(Path.join(ledger, "compatibility_payment"))
        {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
        if mode == "lost", do: fresh_reservation_check(ledger)
        quiet()
      end

      ledger = approve(directory, :refund)
      {:error, :unavailable} = PaystackListCompatibility.observe(:refund)
      false = File.exists?(Path.join(ledger, "compatibility_refund"))

      %{unavailable_until: deadline, token: nil} =
        Ash.get!(NewYou.Commerce.PaystackVerifyGate, :voelgoedwinkel_test_list, authorize?: false)

      true = DateTime.diff(deadline, DateTime.utc_now()) >= 110
      quiet()
      ^before = owner_state()

      IO.puts(
        "WELL-292 DEV List proof passed: 8 payment GETs, 1 refund GET (2 processed, 1 failed), 0 unauthorized or repeated sends, unchanged owners"
      )
    after
      :ok = :logger.remove_handler(:well292)

      if previous,
        do: Application.put_env(:new_you, :campaign_binding, previous),
        else: Application.delete_env(:new_you, :campaign_binding)

      Enum.each(env, fn {k, v} -> if v, do: System.put_env(k, v), else: System.delete_env(k) end)
      File.rm_rf!(directory)
    end
  end

  defp withdraw_after_reservation(directory) do
    ledger = approve(directory, :payment)
    slot = Path.join(ledger, "compatibility_payment")
    pin = System.fetch_env!(@pin)
    handler = make_ref()

    :ok =
      :telemetry.attach(
        handler,
        [:ash, Ash.Domain.Info.short_name(NewYou.Commerce), :read, :start],
        &__MODULE__.withdraw/4,
        {self(), slot}
      )

    try do
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      nil = System.get_env(@pin)
      true = File.regular?(slot)
    after
      :ok = :telemetry.detach(handler)
      System.put_env(@pin, pin)
    end

    {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
    quiet()
  end

  # The committed lease recheck runs synchronously after the exclusive slot creation.
  def withdraw(_, _, %{resource: resource}, {owner, slot}) do
    if self() == owner and resource == NewYou.Commerce.PaystackVerifyGate and File.regular?(slot),
      do: System.delete_env(@pin)
  end

  defp denied_cases(directory) do
    Application.delete_env(:new_you, :campaign_binding)
    {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
    url = "GET https://api.paystack.co" <> @paths.payment

    for changes <- [
          %{"operation" => "WELL-190/" <> Ecto.UUID.generate()},
          %{"allocation" => "other"},
          %{"ledger" => directory},
          %{"integration" => "voelgoedwinkel_live"},
          %{"account_evidence" => ""},
          %{"synthetic_dataset" => nil},
          %{"expires_at" => System.system_time(:second) - 1},
          %{"grants" => ["transactions:write"]},
          %{"credential" => digest("another")},
          %{"request" => url <> "&page=1"},
          %{"request" => url <> "&currency=ZAR"},
          %{"request" => String.replace(url, "page=1", "page=2")},
          %{"request" => String.replace(url, "32Z", "31Z")},
          %{"request" => String.replace(url, "api.paystack.co", "other.invalid")},
          %{"request" => String.replace(url, "GET", "POST")},
          %{"request" => String.replace(url, "perPage=20", "perPage=10")},
          %{"request" => String.replace(url, "/transaction", "/refund")},
          %{"headers" => %{}},
          %{"body" => "extra"}
        ] do
      ledger = approve(directory, :payment, changes)
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      false = File.exists?(Path.join(ledger, "compatibility_payment"))
    end

    ledger = approve(directory, :payment)
    {:error, :unavailable} = PaystackListCompatibility.observe(:dispute)
    {:error, :unavailable} = PaystackListCompatibility.observe(:refund)

    {:ok, {:error, :unavailable}} =
      NewYou.Repo.transaction(fn -> PaystackListCompatibility.observe(:payment) end)

    for {name, value} <- [
          {@pin, nil},
          {@pin, digest("corrupt")},
          {@secret, "sk_live_invalid"},
          {@secret, "rk_test_other"},
          {"NEW_YOU_PAYSTACK_TEST_ENABLED", "false"},
          {"SSLKEYLOGFILE", Path.join(directory, "unsafe")}
        ] do
      old = System.get_env(name)
      if value, do: System.put_env(name, value), else: System.delete_env(name)
      {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
      if old, do: System.put_env(name, old), else: System.delete_env(name)
    end

    file = Path.join(ledger, "list-payment.json")
    File.chmod!(file, 0o644)
    {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
    File.chmod!(file, 0o600)
    handler = make_ref()
    :ok = :telemetry.attach(handler, [:finch, :request, :start], &__MODULE__.observer/4, self())
    {:error, :unavailable} = PaystackListCompatibility.observe(:payment)
    :ok = :telemetry.detach(handler)
    false = File.exists?(Path.join(ledger, "compatibility_payment"))
    quiet()
  end

  def log(event, %{config: %{owner: pid}}) do
    if String.contains?(inspect(event, limit: :infinity), [
         @key,
         "private-body-canary",
         "refund-test-42",
         "18446744073709551615"
       ]) do
      send(pid, {:read, :leaked})
    end
  end

  def observer(_, _, _, pid), do: send(pid, {:read, :unsafe})

  defp fresh_reservation_check(ledger) do
    {output, 0} =
      System.cmd(
        System.find_executable("elixir"),
        [
          "--erl",
          "+S 2:2",
          "-pa",
          "_build/dev/lib/*/ebin",
          "-e",
          """
          [path] = System.argv()
          binding = %{ledger_directory: path, expires_at: System.system_time(:second)+60}
          {:error,:campaign_budget_unavailable}=NewYou.Commerce.PaystackCampaignTransport.reserve_list(binding,:payment)
          IO.puts("already spent")
          """,
          "--",
          ledger
        ],
        env: [{"HOME", ledger}, {"XDG_CONFIG_HOME", ledger}]
      )

    "already spent" = String.trim(output)
  end

  defp owner_state do
    # Capture row versions only, never payment or participant fields.
    for table <-
          ~w(commerce_verified_payments commerce_payment_consequences commerce_hosted_payment_receipts commerce_paystack_refund_intents commerce_paystack_refund_receipts commerce_reconciliation_observations commerce_reconciliation_windows entitlements_plan_rights) do
      NewYou.Repo.query!("SELECT ctid::text, xmin::text FROM " <> table <> " ORDER BY 1", [],
        log: false
      ).rows
    end
  end

  defp digest(value), do: Base.encode16(:crypto.hash(:sha256, value), case: :lower)

  defp approve(directory, feed, changes \\ %{}) do
    allocation = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    ledger = Path.join(directory, "paystack-ledger-" <> allocation)
    File.mkdir!(ledger)
    File.chmod!(ledger, 0o700)
    expiry = System.system_time(:second) + 300

    Application.put_env(:new_you, :campaign_binding, %{
      ledger_directory: ledger,
      allocation_id: allocation,
      expires_at: expiry
    })

    approval = %{
      "operation" => "WELL-176/" <> Ecto.UUID.generate(),
      "allocation" => allocation,
      "ledger" => ledger,
      "integration" => "voelgoedwinkel_test",
      "grants" => ["transactions:read", "disputes_refunds:read"],
      "account_evidence" => digest("offline account and read grants"),
      "synthetic_dataset" => digest("offline eligible fixtures"),
      "credential" => digest(@key),
      "expires_at" => expiry,
      "request" => "GET https://api.paystack.co" <> Map.fetch!(@paths, feed)
    }

    bytes = Jason.encode!(Map.merge(approval, changes))
    file = Path.join(ledger, "list-#{feed}.json")
    File.write!(file, bytes)
    File.chmod!(file, 0o600)
    System.put_env(@pin, digest(bytes))
    ledger
  end

  defp expect(feed) do
    receive do
      {:read, ^feed} -> :ok
    after
      1500 -> raise "missing List request"
    end
  end

  defp quiet do
    receive do
      {:read, _} -> raise "unexpected List request or disclosure"
      :unexpected_http_request -> raise "unexpected HTTP request"
    after
      100 -> :ok
    end
  end

  def init(owner), do: owner

  def call(conn, owner) do
    feed =
      Enum.find_value(@paths, fn {feed, path} ->
        if conn.request_path <> "?" <> conn.query_string == path, do: feed
      end)

    send(owner, {:read, feed})
    true = feed in [:payment, :refund]
    "GET" = conn.method
    "api.paystack.co" = conn.host

    true =
      Enum.all?(conn.req_headers, fn {name, _} ->
        name in ["authorization", "host", "user-agent", "connection"]
      end)

    ["Bearer " <> @key] = Plug.Conn.get_req_header(conn, "authorization")
    {:ok, "", conn} = Plug.Conn.read_body(conn)

    reply(conn, feed)
  end

  defp page_body(feed, reply) do
    row = %{
      id: 18_446_744_073_709_551_615,
      domain: "test",
      amount: 39900,
      currency: "ZAR",
      reference: String.duplicate("a", 32),
      channel: "card",
      requested_amount: 39900,
      status: "success",
      created_at: "2026-12-03T18:00:33Z"
    }

    rows =
      if feed == :refund do
        for {id, status} <- [{42, "processed"}, {43, "processed"}, {44, "failed"}] do
          %{
            id: id,
            transaction: row.id,
            reference: "refund-test-#{id}",
            domain: "test",
            currency: "ZAR",
            amount: 100,
            status: status,
            createdAt: "2026-12-03T18:15:32Z"
          }
        end
      else
        [row]
      end

    page = if reply == "page", do: 2, else: 1

    Jason.encode!(%{
      status: true,
      data: rows,
      meta: %{total: length(rows), page: page, perPage: 20, pageCount: 1}
    })
  end

  defp reply(conn, feed) do
    reply = System.get_env("WELL292_REPLY")
    body = page_body(feed, reply)

    case reply do
      "lost" ->
        Process.exit(self(), :kill)

      "redirect" ->
        conn
        |> Plug.Conn.put_resp_header("location", "https://api.paystack.co/unapproved")
        |> Plug.Conn.send_resp(302, "")

      "rate" ->
        conn
        |> Plug.Conn.put_resp_header("x-ratelimit-reset", "120")
        |> Plug.Conn.send_resp(429, "")

      "malformed" ->
        Plug.Conn.send_resp(conn, 200, "private-body-canary")

      "ambiguous" ->
        Plug.Conn.send_resp(conn, 200, ~S"""
        {"status":true,"data":[{"id":18446744073709551615,"domain":"test","domain":"live",
          "amount":39900,"currency":"ZAR","reference":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          "channel":"card","requested_amount":39900,"status":"success","created_at":"2026-12-03T18:00:33Z"}],
          "meta":{"total":1,"page":1,"perPage":20,"pageCount":1}}
        """)

      "oversized" ->
        Plug.Conn.send_resp(conn, 200, body <> String.duplicate(" ", 262_144))

      _ ->
        Plug.Conn.send_resp(conn, 200, body)
    end
  end
end
