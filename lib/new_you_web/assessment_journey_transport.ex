if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentJourneyTransport do
    @moduledoc false

    alias NewYouWeb.{AssessmentJourneyLive, Endpoint, PricingTransport}
    @seal "assessment-journey-screen-v1"
    @choice "assessment-journey-choice-v1"
    @identity "assessment-journey-socket-identity-v1"

    def call(conn, {locale, view}) do
      projected = PricingTransport.project(Plug.Conn.get_session(conn))

      response =
        conn
        |> Plug.Conn.assign(:page_language, locale)
        |> PricingTransport.render_view(AssessmentJourneyLive, %{
          "assessment_locale" => locale,
          "assessment_view" => view
        })

      # Preserve only the projected transport required by LiveView's runtime
      # and diagnostics; never return original cookies, credentials or assigns.
      %{
        response
        | assigns: %{live_module: AssessmentJourneyLive},
          private: %{
            phoenix_endpoint: Endpoint,
            plug_session: projected,
            plug_session_fetch: :done
          },
          params: %{},
          body_params: %{},
          query_params: %{},
          query_string: "",
          cookies: %{},
          req_cookies: %{},
          req_headers: [],
          resp_cookies: %{},
          resp_headers:
            Enum.reject(response.resp_headers, fn {name, _} -> name == "set-cookie" end),
          secret_key_base: nil
      }
    end

    def notice_scope(%{session_id: id}) do
      :hmac
      |> :crypto.mac(:sha256, Endpoint.config(:secret_key_base), "assessment-notice:" <> id)
      |> Base.url_encode64(padding: false)
    end

    def seal_identity(credentials) when is_map(credentials),
      do: Phoenix.Token.encrypt(Endpoint, @identity, credentials)

    def seal_identity(_), do: nil

    def identity(secret) when is_binary(secret) do
      case Phoenix.Token.decrypt(Endpoint, @identity, secret, max_age: 1800) do
        {:ok, credentials} -> credentials
        _ -> nil
      end
    end

    def identity(_), do: nil

    def screen(value), do: Phoenix.Token.encrypt(Endpoint, @seal, value)

    def read_screen(value) when is_binary(value) do
      case Phoenix.Token.decrypt(Endpoint, @seal, value, max_age: 3600) do
        {:ok, decoded} -> decoded
        _ -> nil
      end
    end

    def read_screen(_), do: nil

    def choice(binding, option), do: Phoenix.Token.encrypt(Endpoint, @choice, {binding, option})

    def read_choice(binding, token) when is_binary(token) and byte_size(token) <= 1024 do
      case Phoenix.Token.decrypt(Endpoint, @choice, token, max_age: 3600) do
        {:ok, {^binding, option}} -> {:ok, option}
        _ -> :error
      end
    end

    def read_choice(_, _), do: :error
  end
end
