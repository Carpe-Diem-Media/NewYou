defmodule NewYouWeb.AccountWorkspaceController do
  @moduledoc "Read-only account navigation; the destination owns each account action."
  use NewYouWeb, :controller

  alias NewYou.Identity
  alias NewYouWeb.AccountWorkspaceNavigation

  def show(conn, %{"locale" => locale}) when locale in ["en", "af"] do
    section = if conn.request_path == "/account/profile", do: :profile, else: :security

    if navigation = AccountWorkspaceNavigation.for_locale(locale) do
      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      case Identity.authorize_canonical_session(credentials) do
        {:ok, _} ->
          conn
          |> put_root_layout(false)
          |> render(:show, section: section, locale: locale, navigation: navigation)

        _ ->
          redirect(conn, to: "/login?locale=" <> locale)
      end
    else
      send_resp(conn, 404, "")
    end
  end
end
