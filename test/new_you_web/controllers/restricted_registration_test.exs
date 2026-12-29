defmodule NewYouWeb.RestrictedRegistrationTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.Identity
  alias NewYou.Proof.P805
  @endpoint NewYouWeb.Endpoint

  setup do
    old_entry = Application.fetch_env(:new_you, :fp001_development_entry)
    Application.put_env(:new_you, :fp001_development_entry, true)
    previous = Application.fetch_env(:new_you, :restricted_account_entries)
    Application.put_env(:new_you, :restricted_account_entries, ["nuwe-jy", "demo-b"])

    on_exit(fn ->
      case old_entry do
        :error -> Application.delete_env(:new_you, :fp001_development_entry)
        {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
      end

      case previous do
        :error -> Application.delete_env(:new_you, :restricted_account_entries)
        {:ok, value} -> Application.put_env(:new_you, :restricted_account_entries, value)
      end
    end)

    :ok
  end

  test "restricted registration enforces age and legal gates and retries without duplicate effects" do
    P805.with_credential_fixture(fn ->
      request = P805.request(%{preferred_language: :en})
      registration = registration_params(request)

      for field <- ~w(confirmed_age_18 terms_accepted privacy_accepted) do
        conn =
          start()
          |> recycle()
          |> post("/register", %{"registration" => Map.put(registration, field, "false")})

        assert html_response(conn, 200) =~ "registration-form"
        assert count("SELECT count(*) FROM accounts WHERE email = $1", [request.email]) == 0
        refute get_session(conn, :identity_session_id)
      end

      first = start() |> recycle() |> post("/register", %{"registration" => registration})
      assert html_response(first, 200) =~ "verification-resend-form"
      refute get_session(first, :identity_session_id)
      [account] = accounts(request.email)
      account_id = Ecto.UUID.dump!(account.id)
      assert account.confirmed_age_18?
      assert account.acceptance_locale == :en
      assert %DateTime{} = account.legal_accepted_at
      refute first.resp_body =~ ~s(href="/?locale=)
      refute account.email_verified?
      assert account.terms_version_id == request.terms_version_id
      assert account.privacy_version_id == request.privacy_version_id

      assert count("SELECT count(*) FROM identity_pmr_reservations WHERE pmr = $1", [account.pmr]) ==
               1

      assert count("SELECT count(*) FROM identity_grants WHERE subject_account_id = $1", [
               account_id
             ]) == 0

      before_intents = intents(request.email)

      retry = start() |> recycle() |> post("/register", %{"registration" => registration})
      assert html_response(retry, 200) =~ "verification-resend-form"
      assert [same] = accounts(request.email)
      assert same.id == account.id
      assert same.pmr == account.pmr
      assert intents(request.email) == before_intents

      assert count("SELECT count(*) FROM identity_grants WHERE subject_account_id = $1", [
               account_id
             ]) == 0

      assert count("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id]) == 0
    end)
  end

  test "pending sign-in and explicit resend preserve restricted intent without issuing a session" do
    P805.with_credential_fixture(fn ->
      request = P805.request(%{preferred_language: :en})
      {:ok, registration} = Identity.register(request)
      account_id = Ecto.UUID.dump!(registration.account_id)
      before_intents = intents(request.email)
      pending = start() |> recycle() |> login(request.email, request.password)
      assert html_response(pending, 200) =~ "sign-in-verification-pending"
      refute get_session(pending, :identity_session_id)
      assert intents(request.email) == before_intents
      assert (pending |> recycle() |> get("/entry/demo-b?locale=en")).status == 401

      for {email, password} <- [
            {request.email, request.password <> "wrong"},
            {"unknown@example.test", request.password}
          ] do
        failed = start() |> recycle() |> login(email, password)
        assert html_response(failed, 200) =~ "sign-in-error"
        refute failed.resp_body =~ "sign-in-verification-pending"
        refute get_session(failed, :identity_session_id)
      end

      [operation_id] =
        pending.resp_body
        |> LazyHTML.from_document()
        |> LazyHTML.query(~s(input[name="resend[operation_id]"]))
        |> LazyHTML.attribute("value")

      form = %{
        "operation_id" => operation_id,
        "preferred_language" => "en",
        "email" => request.email
      }

      resent = pending |> recycle() |> post("/verification/resend", %{"resend" => form})
      assert html_response(resent, 200) =~ "verification-resend-form"
      after_resend = intents(request.email)
      assert after_resend == before_intents + 1
      replay = resent |> recycle() |> post("/verification/resend", %{"resend" => form})
      assert replay.status == 200
      assert intents(request.email) == after_resend
      assert count("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id]) == 0
      refute get_session(replay, :identity_session_id)

      assert {:error, :verification_unavailable} =
               Identity.verify_email(registration.verification_proof)
    end)
  end

  test "verification stays explicit and fresh login returns to the selected entry for the same identity" do
    P805.with_credential_fixture(fn ->
      request = P805.request(%{preferred_language: :en})
      form = get(recycle(start()), "/register?locale=en")
      assert form.status == 200

      pending =
        post(recycle(form), "/register", %{"registration" => registration_params(request)})

      assert pending.status == 200
      [original] = accounts(request.email)
      account_id = Ecto.UUID.dump!(original.id)
      before_intents = intents(request.email)
      proof = delivered_proof(request.operation_id)
      url = "/verification/confirm?" <> URI.encode_query(%{proof: proof, locale: "en"})
      passive = get(recycle(pending), url)
      refute passive.resp_body =~ "Demo B"
      assert passive.status == 200
      refute Ash.get!(Identity.Account, original.id, authorize?: false).email_verified?
      refute get_session(passive, :identity_session_id)
      assert (passive |> recycle() |> get("/entry/demo-b?locale=en")).status == 401

      verified =
        passive |> recycle() |> post("/verification/confirm", %{proof: proof, locale: "en"})

      assert verified.status == 200
      assert Ash.get!(Identity.Account, original.id, authorize?: false).email_verified?
      refute get_session(verified, :identity_session_id)

      replay =
        verified |> recycle() |> post("/verification/confirm", %{proof: proof, locale: "en"})

      assert replay.status == 200
      assert replay.resp_body =~ NewYouWeb.EmailVerificationHTML.copy(:unavailable, "title", "en")
      refute get_session(replay, :identity_session_id)
      assert intents(request.email) == before_intents

      assert count("SELECT count(*) FROM identity_grants WHERE subject_account_id = $1", [
               account_id
             ]) == 0

      assert count("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id]) == 0

      authenticated = replay |> recycle() |> login(request.email, request.password)
      assert redirected_to(authenticated) == "/entry/demo-b?locale=en"
      page = authenticated |> recycle() |> get("/entry/demo-b?locale=en")

      assert html_response(page, 200)
             |> LazyHTML.from_document()
             |> LazyHTML.query("h1")
             |> LazyHTML.text()
             |> String.trim() == "Demo B"

      [same] = accounts(request.email)
      assert same.id == original.id
      assert same.pmr == original.pmr
      Application.delete_env(:new_you, :restricted_account_entries)
      ordinary = login(build_conn(), request.email, request.password)
      assert redirected_to(ordinary) == "/session/protected"
      assert get_session(ordinary, :identity_session_id)
      assert (ordinary |> recycle() |> get("/session/protected")).resp_body =~ original.pmr
    end)
  end

  test "configuration disables entry and nil keeps ordinary login" do
    P805.with_credential_fixture(fn ->
      assert get(build_conn(), "/entry/demo-b?locale=en").status == 404
      Application.put_env(:new_you, :restricted_account_entries, [])
      assert get(build_conn(), "/start/demo-b?locale=en").status == 404
      assert get(build_conn(), "/entry/demo-b?locale=en").status == 404
      Application.delete_env(:new_you, :restricted_account_entries)
      request = P805.request(%{preferred_language: :en})
      {:ok, registration} = Identity.register(request)
      assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)

      assert redirected_to(login(build_conn(), request.email, request.password)) ==
               "/session/protected"
    end)
  end

  defp delivered_proof(operation_id) do
    require Ash.Query

    intent =
      NewYou.Communications.MessageIntent
      |> Ash.Query.filter(source_operation_id == ^operation_id)
      |> Ash.read_one!(authorize?: false)

    parent = self()

    Process.put(:p810_provider, fn _, payload ->
      [_, encoded] = Regex.run(~r{/verification/confirm\?[^\s]*proof=([^&\s]+)}, payload.body)
      send(parent, {:verification, URI.decode_www_form(encoded)})
      :delivered
    end)

    assert {:ok, :processed} = NewYou.Communications.execute(intent.id)
    assert_receive {:verification, proof}
    proof
  after
    Process.delete(:p810_provider)
  end

  defp start do
    conn = get(build_conn(), "/start/demo-b?locale=en")
    assert redirected_to(conn) == "/login?locale=en"
    conn
  end

  defp login(conn, email, password),
    do: post(conn, "/login", %{email: email, password: password, locale: "en"})

  defp intents(email),
    do: count("SELECT count(*) FROM message_intents WHERE destination = $1", [email])

  defp count(sql, params), do: P805.scalar(sql, params)

  defp accounts(email) do
    require Ash.Query

    Identity.Account
    |> Ash.Query.filter(email == ^email)
    |> Ash.read!(domain: Identity, authorize?: false)
  end

  defp registration_params(request) do
    %{
      "operation_id" => request.operation_id,
      "first_name" => request.first_name,
      "surname" => request.surname,
      "email" => request.email,
      "password" => request.password,
      "preferred_language" => "en",
      "confirmed_age_18" => "true",
      "terms_accepted" => "true",
      "privacy_accepted" => "true"
    }
  end
end
