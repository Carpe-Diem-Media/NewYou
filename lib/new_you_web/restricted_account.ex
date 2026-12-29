defmodule NewYouWeb.RestrictedAccount do
  @moduledoc """
  DEV/TEST navigation only. An absent profile leaves ordinary consumers alone.
  An empty list withdraws every entry while keeping the profile restricted.
  """
  import Plug.Conn
  alias NewYouWeb.{DevelopmentEntry, SignInCopy}

  @labels %{"nuwe-jy" => "Nuwe Jy", "demo-b" => "Demo B"}
  @starts Enum.map(Map.keys(@labels), &("/start/" <> &1))
  @destinations @starts ++ Enum.map(Map.keys(@labels), &("/entry/" <> &1))
  @pages ~w(/login /login/magic /register /recovery)
  @confirmations ~w(/verification/confirm /login/magic/confirm /recovery/confirm)
  @fields ~w(_csrf_token email password locale operation_id proof registration resend)
  @actions @pages ++
             @confirmations ++
             ~w(/verification/resend /session/logout /recovery/complete /recovery/cancel)

  @doc "Filters the original request before socket, webhook or browser dispatch."
  @spec admit(Plug.Conn.t()) :: Plug.Conn.t()
  def admit(conn) do
    case Application.get_env(:new_you, :restricted_account_entries) do
      nil ->
        conn

      entries when is_list(entries) ->
        if allowed?(conn) do
          put_private(conn, :restricted_account, true)
        else
          deny(conn)
        end

      _ ->
        deny(conn)
    end
  end

  defp allowed?(%{method: "GET", request_path: path, query_string: query} = conn) do
    cond do
      path in ["/assets/css/app.css", "/assets/js/app.js", "/fonts/inter/InterVariable.woff2"] ->
        true

      path in ["/legal/terms", "/legal/privacy"] ->
        query == ""

      path in @confirmations ->
        true

      path in @pages ->
        query in ["locale=en", "locale=af"]

      path in @destinations ->
        query in ["locale=en", "locale=af"] and
          Enum.all?(~w(purpose sec-purpose x-moz), &(get_req_header(conn, &1) == []))

      true ->
        false
    end
  end

  defp allowed?(%{method: "POST", request_path: path, query_string: ""}), do: path in @actions
  defp allowed?(_), do: false

  @doc "Resolves presentation before any controller can read or change Identity."
  @spec resolve(Plug.Conn.t()) :: Plug.Conn.t()
  def resolve(%{private: %{restricted_account: true}} = conn) do
    conn = conn |> fetch_query_params() |> fetch_session()
    selected = get_session(conn, :restricted_entry)

    cond do
      Map.keys(conn.params) -- @fields != [] ->
        deny(conn)

      conn.method == "GET" and conn.request_path in @confirmations and
          Map.keys(conn.params) -- ["locale", "proof"] != [] ->
        deny(conn)

      true ->
        resolve_path(conn, conn.request_path, selected)
    end
  end

  def resolve(conn), do: conn

  defp resolve_path(conn, "/start/" <> key, _), do: select(conn, key)
  defp resolve_path(conn, "/entry/" <> key, selected) when key != selected, do: deny(conn)
  defp resolve_path(conn, _, selected), do: select(conn, selected)

  defp select(conn, key) do
    with {:ok, label} <- Map.fetch(@labels, key),
         entries when is_list(entries) <-
           Application.get_env(:new_you, :restricted_account_entries),
         true <- key in entries,
         true <- DevelopmentEntry.enabled?() and SignInCopy.available?() do
      conn = assign(conn, :restricted_entry, %{key: key, label: label})
      language(conn, conn.request_path, conn.params)
    else
      _ -> deny(conn)
    end
  end

  # Identity binds these operations to the original Recovery case locale.
  # A later navigation choice applies only when leaving the case.
  defp language(conn, path, _params)
       when path in ~w(/recovery/confirm /recovery/complete /recovery/cancel),
       do: conn

  defp language(%{method: "GET"} = conn, path, %{"locale" => locale})
       when path in @pages or path in @starts do
    put_session(conn, :restricted_locale, locale)
  end

  defp language(%{method: "GET"} = conn, path, %{"locale" => locale})
       when path in @confirmations and locale in ["en", "af"] do
    %{conn | params: Map.put(conn.params, "locale", get_session(conn, :restricted_locale))}
  end

  defp language(%{method: "POST"} = conn, path, params) do
    locale =
      case path do
        "/register" -> preferred_language(params["registration"])
        "/verification/resend" -> preferred_language(params["resend"])
        _ -> params["locale"]
      end

    if locale in ["en", "af"] and locale == get_session(conn, :restricted_locale),
      do: conn,
      else: deny(conn)
  end

  defp language(conn, _path, _params), do: conn

  defp preferred_language(%{"preferred_language" => locale}), do: locale
  defp preferred_language(_), do: nil

  defp deny(conn),
    do: conn |> put_resp_header("cache-control", "no-store") |> send_resp(404, "") |> halt()

  @doc "Renews the cookie, carrying only the validated navigation selection."
  @spec renew(Plug.Conn.t()) :: Plug.Conn.t()
  def renew(conn) do
    locale = get_session(conn, :restricted_locale)
    conn = conn |> configure_session(renew: true) |> clear_session()

    case conn.assigns[:restricted_entry] do
      nil ->
        conn

      entry ->
        conn
        |> put_session(:restricted_entry, entry.key)
        |> put_session(:restricted_locale, locale)
    end
  end

  @doc "Uses the ordinary language handoff only on the original protected page."
  @spec signed_in(Plug.Conn.t()) :: Plug.Conn.t()
  def signed_in(conn) do
    case conn.assigns[:restricted_entry] do
      nil ->
        conn
        |> put_session(:language_handoff, true)
        |> Phoenix.Controller.redirect(to: "/session/protected")

      entry ->
        Phoenix.Controller.redirect(conn,
          to: "/entry/#{entry.key}?locale=#{get_session(conn, :identity_locale)}"
        )
    end
  end
end
