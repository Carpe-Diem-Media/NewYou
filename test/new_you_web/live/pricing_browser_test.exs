defmodule NewYouWeb.PricingBrowserTest do
  use ExUnit.Case, async: false
  import Plug.Conn

  setup_all do
    Mix.Task.run("assets.build")
    :ok
  end

  test "authenticated Chromium can operate the pricing dashboard" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      credentials = NewYou.PricingFixtures.operator()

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

      cookie = conn.resp_cookies["_new_you_key"].value
      :ok = Ecto.Adapters.SQL.Sandbox.mode(NewYou.Repo, {:shared, self()})

      {:ok, server} =
        Bandit.start_link(
          plug: NewYouWeb.Endpoint,
          ip: {127, 0, 0, 1},
          port: 0
        )

      {:ok, {_address, port}} = ThousandIsland.listener_info(server)

      try do
        result =
          NewYou.Proof.P805Browser.run_port(
            System.find_executable("node"),
            Path.expand("../../proof/well211_pricing_browser.mjs", __DIR__),
            Jason.encode!(%{port: port, cookie: cookie})
          )

        assert result["cleanup"]

        assert Enum.all?(
                 ~w(loaded history keyboard reflow validation draft confirmation published stale session_loss),
                 &result["checks"][&1]
               )
      after
        Supervisor.stop(server)
        :ok = Ecto.Adapters.SQL.Sandbox.mode(NewYou.Repo, :manual)
      end
    end)
  end
end
