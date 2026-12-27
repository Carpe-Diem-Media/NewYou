defmodule NewYouWeb.PublicHomeControllerTest do
  use NewYouWeb.ConnCase, async: false

  setup do
    previous = Application.fetch_env(:new_you, :fp001_development_entry)
    Application.put_env(:new_you, :fp001_development_entry, true)

    on_exit(fn ->
      case previous do
        :error -> Application.delete_env(:new_you, :fp001_development_entry)
        {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
      end
    end)
  end

  for locale <- ~w(en af) do
    @locale locale
    test "GET and HEAD /#{locale} preserve approved discovery and private entry", %{conn: conn} do
      path = "/" <> @locale
      response = get(conn, path)
      html = html_response(response, 200)
      assert get_resp_header(response, "cache-control") == ["private, no-store"]
      assert html =~ ~s(lang="#{@locale}")
      assert html =~ "noindex"
      assert html =~ ~s(href="#approach")
      assert html =~ ~s(href="/register?locale=#{@locale}")
      assert html =~ ~s(href="/login?locale=#{@locale}")
      refute html =~ "{{"
      assert length(Regex.scan(~r/<h1\b/, html)) == 1
      assert response(conn |> head(path), 200) == ""
      assert html_response(get(conn, "/register?locale=" <> @locale), 200) =~ "registration-form"
      assert html_response(get(conn, "/login?locale=" <> @locale), 200) =~ "password"
    end
  end

  test "no account actions without normal entry eligibility", %{conn: conn} do
    Application.put_env(:new_you, :fp001_development_entry, false)
    html = html_response(get(conn, "/en"), 200)
    refute html =~ "/register"
    refute html =~ "/login"
    refute html =~ ~s(href="/legal/)
    assert html =~ "id=\"faq\""
  end

  test "indeterminate credentials allow reading but no account shortcuts", %{conn: conn} do
    html =
      conn
      |> init_test_session(identity_token: "invalid-session")
      |> get("/af")
      |> html_response(200)

    assert html =~ "data-checking"
    refute html =~ "/register"
    refute html =~ "/login"
    refute html =~ "invalid-session"
    refute html =~ "public-home__availability"
  end

  test "a signed-in visitor changes language explicitly without extending the session" do
    alias NewYou.Proof.P805
    alias NewYou.Identity

    P805.with_fixture(fn ->
      request = P805.request(%{email: "language-#{Ecto.UUID.generate()}@example.test"})
      assert {:ok, registration} = Identity.register(request)
      assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
      assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
      session = [identity_token: credentials.token, identity_session_id: credentials.session_id]
      before = Ash.get!(Identity.Session, credentials.session_id, authorize?: false)

      assert {:ok, %{preferred_language: initial}} =
               Identity.public_navigation_status(credentials)

      target = if initial == :en, do: "af", else: "en"

      html =
        build_conn() |> init_test_session(session) |> get("/" <> target) |> html_response(200)

      assert html =~ ~s(data-preference="#{initial}")
      refute html =~ "/register"
      refute html =~ "/login"
      refute html =~ credentials.token

      assert {:ok, %{preferred_language: ^initial}} =
               Identity.public_navigation_status(credentials)

      assert build_conn()
             |> init_test_session(session)
             |> post("/language", %{locale: target})
             |> response(204) == ""

      assert {:ok, %{preferred_language: saved}} = Identity.public_navigation_status(credentials)
      assert Atom.to_string(saved) == target
      assert before == Ash.get!(Identity.Session, credentials.session_id, authorize?: false)
    end)
  end

  test "invalid legal versions suppress account entry and both legal links", %{conn: conn} do
    versions = Application.fetch_env!(:new_you, :identity_registration_legal_versions)

    on_exit(fn ->
      Application.put_env(:new_you, :identity_registration_legal_versions, versions)
    end)

    Application.put_env(:new_you, :identity_registration_legal_versions, %{})
    html = html_response(get(conn, "/af"), 200)
    refute html =~ "/register"
    refute html =~ "/login"
    refute html =~ ~s(href="/legal/)
    assert html =~ "public-home__availability"
  end

  test "preference requests require CSRF and current Identity authority" do
    denied =
      build_conn()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/language", %{locale: "af"})

    assert denied.status == 403
    assert post(build_conn(), "/language", %{locale: "af"}).status == 503
    assert post(build_conn(), "/language", %{locale: "es"}).status == 404
  end

  test "unsupported paths and methods", %{conn: conn} do
    assert get(conn, "/fr").status == 404
    assert post(conn, "/af", %{}).status == 404
  end
end
