defmodule NewYouWeb.AccountWorkspaceController do
  @moduledoc "Read-only account navigation; the destination owns each account action."
  use NewYouWeb, :controller

  alias NewYou.Content.{PrimaryEmailChangeBrowserCopy, SessionManagementCopy}
  alias NewYou.Identity
  alias NewYouWeb.{DevelopmentEntry, SignInCopy}

  def show(conn, %{"locale" => locale}) when locale in ["en", "af"] do
    section = if conn.request_path == "/account/profile", do: :profile, else: :security

    with true <- DevelopmentEntry.enabled?() and SignInCopy.available?(),
         {:ok, profile_label} <- destination(:profile, locale),
         {:ok, security_label} <- destination(:security, locale) do
      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      case Identity.authorize_canonical_session(credentials) do
        {:ok, _} ->
          conn
          |> put_root_layout(false)
          |> render(:show,
            section: section,
            locale: locale,
            label: if(section == :profile, do: profile_label, else: security_label)
          )

        _ ->
          redirect(conn, to: "/login?locale=" <> locale)
      end
    else
      _ -> send_resp(conn, 404, "")
    end
  end

  defp destination(:profile, locale) do
    with {:ok, copy} <- PrimaryEmailChangeBrowserCopy.load(locale),
         do: Map.fetch(copy, "identity.change_email.start.title")
  end

  defp destination(:security, locale) do
    with {:ok, copy} <- SessionManagementCopy.load(locale),
         {:ok, _} <- SessionManagementCopy.load_devices(locale),
         do: Map.fetch(copy, "identity.sessions.page.title")
  end
end
