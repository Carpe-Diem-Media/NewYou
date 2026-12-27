defmodule NewYouWeb.PublicHomeController do
  use NewYouWeb, :controller

  alias NewYou.Content.PublicHomeCopy
  alias NewYou.Identity
  alias NewYouWeb.{DevelopmentEntry, SignInCopy}

  def show(%{request_path: "/" <> locale} = conn, _) do
    case PublicHomeCopy.fetch(locale) do
      {:ok, copy} ->
        status = Identity.public_navigation_status(credentials(conn))
        entry = DevelopmentEntry.enabled?()
        public = status == :public and entry

        conn
        |> assign(:page_title, copy["public.home.hero.title"])
        |> assign(:page_description, copy["public.home.hero.body"])
        |> assign(:page_language, locale)
        |> assign(:public_home, true)
        |> render(:show,
          copy: copy,
          locale: locale,
          status: status,
          register: if(public, do: "/register?locale=" <> locale),
          login: if(public and SignInCopy.available?(), do: "/login?locale=" <> locale),
          legal: entry
        )

      :error ->
        send_resp(conn, 503, "")
    end
  end

  def language(conn, %{"locale" => locale}) when locale in ["en", "af"] do
    credentials = credentials(conn)

    with {:ok, _} <- PublicHomeCopy.fetch(locale),
         {:ok, selected} <- Identity.update_preferred_language(credentials, locale),
         {:ok, %{preferred_language: ^selected}} <- Identity.public_navigation_status(credentials) do
      send_resp(conn, 204, "")
    else
      :error -> send_resp(conn, 422, "")
      _ -> send_resp(conn, 503, "")
    end
  end

  def language(conn, _), do: send_resp(conn, 404, "")

  defp credentials(conn) do
    %{
      session_id: get_session(conn, :identity_session_id),
      token: get_session(conn, :identity_token)
    }
  end
end
