defmodule NewYou.Commerce.HostedCheckoutReceiver do
  @moduledoc false

  import Plug.Conn

  # Simulate an already spent Initialize slot without enabling campaign transport.
  def with_release_slot(source, run) do
    root = Path.join(System.tmp_dir!(), "checkout-release-#{Ash.UUID.generate()}")
    ledger = Path.join(root, "ledger")
    slot = Path.join(ledger, "#{source}_initialize")
    previous = Application.fetch_env(:new_you, :campaign_binding)

    try do
      File.mkdir_p!(ledger)
      File.chmod!(root, 0o700)
      File.chmod!(ledger, 0o700)
      File.write!(slot, "fixture")
      File.chmod!(slot, 0o600)

      Application.put_env(:new_you, :campaign_binding, %{
        expires_at: System.system_time(:second) + 90,
        ledger_directory: ledger
      })

      run.(Path.join(ledger, "hosted_#{source}"))
    after
      case previous do
        :error -> Application.delete_env(:new_you, :campaign_binding)
        {:ok, value} -> Application.put_env(:new_you, :campaign_binding, value)
      end

      File.rm_rf!(root)
    end
  end

  def with_bound_receiver(reply, fun, options \\ []) do
    san = {:Extension, {2, 5, 29, 17}, false, [{:iPAddress, [127, 0, 0, 1]}]}

    %{cert: certificate, key: key} =
      :public_key.pkix_test_root_cert(~c"NewYou local fixture",
        key: {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}},
        digest: :sha256,
        extensions: [san]
      )

    der_key = {elem(key, 0), :public_key.der_encode(elem(key, 0), key)}

    options =
      Keyword.merge(options,
        scheme: :https,
        thousand_island_options: [transport_options: [cert: certificate, key: der_key]]
      )

    with_receiver(
      reply,
      fn port, tag -> fun.(%{port: port, certificate: certificate}, tag) end,
      options
    )
  end

  def with_receiver(reply, fun, options \\ []) do
    tag = make_ref()

    {:ok, server} =
      Bandit.start_link(
        Keyword.merge(
          [
            plug: {__MODULE__, {self(), tag, reply}},
            ip: {127, 0, 0, 1},
            port: 0,
            startup_log: false
          ],
          options
        )
      )

    try do
      {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)
      fun.(port, tag)
    after
      Supervisor.stop(server)
    end
  end

  def init(options), do: options

  def call(conn, {observer, tag, reply}) do
    {:ok, body, conn} = read_body(conn)
    payload = if body == "", do: %{}, else: Jason.decode!(body)

    send(
      observer,
      {tag, conn.method, conn.request_path, get_req_header(conn, "authorization"), payload}
    )

    reply.(conn, payload)
  end

  def json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end

  def success(conn, payload, code \\ "fixture-checkout-canary") do
    json(conn, 200, %{
      status: true,
      data: %{
        reference: payload["reference"],
        access_code: code,
        authorization_url: "https://checkout.paystack.invalid/" <> code
      }
    })
  end
end
