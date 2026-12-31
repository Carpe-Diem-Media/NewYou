if Mix.env() == :test do
  defmodule NewYouWeb.StudioTransport do
    @moduledoc false
    alias NewYou.Programmes
    alias NewYouWeb.{Endpoint, PricingTransport, StudioCopy, StudioLive}
    import Plug.Conn

    @intent "studio-private-name-1"
    @display "studio-display-1"

    def call(conn, path) do
      locale = get_session(conn, :identity_locale)
      session = PricingTransport.project(get_session(conn))
      notice = if conn.method == "POST", do: rename(conn.body_params, session, locale)

      conn
      |> assign(:page_language, locale)
      |> PricingTransport.render_view(
        StudioLive,
        %{"studio_path" => path, "notice" => notice},
        return_path(locale)
      )
    end

    def return_path(locale) when locale in ["en", "af"], do: "/login?locale=" <> locale
    def return_path(_), do: "/dev/operations"

    # Keep private text out of LiveView event parameters and socket telemetry.
    defp rename(
           %{"_csrf_token" => _, "request" => token, "working_name" => name} = params,
           session,
           locale
         )
         when map_size(params) == 3 and is_binary(token) do
      with {:ok, _} <- StudioCopy.fetch(locale),
           %{session_id: login} = credentials <- PricingTransport.credentials(session),
           {:ok, {^login, ^locale, id, request}} <-
             Phoenix.Token.decrypt(Endpoint, @intent, token, max_age: 300) do
        case Programmes.rename(credentials, id, %{working_name: name}, request) do
          # The receipt binds the original bytes. Ash trims only the stored name.
          {:ok, %{working_name: stored}} ->
            if stored == String.trim(name), do: :changed, else: :failed

          _ ->
            :failed
        end
      else
        _ -> :failed
      end
    end

    defp rename(_, _, _), do: :failed

    def request(%{session_id: login}, locale, id),
      do: Phoenix.Token.encrypt(Endpoint, @intent, {login, locale, id, Ecto.UUID.generate()})

    def seal(rows), do: Phoenix.Token.encrypt(Endpoint, @display, rows)

    def display(token) do
      case Phoenix.Token.decrypt(Endpoint, @display, token, max_age: 300) do
        {:ok, rows} -> rows
        _ -> []
      end
    end
  end
end
