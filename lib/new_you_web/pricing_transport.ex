defmodule NewYouWeb.PricingTransport do
  @moduledoc false
  alias NewYouWeb.{Endpoint, PricingLive}
  @salt "pricing-live-credentials-v1"

  # Project cookie data before LiveView emits mount and event telemetry.
  defdelegate init(opts), to: Plug.Session.COOKIE

  def get(conn, cookie, opts) do
    {id, session} = Plug.Session.COOKIE.get(conn, cookie, opts)
    {id, project(session)}
  end

  def project(%{"identity_session_id" => id, "identity_token" => token} = session)
      when is_binary(id) and is_binary(token) do
    encrypted = Phoenix.Token.encrypt(Endpoint, @salt, %{session_id: id, token: token})

    Map.put(
      Map.take(session, ["_csrf_token", "identity_locale"]),
      "pricing_credentials",
      encrypted
    )
  end

  def project(session), do: Map.take(session, ["_csrf_token"])

  def credentials(%{"pricing_credentials" => encrypted}) when is_binary(encrypted) do
    case Phoenix.Token.decrypt(Endpoint, @salt, encrypted, max_age: 300) do
      {:ok, credentials} -> credentials
      _ -> nil
    end
  end

  def credentials(_), do: nil

  def call(conn, :index), do: render_view(conn, PricingLive, %{})

  @doc false
  def render_view(conn, view, scope, denied_path \\ "/login/magic") do
    session = project(Plug.Conn.get_session(conn))
    private = %{phoenix_endpoint: Endpoint, plug_session: session, plug_session_fetch: :done}

    safe = %Plug.Conn{
      private: private,
      remote_ip: {0, 0, 0, 0},
      request_path: conn.request_path,
      host: conn.host,
      port: conn.port,
      scheme: conn.scheme,
      params: %{},
      query_params: %{},
      req_cookies: %{}
    }

    case Phoenix.LiveView.Static.render(safe, view, session: scope) do
      {:ok, content, assigns} ->
        conn
        |> Phoenix.Controller.put_view(Phoenix.LiveView.Static)
        |> Phoenix.Controller.render(
          :template,
          Map.merge(assigns, %{content: content, live_module: view})
        )

      {:stop, _} ->
        Phoenix.Controller.redirect(conn, to: denied_path)
    end
  end
end
