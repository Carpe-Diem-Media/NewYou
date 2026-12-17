if System.get_env("WELL335_BROWSER_PROOF") == "1" do
  # Run explicitly with the same BROWSER_TOOLS_ROOT as public_home_browser.mjs.
  defmodule NewYouWeb.PublicHomeLanguageBrowserTest do
    use ExUnit.Case, async: false
    alias NewYou.Identity
    alias NewYou.Proof.{P805, P805Browser}

    # Protected navigation touches activity. Compare the Session immediately after
    # login with the first authenticated public read, before any protected reload.
    def init(opts), do: opts

    def call(%{request_path: "/__proof/delivery"} = conn, observer) do
      operation = Plug.Conn.fetch_query_params(conn).query_params["operation"]
      send(observer, {:registration, operation})
      NewYou.Proof.P819Browser.Endpoint.call(conn, [])
    end

    def call(conn, observer) do
      conn = Plug.Conn.register_before_send(conn, &observe_session(&1, observer))
      P805Browser.Endpoint.call(conn, {observer, make_ref()})
    end

    defp observe_session(%{request_path: path, status: 200} = response, observer)
         when path in ["/session/protected", "/en", "/af"] do
      if id = Plug.Conn.get_session(response, :identity_session_id) do
        send(observer, {:session, path, Ash.get!(Identity.Session, id, authorize?: false)})
      end

      response
    end

    defp observe_session(response, _observer), do: response

    test "lost acknowledgements reconcile against Identity without extending the Session" do
      run_browser("recovery", :en, :af)
    end

    test "an anonymous Afrikaans choice transfers to an English Account after login" do
      run_browser("transfer", :en, :af)
    end

    test "an anonymous English choice transfers to an Afrikaans Account after login" do
      run_browser("transfer", :af, :en)
    end

    test "passive locale navigation leaves the Account preference intact" do
      run_browser("passive", :en, :en)
    end

    test "uncertain handoff does not confirm a save or replay on reload" do
      run_browser("uncertain", :en, :en)
    end

    test "a committed handoff with a lost response is reconciled without another write" do
      run_browser("lost", :af, :en)
    end

    test "English registration supersedes an anonymous Afrikaans choice" do
      run_browser("register", :en, :en)
    end

    test "Afrikaans registration supersedes an anonymous English choice" do
      run_browser("register", :af, :af)
    end

    defp run_browser(mode, initial, expected) do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        request = P805.request(%{preferred_language: initial})

        unless mode == "register" do
          {:ok, registration} = Identity.register(request)
          {:ok, :verified} = Identity.verify_email(registration.verification_proof)
        end

        magic =
          if mode in ~w(register lost uncertain transfer),
            do: NewYou.Proof.MagicScannerCases.magic_proof("en")

        server =
          start_supervised!({Bandit, plug: {__MODULE__, self()}, ip: {127, 0, 0, 1}, port: 0})

        {:ok, {_, port}} = ThousandIsland.listener_info(server)

        payload =
          Jason.encode!(%{
            mode: mode,
            magic: magic,
            initial: initial,
            port: port,
            email: request.email,
            password: request.password
          })

        result =
          try do
            P805Browser.run_port(
              System.find_executable("node"),
              Path.expand("../../proof/public_home_language.mjs", __DIR__),
              payload
            )
          after
            receive do
              {:registration, operation} -> P805.track_operation(operation)
            after
              0 -> :ok
            end
          end

        assert result == %{"recovered" => true}
        assert_received {:session, "/session/protected", before}
        assert_received {:session, path, after_handoff} when path in ["/en", "/af"]
        assert before == after_handoff

        if mode == "recovery" do
          assert before == Ash.get!(Identity.Session, before.id, authorize?: false)
        end

        assert P805.account!(before.account_id).preferred_language == expected
      end)
    end
  end
end
