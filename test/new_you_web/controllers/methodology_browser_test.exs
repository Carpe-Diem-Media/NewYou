if System.get_env("WELL333_BROWSER_PROOF") == "1" do
  defmodule NewYouWeb.MethodologyBrowserTest do
    use ExUnit.Case, async: false
    import Plug.Conn
    import NewYou.CandidateFixtures
    alias NewYou.Proof.{P805, P805Browser}

    @tag timeout: 120_000
    test "AC051/081 keyboard, reflow, theme, pending, exact language switch and stale preview" do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        f = with_publisher(parties())
        c = approved(f, package())

        {:ok, server} =
          Bandit.start_link(
            plug: {P805Browser.Endpoint, {self(), make_ref()}},
            ip: {127, 0, 0, 1},
            port: 0
          )

        try do
          {:ok, {_, port}} = ThousandIsland.listener_info(server)

          payload =
            Jason.encode!(%{
              origin: "http://127.0.0.1:#{port}",
              cookie: cookie(f.publisher.credentials)
            })

          result =
            P805Browser.run_port(
              System.find_executable("node"),
              Path.expand("../../proof/well333_methodology_browser.mjs", __DIR__),
              payload
            )

          assert result == %{"stage" => "passed"}
          assert {:error, :unavailable} = NewYou.Temperament.eligible_version(f.author.id, "af")
          assert {:ok, :withdrawn} = NewYou.Temperament.withdraw_candidate(f.publisher, c)
        after
          Supervisor.stop(server)
        end
      end)
    end

    defp cookie(credentials) do
      options =
        Plug.Session.init(
          store: :cookie,
          key: "_new_you_key",
          signing_salt: "4mVDyeX6",
          encryption_salt: "identity-session-v1",
          same_site: "Lax",
          http_only: true,
          secure: true
        )

      conn = %{
        Plug.Test.conn(:get, "/")
        | secret_key_base: NewYouWeb.Endpoint.config(:secret_key_base)
      }

      conn =
        conn
        |> Plug.Session.call(options)
        |> fetch_session()
        |> put_session(:identity_session_id, credentials.session_id)
        |> put_session(:identity_token, credentials.token)
        |> put_session(:identity_locale, "en")
        |> send_resp(200, "")

      conn.resp_cookies["_new_you_key"].value
    end
  end
end
