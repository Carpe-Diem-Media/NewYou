if System.get_env("WELL335_BROWSER_PROOF") == "1" do
  # Run explicitly with the same BROWSER_TOOLS_ROOT as public_home_browser.mjs.
  defmodule NewYouWeb.PublicHomeLanguageBrowserTest do
    use ExUnit.Case, async: false
    alias NewYou.Identity
    alias NewYou.Proof.{P805, P805Browser}

    # Capture the actual Session on the first homepage response, after ordinary login.
    def init(opts), do: opts

    def call(conn, observer) do
      conn =
        Plug.Conn.register_before_send(conn, fn response ->
          if response.request_path == "/af" do
            id = Plug.Conn.get_session(response, :identity_session_id)

            if id,
              do: send(observer, {:session, Ash.get!(Identity.Session, id, authorize?: false)})
          end

          response
        end)

      P805Browser.Endpoint.call(conn, {observer, make_ref()})
    end

    test "lost acknowledgements reconcile against Identity without extending the Session" do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        request = P805.request(%{preferred_language: :en})
        {:ok, registration} = Identity.register(request)
        {:ok, :verified} = Identity.verify_email(registration.verification_proof)

        server =
          start_supervised!({Bandit, plug: {__MODULE__, self()}, ip: {127, 0, 0, 1}, port: 0})

        {:ok, {_, port}} = ThousandIsland.listener_info(server)
        payload = Jason.encode!(%{port: port, email: request.email, password: request.password})

        result =
          P805Browser.run_port(
            System.find_executable("node"),
            Path.expand("../../proof/public_home_language.mjs", __DIR__),
            payload
          )

        assert result == %{"recovered" => true}
        assert_received {:session, before}
        assert before == Ash.get!(Identity.Session, before.id, authorize?: false)

        assert Ash.get!(Identity.Account, registration.account_id, authorize?: false).preferred_language ==
                 :af
      end)
    end
  end
end
