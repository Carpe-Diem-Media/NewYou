defmodule FP005Lab.Local do
  @moduledoc """
  Seven loopback-only synthetic consoles for the disposable test operator.
  Roles are fixed by listener. No listener is mounted in the application.
  """
  import Plug.Conn
  alias FP005Lab.{FoodConsole, Screens, Workspace}

  def run(ctx) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    if System.get_env("FP005_CASE") == "browser_pair" do
      other = FP005Lab.Demo.second_purchase()

      with_servers(ctx, fn first ->
        with_servers(other, fn second -> present([first, second]) end)
      end)
    else
      with_servers(ctx, fn urls -> present([urls]) end)
    end
  end

  defp present(groups) do
    if System.get_env("FP005_BROWSER") == "1" do
      {_, 0} =
        System.cmd("node", ["test/fp005_lab/workspace_browser.cjs" | List.flatten(groups)],
          stderr_to_stdout: true,
          into: IO.stream(:stdio, :line)
        )
    else
      for {[participant, editor, commerce, reviewer, publisher, safety, nutrition], number} <-
            Enum.with_index(groups, 1) do
        IO.puts(
          "Purchase #{number} · Participant #{participant} · Editor #{editor} · Review #{reviewer} · Publish #{publisher} · Commerce #{commerce} · Safety #{safety} · Nutrition #{nutrition} · Disposable TEST only. Use fictional participants. Closes in 30 minutes."
        )
      end

      Process.sleep(:timer.minutes(30))
    end
  end

  defp with_servers(ctx, fun) do
    servers =
      for role <- [:participant, :editor, :commerce, :reviewer, :publisher, :safety, :nutrition] do
        opts = {if(role == :nutrition, do: nil, else: ctx), role, :crypto.strong_rand_bytes(32)}

        {:ok, pid} =
          Bandit.start_link(
            plug: {__MODULE__, opts},
            ip: {127, 0, 0, 1},
            port: 0,
            startup_log: false
          )

        {:ok, {_, port}} = ThousandIsland.listener_info(pid)
        {pid, "http://127.0.0.1:#{port}"}
      end

    try do
      fun.(Enum.map(servers, &elem(&1, 1)))
    after
      for {pid, _} <- servers, do: Supervisor.stop(pid)
    end
  end

  def init(options), do: options

  def call(conn, {ctx, role, key}) do
    conn =
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "same-origin")
      |> put_resp_header(
        "content-security-policy",
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
      )

    origin = "http://127.0.0.1:#{conn.port}"

    cond do
      conn.host != "127.0.0.1" or conn.request_path != "/" ->
        send_resp(conn, 404, "")

      role == :nutrition and byte_size(conn.query_string) > 1024 ->
        send_resp(conn, 414, "")

      conn.method == "GET" ->
        render(conn, ctx, role, key)

      conn.method == "POST" and get_req_header(conn, "origin") == [origin] ->
        command(conn, ctx, role, key)

      true ->
        send_resp(conn, 403, "")
    end
  end

  defp command(conn, ctx, role, key) do
    with {:ok, body, conn} <- read_body(conn, length: 4096),
         %{"token" => token} = params <- URI.decode_query(body),
         [version, mac] <- String.split(token, ".", parts: 2),
         {n, ""} <- Integer.parse(version),
         true <- Plug.Crypto.secure_compare(mac, sign(key, n)),
         {:ok, _} <- unboxed(fn -> dispatch(ctx, role, n, params) end) do
      location = if role == :nutrition, do: "/?" <> conn.query_string, else: "/"
      conn |> put_resp_header("location", location) |> send_resp(303, "")
    else
      {:error, :stale} ->
        render(conn, ctx, role, key, 409)

      {:error, :correction_required} ->
        render(conn, ctx, role, key, :correction_required)

      {:error, reason} when reason in [:unavailable, :write_failed] ->
        render(conn, ctx, role, key, 503)

      {:error, _} ->
        render(conn, ctx, role, key, 422)

      _ ->
        send_resp(conn, 403, "")
    end
  end

  defp dispatch(nil, :nutrition, revision, params), do: FoodConsole.command(revision, params)
  defp dispatch(ctx, role, n, params), do: Workspace.command(ctx, role, n, params)

  defp render(conn, ctx, role, key, status \\ 200)

  defp render(conn, nil, :nutrition, key, status) do
    token = fn revision -> "#{revision}.#{sign(key, revision)}" end

    case unboxed(fn -> FoodConsole.view(conn.query_string, token) end) do
      {:ok, view} ->
        html = Screens.render(Map.put(view, :message, message(status, view)))
        conn |> put_resp_content_type("text/html") |> send_resp(status, html)

      {:error, :invalid} ->
        send_resp(conn, 400, "Invalid food search")

      _ ->
        send_resp(conn, 503, "Food catalogue unavailable")
    end
  end

  defp render(conn, ctx, role, key, status) do
    case unboxed(fn -> Workspace.view(ctx, role) end) do
      {:ok, view} ->
        html =
          Screens.render(
            Map.merge(view, %{
              token: "#{view.version}.#{sign(key, view.version)}",
              message: message(status, view)
            })
          )

        conn
        |> put_resp_content_type("text/html")
        |> send_resp(if(status == :correction_required, do: 422, else: status), html)

      _ ->
        send_resp(conn, 403, "")
    end
  end

  defp message(409, view) do
    if view.locale == :af,
      do: "Nie gestoor nie. Gaan die huidige weergawe na.",
      else: "Changes weren’t saved. Check the current version."
  end

  defp message(:correction_required, view) do
    if view.locale == :af,
      do: "Korrigeer die waarneming voor die volgende beoordeling.",
      else: "Correct the observation before reassessment."
  end

  defp message(422, view) do
    if view.locale == :af,
      do: "Die keuse is ongeldig of word nie toegelaat nie.",
      else: "This choice is not allowed or invalid. Check your selection."
  end

  defp message(503, view) do
    if view.locale == :af,
      do: "Tydelik onbeskikbaar. Gaan die huidige status na voor jy weer probeer.",
      else: "Temporarily unavailable. Check the current status before retrying."
  end

  defp message(_status, _view), do: nil

  defp sign(key, v),
    do:
      :crypto.mac(:hmac, :sha256, key, Integer.to_string(v)) |> Base.url_encode64(padding: false)

  defp unboxed(fun), do: Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fun)
end
