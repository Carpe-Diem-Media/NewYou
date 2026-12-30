defmodule NewYouWeb.PasswordSessionController do
  use NewYouWeb, :controller

  alias NewYou.Identity
  alias NewYou.Content.LoginVerificationPendingCopy
  alias NewYouWeb.{DevelopmentEntry, RecoveryController, RegistrationController, SignInCopy}
  @development_environment Mix.env() in [:dev, :test]
  plug :require_proof_environment

  defp require_proof_environment(conn, _) do
    if :erlang.andalso(
         @development_environment,
         SignInCopy.available?() and
           (DevelopmentEntry.enabled?() or
              Application.get_env(:new_you, :p8_08_browser_development_fixtures) == true or
              conn.private[:p8_08_browser_development_fixtures] == true)
       ) do
      conn
    else
      conn |> send_resp(404, "") |> halt()
    end
  end

  def new(conn, %{"locale" => locale}) when locale in ["en", "af"] do
    page(conn, locale, nil)
  end

  def new(conn, _), do: send_resp(conn, 404, "")

  def create(conn, %{"locale" => locale, "email" => email, "password" => password})
      when locale in ["en", "af"] do
    case Identity.sign_in_with_password(email, password) do
      {:ok, %{session_id: id, token: token}} ->
        conn
        |> NewYouWeb.RestrictedAccount.renew()
        |> put_session(:identity_session_id, id)
        |> put_session(:identity_token, token)
        |> put_session(:identity_locale, locale)
        |> put_resp_header("cache-control", "no-store")
        |> NewYouWeb.RestrictedAccount.signed_in()

      {:error, :verification_pending} ->
        verification_pending(conn, locale, email)

      _ ->
        page(conn, locale, "identity.login.credential_failure")
    end
  end

  def create(conn, _), do: send_resp(conn, 404, "")

  @doc "Starts an admitted account journey without issuing a Session."
  @spec start(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def start(conn, %{"locale" => locale}) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_session(:restricted_entry, conn.assigns.restricted_entry.key)
    |> redirect(to: "/login?locale=#{locale}")
  end

  @doc "Checks current Session authority for the selected entry on every request."
  @spec entry(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def entry(conn, %{"locale" => requested_locale}) do
    locale = get_session(conn, :restricted_locale)

    with ^locale <- requested_locale,
         ^locale <- get_session(conn, :identity_locale),
         {:ok, _} <- Identity.authorize_session(credentials(conn)) do
      render_page(conn, :entry, locale, %{})
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> page(locale, "identity.session.reauthentication_required")
    end
  end

  def protected(conn, params) do
    case locale(conn, params) do
      locale when locale in ["en", "af"] ->
        case Identity.self_member_reference(credentials(conn)) do
          {:ok, pmr} ->
            {conn, handoff} = take_language_handoff(conn, locale)

            render_page(conn, :protected, locale, %{
              language_handoff: handoff,
              pmr: pmr,
              account_navigation: NewYouWeb.AccountWorkspaceNavigation.for_locale(locale),
              email_change_copy: email_change_copy(locale),
              session_management_title: session_management_title(locale)
            })

          _ ->
            conn
            |> clear_session()
            |> configure_session(drop: true)
            |> put_status(:unauthorized)
            |> page(locale, "identity.session.reauthentication_required")
        end

      _ ->
        send_resp(conn, 404, "")
    end
  end

  def logout(conn, params) do
    locale = locale(conn, params)

    cond do
      locale not in ["en", "af"] ->
        send_resp(conn, 404, "")

      is_nil(get_session(conn, :identity_session_id)) ->
        conn
        |> clear_session()
        |> configure_session(drop: true)
        |> put_status(:unauthorized)
        |> page(locale, "identity.session.reauthentication_required")

      true ->
        case Identity.logout(credentials(conn)) do
          :ok ->
            conn
            |> end_session()
            |> render_page(:logout, locale, %{confirmed?: true})

          _ ->
            conn
            |> put_status(:service_unavailable)
            |> render_page(:logout, locale, %{confirmed?: false})
        end
    end
  end

  defp end_session(%{assigns: %{restricted_entry: _}} = conn),
    do: NewYouWeb.RestrictedAccount.renew(conn)

  defp end_session(conn), do: conn |> clear_session() |> configure_session(drop: true)

  defp take_language_handoff(conn, locale) do
    if get_session(conn, :language_handoff) do
      {delete_session(conn, :language_handoff), language_messages(locale)}
    else
      {conn, nil}
    end
  end

  defp language_messages(locale) do
    case NewYou.Content.PublicHomeCopy.fetch(locale) do
      {:ok, copy} ->
        %{
          retry: copy["shared.language.change"],
          failed: copy["public.shell.header.language.failed"],
          uncertain: copy["public.shell.header.language.uncertain"]
        }

      :error ->
        nil
    end
  end

  defp email_change_copy(locale) do
    with true <- DevelopmentEntry.enabled?(),
         {:ok, copy} <- NewYou.Content.PrimaryEmailChangeBrowserCopy.load(locale) do
      Map.fetch!(copy, "identity.change_email.start.title")
    else
      _ -> nil
    end
  end

  defp session_management_title(locale) do
    with true <- DevelopmentEntry.enabled?(),
         {:ok, copy} <- NewYou.Content.SessionManagementCopy.load(locale) do
      Map.fetch!(copy, "identity.sessions.page.title")
    else
      _ -> nil
    end
  end

  defp locale(conn, params),
    do: Map.get(params, "locale", get_session(conn, :identity_locale) || "en")

  defp credentials(conn),
    do: %{
      session_id: get_session(conn, :identity_session_id),
      token: get_session(conn, :identity_token)
    }

  # WELL-329: reached only from Identity's locked, credential-proven outcome.
  # No Session is written; existing session state is left untouched. Without the
  # pinned copy the response stays the generic non-enumerating failure.
  defp verification_pending(conn, locale, email) do
    if LoginVerificationPendingCopy.available?() do
      render_page(conn, :verification_pending, locale, %{
        email: email,
        resend_available?: RegistrationController.resend_available?(),
        resend_operation_id: Ecto.UUID.generate()
      })
    else
      page(conn, locale, "identity.login.credential_failure")
    end
  end

  defp page(conn, locale, error_key) do
    render_page(conn, :login, locale, %{
      error_key: error_key,
      recovery_title: RecoveryController.discovery_title(locale)
    })
  end

  defp render_page(conn, template, locale, assigns) do
    script_policy = if template == :protected, do: " script-src 'self';", else: ""

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header(
      "content-security-policy",
      "default-src 'none';#{script_policy} style-src 'self'; font-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
    )
    |> put_root_layout(false)
    |> put_view(html: NewYouWeb.PasswordSessionHTML)
    |> redact_reference_before_send(template)
    |> render(template, Map.put(assigns, :locale, locale))
  end

  defp redact_reference_before_send(conn, :protected) do
    # The template has rendered by this point. Bandit emits the returned
    # connection in request telemetry, so remove the private render assign.
    register_before_send(conn, fn response ->
      %{response | assigns: Map.delete(response.assigns, :pmr)}
    end)
  end

  defp redact_reference_before_send(conn, _template), do: conn
end
