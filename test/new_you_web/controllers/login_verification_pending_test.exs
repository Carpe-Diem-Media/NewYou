defmodule NewYouWeb.LoginVerificationPendingTest do
  @moduledoc "WELL-329 browser journey: unverified password sign-in and resend recovery."
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.Content.LoginVerificationPendingCopy, as: Pending
  alias NewYou.Identity
  alias NewYou.Proof.P805
  @endpoint NewYouWeb.Endpoint

  setup do
    flags = [:p8_08_browser_development_fixtures, :p8_05_browser_development_fixtures]
    old = Map.new(flags, &{&1, Application.get_env(:new_you, &1)})
    Enum.each(flags, &Application.put_env(:new_you, &1, true))

    on_exit(fn ->
      Enum.each(old, fn
        {flag, nil} -> Application.delete_env(:new_you, flag)
        {flag, value} -> Application.put_env(:new_you, flag, value)
      end)
    end)
  end

  defp intents(email),
    do: P805.scalar("SELECT count(*) FROM message_intents WHERE destination = $1", [email])

  defp login(email, password, locale \\ "en", extra \\ %{}) do
    post(
      build_conn(),
      "/login",
      Map.merge(%{"email" => email, "password" => password, "locale" => locale}, extra)
    )
  end

  defp text(html, selector) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> String.trim()
  end

  test "correct password on an unverified Account renders the approved EN/AF pending view" do
    P805.with_fixture(fn ->
      request = P805.request()
      {:ok, registration} = Identity.register(request)
      account_id = Ecto.UUID.dump!(registration.account_id)
      before_intents = intents(request.email)

      before_tokens =
        P805.scalar("SELECT count(*) FROM tokens WHERE account_id = $1", [account_id])

      for locale <- ["en", "af"] do
        conn = login(request.email, request.password, locale)
        html = html_response(conn, 200)

        assert html =~ ~r/<html[^>]* lang="#{locale}">/

        assert text(html, "h1") ==
                 Pending.text!("identity.login.verification_pending.title", locale)

        assert text(html, "#sign-in-verification-pending") ==
                 Pending.text!("identity.login.unverified", locale)

        assert text(html, "#verification-resend-form p") ==
                 Pending.text!("identity.login.verification_pending.resend_prompt", locale)

        assert text(html, "#verification-resend-form button.h-auto.whitespace-normal") ==
                 Pending.text!("identity.verification.resend.action", locale)

        assert text(html, "#verification-pending-back") ==
                 Pending.text!("identity.login.verification_pending.back", locale)

        assert html =~ ~s(href="/login?locale=#{locale}")
        assert html =~ ~s(action="/verification/resend")
        refute html =~ "sign-in-error"

        # No credential material, Account identifier or Session authority leaks.
        refute html =~ request.password
        refute html =~ registration.account_id
        refute get_session(conn, :identity_session_id)
        refute get_session(conn, :identity_token)
        refute Enum.join(get_resp_header(conn, "set-cookie"), " ") =~ "identity"
        assert get_resp_header(conn, "cache-control") == ["no-store"]
        assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
        assert (conn |> recycle() |> get("/session/protected")).status == 401
      end

      assert P805.scalar("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id]) == 0

      assert P805.scalar("SELECT count(*) FROM tokens WHERE account_id = $1", [account_id]) ==
               before_tokens

      # Sign-in never dispatches another verification message by itself.
      assert intents(request.email) == before_intents
    end)
  end

  test "wrong, unknown, restricted and client-asserted attempts keep the generic response" do
    P805.with_fixture(fn ->
      request = P805.request()
      {:ok, registration} = Identity.register(request)
      unknown = P805.request()
      generic = NewYouWeb.SignInCopy.text!("identity.login.credential_failure", "en")
      pending = Pending.text!("identity.login.unverified", "en")

      responses = [
        login(request.email, request.password <> "x"),
        login(unknown.email, unknown.password),
        login(request.email, request.password <> "x", "en", %{
          "verification_pending" => "true",
          "email_verified" => "false",
          "account_id" => registration.account_id
        })
      ]

      for conn <- responses do
        html = html_response(conn, 200)
        assert text(html, "#sign-in-error") == generic
        refute html =~ pending
        refute html =~ "verification-resend-form"
      end

      [wrong, missing | _] = responses
      strip = &String.replace(&1, ~r/name="_csrf_token"[^>]*>/, "")
      assert strip.(wrong.resp_body) == strip.(missing.resp_body)

      NewYou.Repo.query!("UPDATE accounts SET security_posture = 'held' WHERE id = $1", [
        Ecto.UUID.dump!(registration.account_id)
      ])

      held = html_response(login(request.email, request.password), 200)
      assert text(held, "#sign-in-error") == generic
      refute held =~ pending

      # The pending view has no GET route or query switch.
      direct = get(build_conn(), "/login?locale=en&verification_pending=true")
      refute html_response(direct, 200) =~ pending
      assert get(build_conn(), "/login/verification-pending?locale=en").status == 404
    end)
  end

  test "the pending view's resend uses the existing neutral recovery and creates no Session" do
    P805.with_fixture(fn ->
      request = P805.request()
      {:ok, registration} = Identity.register(request)
      account_id = Ecto.UUID.dump!(registration.account_id)
      pending = login(request.email, request.password, "af")
      html = html_response(pending, 200)

      [operation_id] =
        html
        |> LazyHTML.from_document()
        |> LazyHTML.query(~s(input[name="resend[operation_id]"]))
        |> LazyHTML.attribute("value")

      form = %{
        "operation_id" => operation_id,
        "preferred_language" => "af",
        "email" => request.email
      }

      first = post(recycle(pending), "/verification/resend", %{"resend" => form})
      body = html_response(first, 200)

      assert body =~
               NewYouWeb.RegistrationHTML.copy(
                 "identity.verification.resend.accepted_neutral",
                 "af"
               )

      refute get_session(first, :identity_session_id)
      after_first = intents(request.email)

      # Replaying the same operation is idempotent through the owner interface.
      replay = post(build_conn(), "/verification/resend", %{"resend" => form})

      assert html_response(replay, 200) =~
               NewYouWeb.RegistrationHTML.copy(
                 "identity.verification.resend.accepted_neutral",
                 "af"
               )

      assert intents(request.email) == after_first
      assert P805.scalar("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id]) == 0

      # Resend supersedes the earlier challenge; nothing was verified by it.
      assert {:error, :verification_unavailable} =
               Identity.verify_email(registration.verification_proof)

      still_pending = html_response(login(request.email, request.password), 200)
      assert still_pending =~ "sign-in-verification-pending"
    end)
  end
end
