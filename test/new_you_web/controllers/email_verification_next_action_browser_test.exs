if System.get_env("WELL452_BROWSER_PROOF") == "1" do
  defmodule NewYouWeb.EmailVerificationNextActionBrowserTest do
    use ExUnit.Case, async: false

    alias NewYou.Identity
    alias NewYou.Proof.{P805, P805Browser, PassiveEvidence, VerificationScannerCases}
    alias NewYouWeb.{DevelopmentEntry, SignInCopy, VerificationCopy}

    @script Path.expand("../../proof/well452_verification_next_action_browser.mjs", __DIR__)
    @checks ~w(confirmation_form explicit_verification native_login_focus same_locale_login)

    for {locale, language, login_label} <- [{"en", :en, "Log in"}, {"af", :af, "Meld aan"}] do
      @locale locale
      @language language
      @login_label login_label

      @tag timeout: 90_000
      test "#{locale} verification offers one visible keyboard action at 320 CSS px" do
        node = System.get_env("WELL452_NODE_BIN")
        assert is_binary(node) and Path.type(node) == :absolute
        assert System.find_executable("node") == node

        assert driver_environment_private?(),
               "browser driver debug and preload settings must be absent"

        P805.with_credential_fixture(fn ->
          Application.put_env(:new_you, :fp001_development_entry, true)
          Application.put_env(:new_you, :p8_08_browser_development_fixtures, false)
          assert DevelopmentEntry.enabled?() and SignInCopy.available?()

          {:ok, registration} = Identity.register(P805.request(%{preferred_language: @language}))
          refute VerificationScannerCases.account(registration).email_verified?
          before = PassiveEvidence.snapshot(registration.account_id)
          ref = make_ref()

          browser_witness(node, registration, ref, @locale, @login_label)

          assert VerificationScannerCases.account(registration).email_verified?
          after_verification = PassiveEvidence.snapshot(registration.account_id)
          assert after_verification.sessions == before.sessions

          assert observed(ref, []) |> Enum.sort() ==
                   Enum.sort([
                     {:confirmation_form, true},
                     {:explicit_verification, true},
                     {:same_locale_login, true}
                   ])
        end)
      end
    end

    defp browser_witness(node, registration, ref, locale, login_label) do
      {:ok, listener} =
        Bandit.start_link(
          plug: {__MODULE__.Endpoint, {self(), ref}},
          ip: {127, 0, 0, 1},
          port: 0
        )

      try do
        {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)

        result =
          P805Browser.run_port(node, @script, payload(port, registration, locale, login_label))

        assert closed_result?(result), "browser witness or browser cleanup not verified"
      after
        Supervisor.stop(listener, :normal, 4_000)
      end
    end

    defp closed_result?(result),
      do: result == %{"cleanup" => true, "checks" => Map.new(@checks, &{&1, true})}

    defp driver_environment_private? do
      Enum.all?(
        ~w(DEBUG NODE_OPTIONS NODE_PATH NODE_DEBUG NODE_DEBUG_NATIVE NODE_V8_COVERAGE
           PUPPETEER_DEBUG PUPPETEER_LOGLEVEL SSLKEYLOGFILE),
        &(System.get_env(&1) in [nil, ""])
      )
    end

    defp payload(port, registration, locale, login_label) do
      Jason.encode!(%{
        port: port,
        locale: locale,
        proof: registration.verification_proof,
        login_label: login_label,
        verified_title:
          VerificationCopy.text!("identity.verification.result.verified.title", locale),
        verified_body:
          VerificationCopy.text!("identity.verification.result.verified.body", locale),
        login_title: SignInCopy.text!("identity.login.title", locale)
      })
    end

    defp observed(ref, progress) do
      receive do
        {^ref, role, safe?} -> observed(ref, [{role, safe?} | progress])
      after
        0 -> progress
      end
    end

    defmodule Endpoint do
      @moduledoc false
      @behaviour Plug
      import Plug.Conn

      def init(opts), do: opts

      def call(conn, {observer, ref}) do
        case {conn.method, conn.request_path} do
          {"GET", "/verification/confirm"} ->
            endpoint(conn, observer, ref, :confirmation_form)

          {"POST", "/verification/confirm"} ->
            endpoint(conn, observer, ref, :explicit_verification)

          {"GET", "/login"} ->
            endpoint(conn, observer, ref, :same_locale_login)

          {"GET", "/favicon.ico"} ->
            endpoint(conn, observer, ref, nil)

          {"GET", "/assets/" <> _} ->
            endpoint(conn, observer, ref, nil)

          {"GET", "/fonts/" <> _} ->
            endpoint(conn, observer, ref, nil)

          {"GET", "/images/" <> _} ->
            endpoint(conn, observer, ref, nil)

          _ ->
            send_resp(conn, 404, "")
        end
      end

      defp endpoint(conn, observer, ref, role) do
        conn =
          if role do
            register_before_send(conn, fn response ->
              session_safe =
                response.status == 200 and
                  Enum.all?(Map.keys(get_session(response)), &(&1 == "_csrf_token"))

              send(observer, {ref, role, session_safe})
              response
            end)
          else
            conn
          end

        :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

        try do
          NewYouWeb.Endpoint.call(conn, NewYouWeb.Endpoint.init([]))
        after
          :ok = Ecto.Adapters.SQL.Sandbox.checkin(NewYou.Repo)
        end
      end
    end
  end
end
