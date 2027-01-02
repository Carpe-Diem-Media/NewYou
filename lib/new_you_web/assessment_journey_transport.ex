if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentJourneyTransport do
    @moduledoc false

    alias NewYou.Temperament
    alias NewYouWeb.{AssessmentJourneyLive, Endpoint, PricingTransport}
    @seal "assessment-journey-screen-v1"
    @choice "assessment-journey-choice-v1"
    @anchor "assessment-journey-owner-attempt-v1"
    @identity "assessment-journey-socket-identity-v1"
    @final "assessment-journey-final-intent-v1"

    def call(conn, {:external, locale, view}), do: call_scope(conn, locale, view, :external)
    def call(conn, {locale, view}), do: call_scope(conn, locale, view, :neutral)

    defp call_scope(conn, locale, view, scope) do
      projected = PricingTransport.project(Plug.Conn.get_session(conn))

      conn
      |> Plug.Conn.assign(:page_language, locale)
      |> PricingTransport.render_view(AssessmentJourneyLive, %{
        "assessment_locale" => locale,
        "assessment_view" => view,
        "assessment_anchor" => anchor(projected, locale, view, scope),
        "assessment_owner_scope" => Atom.to_string(scope)
      })
    end

    defp anchor(projected, locale, "assessment", scope) do
      with %{session_id: login} = credentials <- PricingTransport.credentials(projected),
           {:ok, %{id: id}} <- projection(credentials, locale, :screen, scope) do
        # The LiveView session envelope is signed, not private. Encrypt the
        # exact mount selection before it crosses that envelope.
        Phoenix.Token.encrypt(Endpoint, salt(@anchor, scope), {login, locale, id})
      else
        _ -> nil
      end
    end

    defp anchor(_, _, _, _), do: nil

    @doc "Only existing owner state can select a mounted assessment or accepted pending."
    def projection(credentials, locale, view, scope \\ :neutral)

    def projection(credentials, locale, view, :external),
      do: Temperament.external_participant_assessment(credentials, locale, view)

    def projection(credentials, locale, view, :neutral) do
      case Temperament.participant_assessment(credentials, locale, view) do
        {:ok, %{state: :unavailable}} ->
          Temperament.participant_pending(credentials, locale, view)

        {:ok, _} = projection ->
          projection

        _ ->
          Temperament.participant_pending(credentials, locale, view)
      end
    end

    def projection(_, _, _, _), do: {:error, :unavailable}

    @doc "Seal a deliberate final confirmation for this exact login, attempt and saved revision."
    def final_intent(
          %{session_id: login},
          %{state: :review, locale: locale, id: id, revision: revision, binding: binding},
          operation,
          scope \\ :neutral
        ) do
      Phoenix.Token.encrypt(
        Endpoint,
        salt(@final, scope),
        {login, locale, id, revision, binding, operation}
      )
    end

    def read_final_intent(credentials, locale, token, scope \\ :neutral)

    def read_final_intent(%{session_id: login}, locale, token, scope)
        when scope in [:neutral, :external] and is_binary(token) and byte_size(token) <= 4096 do
      case Phoenix.Token.decrypt(Endpoint, salt(@final, scope), token, max_age: 600) do
        {:ok, {^login, ^locale, id, revision, binding, operation}} ->
          {:ok, id,
           %{locale: locale, revision: revision, binding: binding, operation_id: operation}}

        _ ->
          :error
      end
    end

    def read_final_intent(_, _, _, _), do: :error

    def attempt(credentials, locale, sealed, scope \\ :neutral)

    def attempt(%{session_id: login}, locale, sealed, scope)
        when scope in [:neutral, :external] and is_binary(sealed) and byte_size(sealed) <= 4096 do
      case Phoenix.Token.decrypt(Endpoint, salt(@anchor, scope), sealed, max_age: 3600) do
        {:ok, {^login, ^locale, id}} -> {:ok, id}
        _ -> :error
      end
    end

    def attempt(_, _, _, _), do: :error

    # This discriminator only filters a tab's own display hint after a hard
    # reload. It cannot identify an attempt or be used by any owner operation.
    def notice_context(%{session_id: login}, locale, scope \\ :neutral) do
      :hmac
      |> :crypto.mac(
        :sha256,
        Endpoint.config(:secret_key_base),
        salt("assessment-notice-page-v1:", scope) <> login <> ":" <> locale
      )
      |> Base.url_encode64(padding: false)
    end

    def notice_scope(%{session_id: login} = credentials, locale, sealed, scope \\ :neutral) do
      case attempt(credentials, locale, sealed, scope) do
        {:ok, id} ->
          :hmac
          |> :crypto.mac(
            :sha256,
            Endpoint.config(:secret_key_base),
            salt("assessment-notice-v2:", scope) <> login <> ":" <> locale <> ":" <> id
          )
          |> Base.url_encode64(padding: false)

        :error ->
          nil
      end
    end

    def seal_identity(credentials, scope \\ :neutral)

    def seal_identity(credentials, scope) when is_map(credentials),
      do: Phoenix.Token.encrypt(Endpoint, salt(@identity, scope), credentials)

    def seal_identity(_, _), do: nil

    def identity(secret, scope \\ :neutral)

    def identity(secret, scope) when scope in [:neutral, :external] and is_binary(secret) do
      case Phoenix.Token.decrypt(Endpoint, salt(@identity, scope), secret, max_age: 1800) do
        {:ok, credentials} -> credentials
        _ -> nil
      end
    end

    def identity(_, _), do: nil

    def screen(value, scope \\ :neutral),
      do: Phoenix.Token.encrypt(Endpoint, salt(@seal, scope), value)

    def read_screen(value, scope \\ :neutral)

    def read_screen(value, scope) when scope in [:neutral, :external] and is_binary(value) do
      case Phoenix.Token.decrypt(Endpoint, salt(@seal, scope), value, max_age: 3600) do
        {:ok, decoded} -> decoded
        _ -> nil
      end
    end

    def read_screen(_, _), do: nil

    def choice(binding, option, scope \\ :neutral),
      do: Phoenix.Token.encrypt(Endpoint, salt(@choice, scope), {binding, option})

    def read_choice(binding, token, scope \\ :neutral)

    def read_choice(binding, token, scope)
        when scope in [:neutral, :external] and is_binary(token) and byte_size(token) <= 1024 do
      case Phoenix.Token.decrypt(Endpoint, salt(@choice, scope), token, max_age: 3600) do
        {:ok, {^binding, option}} -> {:ok, option}
        _ -> :error
      end
    end

    def read_choice(_, _, _), do: :error

    defp salt(value, :neutral), do: value
    defp salt(value, :external), do: value <> "-external-v1"
  end
end
