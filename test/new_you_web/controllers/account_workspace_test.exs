defmodule NewYouWeb.AccountWorkspaceTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn
  alias NewYou.{Content, Identity}
  alias NewYou.Proof.P805

  @endpoint NewYouWeb.Endpoint

  test "the same signed-in participant can navigate both localized destinations without exposing account details" do
    P805.with_credential_fixture(fn ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      input = P805.request()
      {:ok, reg} = Identity.register(input)
      {:ok, :verified} = Identity.verify_email(reg.verification_proof)

      for {locale, workspace, profile, security} <- [
            {"en", "My account", "Profile", "Security"},
            {"af", "My rekening", "Profiel", "Sekuriteit"}
          ] do
        signed = login(input, locale)
        assert redirected_to(signed) == "/session/protected"
        landing = get(recycle(signed), redirected_to(signed))
        assert get_resp_header(landing, "cache-control") == ["no-store"]
        link = profile_link(html_response(landing, 200))
        assert LazyHTML.attribute(link, "href") == ["/account/profile?locale=" <> locale]
        assert String.trim(LazyHTML.text(link)) == workspace
        {:ok, email_copy} = Content.PrimaryEmailChangeBrowserCopy.load(locale)
        {:ok, session_copy} = Content.SessionManagementCopy.load(locale)

        for {tab, title, other, dest, label} <- [
              {"profile", profile, security, "/primary-email-change",
               email_copy["identity.change_email.start.title"]},
              {"security", security, profile, "/session/manage",
               session_copy["identity.sessions.page.title"]}
            ] do
          res = get(recycle(signed), "/account/#{tab}?locale=#{locale}")
          body = html_response(res, 200)
          doc = LazyHTML.from_document(body)
          assert doc |> LazyHTML.query("html") |> LazyHTML.attribute("lang") == [locale]
          assert doc |> LazyHTML.query("h1") |> LazyHTML.text() == title
          assert doc |> LazyHTML.query("nav") |> LazyHTML.attribute("aria-label") == [workspace]

          assert doc
                 |> LazyHTML.query("nav [aria-current=page]")
                 |> LazyHTML.attribute("aria-label") == [title]

          assert doc
                 |> LazyHTML.query("nav a")
                 |> LazyHTML.attribute("aria-label")
                 |> Enum.member?(other)

          action = doc |> LazyHTML.query("main a")
          assert Enum.count(action) == 1
          assert Enum.count(LazyHTML.query(doc, "main a.ds-design-link")) == 1
          assert LazyHTML.attribute(action, "href") == [dest <> "?locale=" <> locale]
          assert String.trim(LazyHTML.text(action)) == label
          assert get(recycle(signed), dest <> "?locale=" <> locale).status == 200
          assert get_resp_header(res, "cache-control") == ["no-store"]
          assert get_resp_header(res, "referrer-policy") == ["no-referrer"]
          refute body =~ input.email
          refute body =~ get_session(signed, :identity_session_id)
          assert res.req_headers == []
          # ConnTest sets this marker after the endpoint scrubs its connection.
          assert res.private == %{phoenix_recycled: false}
        end
      end
    end)
  end

  test "the signed-in landing page hides the link when the workspace is unavailable" do
    P805.with_credential_fixture(fn ->
      Application.put_env(:new_you, :fp001_development_entry, false)
      input = P805.request()
      {:ok, reg} = Identity.register(input)
      {:ok, :verified} = Identity.verify_email(reg.verification_proof)
      signed = login(input, "en")
      landing = get(recycle(signed), redirected_to(signed))
      assert get_resp_header(landing, "cache-control") == ["no-store"]
      assert LazyHTML.attribute(profile_link(html_response(landing, 200)), "href") == []
      assert get(recycle(signed), "/account/profile?locale=en").status == 404
    end)
  end

  test "only intentional exact localized GETs are admitted; denied sessions have a fixed localized sign-in path" do
    P805.with_credential_fixture(fn ->
      Application.put_env(:new_you, :fp001_development_entry, true)

      for tab <- ["profile", "security"], locale <- ["en", "af"] do
        path = "/account/#{tab}?locale=#{locale}"
        assert redirected_to(get(build_conn(), path)) == "/login?locale=#{locale}"
        denied = get(build_conn(), "/session/protected?locale=#{locale}")
        assert LazyHTML.attribute(profile_link(html_response(denied, 401)), "href") == []
        assert get_resp_header(denied, "cache-control") == ["no-store"]
        assert head(build_conn(), path).status == 404
        assert post(build_conn(), path, %{}).status == 404
        assert get(put_req_header(build_conn(), "sec-purpose", "prefetch"), path).status == 404
        assert get(build_conn(), path <> "&extra=1").status == 404
      end

      Application.put_env(:new_you, :fp001_development_entry, false)
      assert get(build_conn(), "/account/profile?locale=en").status == 404
    end)
  end

  test "expired and owner-revoked sessions reach neither workspace, regardless of a still-present browser cookie" do
    P805.with_credential_fixture(fn ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      input = P805.request()
      {:ok, reg} = Identity.register(input)
      {:ok, :verified} = Identity.verify_email(reg.verification_proof)
      owner = login(input, "en")

      for {state, tab, locale} <- [{:expired, "profile", "en"}, {:revoked, "security", "af"}] do
        target = login(input, locale)
        id = get_session(target, :identity_session_id)

        case state do
          :expired ->
            NewYou.Repo.query!(
              "UPDATE sessions SET idle_expires_at = now() - interval '1 second' WHERE id = $1",
              [Ecto.UUID.dump!(id)]
            )

          :revoked ->
            credentials = %{
              session_id: get_session(owner, :identity_session_id),
              token: get_session(owner, :identity_token)
            }

            assert {:ok, :revoked} = Identity.revoke_other_session(credentials, id)
        end

        response = get(recycle(target), "/account/#{tab}?locale=#{locale}")
        assert redirected_to(response) == "/login?locale=#{locale}"
        refute response.resp_body =~ "desk__rail"
        denied = get(recycle(target), "/session/protected")
        assert LazyHTML.attribute(profile_link(html_response(denied, 401)), "href") == []
        assert get_resp_header(denied, "cache-control") == ["no-store"]
      end
    end)
  end

  if System.get_env("WELL346_BROWSER_PROOF") == "1" do
    @tag timeout: 120_000
    test "native keyboard and history navigation with and without browser scripts in English and Afrikaans" do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        input = P805.request()
        {:ok, reg} = Identity.register(input)
        {:ok, :verified} = Identity.verify_email(reg.verification_proof)

        {:ok, server} =
          Bandit.start_link(
            plug: {NewYou.Proof.P805Browser.Endpoint, {self(), make_ref()}},
            ip: {127, 0, 0, 1},
            port: 0
          )

        try do
          {:ok, {_, port}} = ThousandIsland.listener_info(server)

          payload =
            Jason.encode!(%{
              origin: "http://127.0.0.1:#{port}",
              email: input.email,
              password: input.password
            })

          assert %{"stage" => "passed"} ==
                   NewYou.Proof.P805Browser.run_port(
                     System.find_executable("node"),
                     Path.expand("../../proof/well346_account_workspace_browser.mjs", __DIR__),
                     payload
                   )
        after
          Supervisor.stop(server)
        end
      end)
    end
  end

  defp login(input, locale) do
    start = get(build_conn(), "/login?locale=" <> locale)
    [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, html_response(start, 200))

    start
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post("/login", %{
      "email" => input.email,
      "password" => input.password,
      "locale" => locale,
      "_csrf_token" => csrf
    })
  end

  defp profile_link(body) do
    body |> LazyHTML.from_document() |> LazyHTML.query("a[href^='/account/profile']")
  end
end
