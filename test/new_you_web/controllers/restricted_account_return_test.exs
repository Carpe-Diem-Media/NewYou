defmodule NewYouWeb.RestrictedAccountReturnTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn
  alias NewYou.Identity
  alias NewYou.Proof.P805

  @endpoint NewYouWeb.Endpoint

  setup do
    for {key, value} <- [
          restricted_account_entries: ["nuwe-jy", "demo-b"],
          fp001_development_entry: true
        ] do
      old = Application.fetch_env(:new_you, key)
      Application.put_env(:new_you, key, value)

      on_exit(fn ->
        case old do
          :error -> Application.delete_env(:new_you, key)
          {:ok, saved} -> Application.put_env(:new_you, key, saved)
        end
      end)
    end

    :ok
  end

  test "a configured entry starts the selected account journey" do
    conn = get(build_conn(), "/start/nuwe-jy?locale=af")
    assert redirected_to(conn) == "/login?locale=af"
    assert get_session(conn, :restricted_entry) == "nuwe-jy"
  end

  test "the profile denies unknown targets, omitted selection and non-account transports" do
    for path <-
          ~w(/start/nuwe-jy /start/nuwe-jy?locale=fr /start/nuwe-jy?locale=en&locale=af
      /start/nuwe-jy?locale=en&return_to=https://example.test /start/https%3A%2F%2Fexample.test?locale=en
      /start/other?locale=en /start/../demo-b?locale=af /login?locale=en /en /account/profile?locale=en
      /live/websocket /live/longpoll /dev/design-system/live/websocket /participant /session/protected) do
      denied = get(build_conn(), path)
      assert denied.status == 404
      assert get_resp_header(denied, "location") == []
      assert denied.resp_body == ""
    end

    assert post(build_conn(), "/login", %{locale: "en", selector: "demo-b"}).status == 404
    Application.delete_env(:new_you, :restricted_account_entries)
    assert get(build_conn(), "/start/demo-b?locale=en").status == 404
  end

  test "a language switch survives password renewal without changing a stored preference" do
    P805.with_credential_fixture(fn ->
      request = P805.request(%{preferred_language: :en})
      {:ok, registration} = Identity.register(request)
      {:ok, :verified} = Identity.verify_email(registration.verification_proof)
      start = get(build_conn(), "/start/nuwe-jy?locale=en")
      login = get(recycle(start), redirected_to(start))
      assert login.resp_body =~ "/login?locale=af"
      refute login.resp_body =~ "/password/reset"
      switched = get(recycle(login), "/login?locale=af")

      assert post(recycle(switched), "/login", %{
               email: request.email,
               password: request.password,
               locale: "af",
               return_to: "https://example.test"
             }).status == 404

      assert post(recycle(switched), "/login", %{
               email: request.email,
               password: request.password,
               locale: "en"
             }).status == 404

      signed =
        post(recycle(switched), "/login", %{
          email: request.email,
          password: request.password,
          locale: "af"
        })

      assert redirected_to(signed) == "/entry/nuwe-jy?locale=af"
      refute get_session(signed, :language_handoff)
      page = get(recycle(signed), redirected_to(signed))
      account = P805.account!(registration.account_id)
      assert account.preferred_language == :en
      assert page.status == 200
      assert page.resp_body =~ "Nuwe Jy"
      assert page.resp_body =~ NewYou.platform_name()

      assert page.resp_body =~
               NewYouWeb.SignInCopy.text!("identity.session.protected.status", "af")

      assert page.resp_body =~ NewYouWeb.SignInCopy.text!("shared.navigation.logout", "af")

      for private <- [
            account.pmr,
            request.email,
            request.password,
            get_session(signed, :identity_token),
            "href=\"/account",
            "/session/manage",
            "Demo B"
          ] do
        refute page.resp_body =~ private
      end

      id = get_session(signed, :identity_session_id)
      # A touch must be observable even if login and denial occur in one second.
      NewYou.Repo.query!(
        "UPDATE sessions SET last_seen_at = now() - interval '1 minute' WHERE id = $1",
        [Ecto.UUID.dump!(id)]
      )

      before = Ash.get!(Identity.Session, id, authorize?: false)

      for path <-
            ~w(/entry/demo-b?locale=af /entry/nuwe-jy?locale=af&target=other /session/protected /account/profile?locale=af /session/manage /dev/support/account-access /password/reset?locale=af) do
        assert get(recycle(signed), path).status == 404
      end

      for path <-
            ~w(/session/manage/all /dev/support/account-access /primary-email-change /language /password/reset) do
        assert post(recycle(signed), path, %{locale: "af"}).status == 404
      end

      stale = get(recycle(signed), "/entry/nuwe-jy?locale=en")
      assert stale.status == 401
      refute stale.resp_body =~ "Nuwe Jy"
      document = LazyHTML.from_document(stale.resp_body)
      assert document |> LazyHTML.query("html") |> LazyHTML.attribute("lang") == ["af"]
      form = LazyHTML.query(document, "#password-login")
      [locale] = form |> LazyHTML.query("input[name=locale]") |> LazyHTML.attribute("value")
      [csrf] = form |> LazyHTML.query("input[name=_csrf_token]") |> LazyHTML.attribute("value")
      assert locale == "af"
      assert head(recycle(signed), redirected_to(signed)).status == 404
      Application.put_env(:new_you, :restricted_account_entries, ["demo-b"])
      assert get(recycle(signed), redirected_to(signed)).status == 404
      assert post(recycle(signed), "/session/logout", %{locale: "af"}).status == 404

      assert post(recycle(switched), "/login", %{
               email: request.email,
               password: request.password,
               locale: "af"
             }).status == 404

      assert Ash.get!(Identity.Session, id, authorize?: false) == before

      assert P805.scalar("SELECT count(*) FROM sessions WHERE account_id = $1", [
               Ecto.UUID.dump!(account.id)
             ]) == 1

      Application.put_env(:new_you, :restricted_account_entries, ["nuwe-jy"])

      NewYou.Repo.query!(
        "UPDATE sessions SET idle_expires_at = now() - interval '1 second' WHERE id = $1",
        [Ecto.UUID.dump!(id)]
      )

      expired = get(recycle(signed), redirected_to(signed))
      assert expired.status == 401
      refute expired.resp_body =~ "Nuwe Jy"

      fresh =
        stale
        |> recycle()
        |> put_private(:plug_skip_csrf_protection, false)
        |> post("/login", %{
          email: request.email,
          password: request.password,
          locale: locale,
          _csrf_token: csrf
        })

      assert redirected_to(fresh) == "/entry/nuwe-jy?locale=af"
      assert get(recycle(fresh), redirected_to(fresh)).status == 200
    end)
  end

  test "magic is passive until confirmation and a consumed proof cannot restore a logged out Session" do
    P805.with_credential_fixture(fn ->
      proof = NewYou.Proof.MagicScannerCases.magic_proof("af")
      start = get(build_conn(), "/start/demo-b?locale=en")
      url = "/login/magic/confirm?" <> URI.encode_query(%{proof: proof, locale: "af"})
      passive = get(recycle(start), url)
      assert passive.status == 200
      assert passive.resp_body =~ ~s(lang="en")
      refute get_session(passive, :identity_session_id)
      params = %{proof: proof, locale: "en"}
      signed = post(recycle(passive), "/login/magic/confirm", params)
      target = redirected_to(signed, 303)
      assert target == "/entry/demo-b?locale=en"
      refute signed.resp_body =~ proof
      assert get(recycle(signed), target).resp_body =~ "Demo B"
      logout = post(recycle(signed), "/session/logout", %{locale: "en"})
      assert logout.status == 200
      refute get_session(logout, :identity_token)
      assert get(recycle(signed), target).status == 401
      replay = post(recycle(passive), "/login/magic/confirm", params)
      assert replay.status == 200
      refute get_session(replay, :identity_session_id)
      assert get(recycle(replay), target).status == 401
    end)
  end

  test "unavailable recovery evidence removes discovery and denies direct requests" do
    start = get(build_conn(), "/start/demo-b?locale=af")
    assert get(recycle(start), redirected_to(start)).resp_body =~ "/recovery?locale=af"

    Process.put(
      {NewYou.Content.RecoveryBrowserCopy, :evidence_root},
      Path.join(System.tmp_dir!(), Ecto.UUID.generate())
    )

    refute get(recycle(start), redirected_to(start)).resp_body =~ "/recovery?locale=af"
    assert get(recycle(start), "/recovery?locale=af").status == 503
    assert post(recycle(start), "/recovery", %{locale: "af"}).status == 503
  end
end
