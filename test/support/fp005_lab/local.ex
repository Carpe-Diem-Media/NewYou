defmodule FP005Lab.Local do
  @moduledoc """
  Five loopback-only synthetic consoles for the disposable test operator.
  Roles are fixed by listener. No listener is mounted in the application.
  """
  import Plug.Conn
  alias FP005Lab.{Screens, Workspace}

  def run(ctx) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    servers =
      for role <- [:participant, :editor, :commerce, :reviewer, :publisher] do
        opts = {ctx, role, :crypto.strong_rand_bytes(32)}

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
      [{_, participant}, {_, editor}, {_, commerce}, {_, reviewer}, {_, publisher}] = servers

      if System.get_env("FP005_BROWSER") == "1" do
        {_, 0} =
          System.cmd(
            "node",
            [
              "test/fp005_lab/workspace_browser.cjs",
              participant,
              editor,
              commerce,
              reviewer,
              publisher
            ],
            stderr_to_stdout: true,
            into: IO.stream(:stdio, :line)
          )
      else
        IO.puts(
          "Participant #{participant} · Editor #{editor} · Review #{reviewer} · Publish #{publisher} · Commerce #{commerce} · Disposable fictional data only. Closes in 30 minutes."
        )

        Process.sleep(:timer.minutes(30))
      end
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
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
      )

    origin = "http://127.0.0.1:#{conn.port}"

    cond do
      conn.host != "127.0.0.1" or conn.request_path != "/" ->
        send_resp(conn, 404, "")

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
         {:ok, _} <- unboxed(fn -> Workspace.command(ctx, role, n, params) end) do
      conn |> put_resp_header("location", "/") |> send_resp(303, "")
    else
      {:error, :delivery_unavailable} when role == :commerce ->
        render(conn, ctx, role, key, :settlement_unconfirmed)

      _ ->
        render(conn, ctx, role, key, 409)
    end
  end

  defp render(conn, ctx, role, key, status \\ 200) do
    case unboxed(fn -> Workspace.view(ctx, role) end) do
      {:ok, _} when status == :settlement_unconfirmed ->
        settlement_recovery(conn)

      {:ok, view} ->
        message = if status == 409, do: rejection(view)

        html =
          Screens.render(
            Map.merge(view, %{
              token: "#{view.version}.#{sign(key, view.version)}",
              message: message
            })
          )

        conn |> put_resp_content_type("text/html") |> send_resp(status, html)

      _ ->
        send_resp(conn, 403, "")
    end
  end

  defp rejection(%{role: :commerce}),
    do:
      "Changes weren’t saved. Check the current version. Nie gestoor nie. Gaan die huidige weergawe na."

  defp rejection(%{locale: :af}), do: "Nie gestoor nie. Gaan die huidige weergawe na."
  defp rejection(_), do: "Changes weren’t saved. Check the current version."

  defp settlement_recovery(conn) do
    html = """
    <!doctype html>
    <html lang="en">
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>NewYou | Test lab status</title>
      <main>
        <p role="status">Settlement could not be confirmed.
          <span lang="af">Afhandeling kon nie bevestig word nie.</span>
        </p>
        <a href="/">Check current status <span lang="af">| Gaan die huidige status na</span></a>
      </main>
    </html>
    """

    conn |> put_resp_content_type("text/html") |> send_resp(503, html)
  end

  defp sign(key, v),
    do:
      :crypto.mac(:hmac, :sha256, key, Integer.to_string(v)) |> Base.url_encode64(padding: false)

  defp unboxed(fun), do: Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fun)
end
