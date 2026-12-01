import ExUnit.Assertions

defmodule SentryCaptureProof.Client do
  @behaviour Sentry.HTTPClient

  @impl true
  def post(_url, _headers, envelope) do
    send(SentryCaptureProof, {:envelope, self(), envelope})

    receive do
      :fail_delivery -> {:error, :synthetic_exporter_unavailable}
    after
      5_000 -> raise "capture proof did not release transport"
    end
  end
end

Process.register(self(), SentryCaptureProof)

opt_in_dsn = System.fetch_env!("NEWYOU_SENTRY_DSN")

assert {:ok, _} = Application.ensure_all_started(:crypto)

for {environment, expected_dsn} <- [dev: opt_in_dsn, test: nil, prod: nil] do
  settings = Config.Reader.read!("config/runtime.exs", env: environment)[:sentry]
  dsn = Sentry.Config.validate!(settings)[:dsn]
  assert (dsn && dsn.original_dsn) == expected_dsn
end

System.delete_env("NEWYOU_SENTRY_DSN")
settings = Config.Reader.read!("config/runtime.exs", env: :dev)[:sentry]
assert is_nil(Sentry.Config.validate!(settings)[:dsn])

settings =
  settings
  |> Keyword.put(:dsn, opt_in_dsn)
  |> Keyword.put(:client, SentryCaptureProof.Client)
  |> Keyword.put(:request_retries, [])

Application.put_all_env(sentry: settings)

Application.put_env(:new_you, NewYouWeb.Endpoint,
  render_errors: [formats: [html: NewYouWeb.ErrorHTML], layout: false]
)

assert {:ok, _} = Application.ensure_all_started(:sentry)
assert {:ok, _} = Application.ensure_all_started(:phoenix)
assert {:ok, _} = NewYouWeb.Endpoint.start_link(server: false)

alias NewYouWeb.Endpoint

sensitive = "well-231-sensitive-sentinel"
Sentry.Context.set_extra_context(%{diagnostic: sensitive})
Sentry.Context.set_user_context(%{id: sensitive})
Sentry.Context.set_tags_context(%{synthetic: sensitive})

Sentry.Context.set_request_context(%{
  headers: %{"authorization" => sensitive},
  data: %{field: sensitive}
})

Sentry.Context.add_breadcrumb(%{message: sensitive})

conn =
  :get
  |> Plug.Test.conn("/unknown-sentry-proof?query=" <> sensitive)
  |> Plug.Conn.put_req_header("authorization", sensitive)
  |> Plug.Conn.put_req_header("cookie", "synthetic=" <> sensitive)
  |> Plug.Conn.register_before_send(fn _ -> raise sensitive end)

assert_raise RuntimeError, sensitive, fn -> Endpoint.call(conn, Endpoint.init([])) end

assert_receive {:envelope, transport, envelope}, 5_000

[envelope_header, item_header, payload] = String.split(String.trim_trailing(envelope), "\n")
assert %{"event_id" => event_id} = Jason.decode!(envelope_header)
assert %{"type" => "event"} = Jason.decode!(item_header)
assert %{"event_id" => ^event_id, "exception" => [%{"value" => value}]} = Jason.decode!(payload)
assert value == "Unhandled Phoenix endpoint exception"
refute envelope =~ sensitive

# The request returned its original error before the exporter responded.
ordinary_conn = Plug.Test.conn(:get, "/unknown-sentry-proof")
assert Endpoint.call(ordinary_conn, Endpoint.init([])).status == 404
monitor = Process.monitor(transport)
send(transport, :fail_delivery)
assert_receive {:DOWN, ^monitor, :process, ^transport, :normal}, 5_000
