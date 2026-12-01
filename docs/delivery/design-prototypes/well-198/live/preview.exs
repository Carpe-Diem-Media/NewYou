# Run with Mix --no-start so the prototype does not start NewYou or its data services.
Code.require_file("checkout.ex", __DIR__)

defmodule NewYouCheckoutPreview.Layout do
  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Plug.CSRFProtection.get_csrf_token()} />
        <title>NewYou checkout prototype</title>
        <link rel="stylesheet" href="/preview.css" />
        <script src="/phoenix/phoenix.min.js" defer>
        </script>
        <script src="/live-view/phoenix_live_view.min.js" defer>
        </script>
        <script>
          window.addEventListener("phx:checkout:focus", (event) => {
            requestAnimationFrame(() => document.getElementById(event.detail.id)?.focus());
          });
          document.addEventListener("DOMContentLoaded", () => {
            const token = document.querySelector('meta[name="csrf-token"]').content;
            new LiveView.LiveSocket("/live", Phoenix.Socket, {params: {_csrf_token: token}}).connect();
          });
        </script>
      </head>
      <body>{@inner_content}</body>
    </html>
    """
  end
end

defmodule NewYouCheckoutPreview.Router do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :put_root_layout, html: {NewYouCheckoutPreview.Layout, :root}
  end

  scope "/" do
    pipe_through :browser
    live "/", NewYouWeb.CheckoutDesignPrototype
  end
end

preview_dir = Path.join(System.tmp_dir!(), "newyou-checkout-preview-#{System.pid()}")
File.mkdir_p!(preview_dir)
System.at_exit(fn _ -> File.rm_rf!(preview_dir) end)

Application.put_env(:tailwind, :checkout_preview,
  cd: File.cwd!(),
  args: [
    "--input=#{Path.join(__DIR__, "preview.css")}",
    "--output=#{Path.join(preview_dir, "preview.css")}"
  ],
  env: %{"NODE_PATH" => [Path.expand("deps"), Mix.Project.build_path()]}
)

unless Tailwind.install_and_run(:checkout_preview, []) == 0 do
  raise "Could not build the checkout preview stylesheet"
end

{:ok, _} = Application.ensure_all_started(:phoenix_live_view)
{:ok, _} = Application.ensure_all_started(:bandit)

{:ok, _} =
  Supervisor.start_link([{Phoenix.PubSub, name: NewYouCheckoutPreview.PubSub}],
    strategy: :one_for_one
  )

port = String.to_integer(System.get_env("CHECKOUT_PREVIEW_PORT", "4198"))

Application.put_env(:new_you, NewYouCheckoutPreview.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  pubsub_server: NewYouCheckoutPreview.PubSub,
  url: [host: "localhost", port: port],
  http: [ip: {127, 0, 0, 1}, port: port],
  server: true,
  secret_key_base: Base.encode64(:crypto.strong_rand_bytes(64)),
  live_view: [signing_salt: Base.encode64(:crypto.strong_rand_bytes(16))],
  preview_dir: preview_dir
)

defmodule NewYouCheckoutPreview.Endpoint do
  use Phoenix.Endpoint, otp_app: :new_you

  @session [store: :cookie, key: "_newyou_checkout_preview", signing_salt: "checkout-preview"]
  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session]]

  plug Plug.Static, at: "/", from: Application.compile_env(:new_you, [__MODULE__, :preview_dir])
  plug Plug.Static, at: "/phoenix", from: {:phoenix, "priv/static"}
  plug Plug.Static, at: "/live-view", from: {:phoenix_live_view, "priv/static"}
  plug Plug.Static, at: "/fonts", from: {:new_you, "priv/static/fonts"}
  plug Plug.Session, @session
  plug :ignore_favicon

  defp ignore_favicon(%{request_path: "/favicon.ico"} = conn, _opts),
    do: conn |> Plug.Conn.send_resp(204, "") |> Plug.Conn.halt()

  defp ignore_favicon(conn, _opts), do: conn

  plug NewYouCheckoutPreview.Router
end

{:ok, _} = NewYouCheckoutPreview.Endpoint.start_link()
IO.puts("NewYou checkout prototype at http://localhost:#{port}")
Process.sleep(:infinity)
