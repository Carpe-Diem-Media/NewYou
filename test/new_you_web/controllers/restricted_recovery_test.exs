defmodule NewYouWeb.RestrictedRecoveryTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.Identity
  alias NewYou.Proof.P805
  require Ash.Query

  @endpoint NewYouWeb.Endpoint
  @replacement "restricted recovery replacement credential"

  setup do
    flags = [
      :restricted_account_entries,
      :fp001_development_entry,
      :p8_08_browser_development_fixtures,
      :p8_15_browser_development_fixtures
    ]

    previous = Map.new(flags, &{&1, Application.fetch_env(:new_you, &1)})
    Application.put_env(:new_you, :restricted_account_entries, ["nuwe-jy", "demo-b"])
    Application.put_env(:new_you, :fp001_development_entry, true)
    Application.put_env(:new_you, :p8_08_browser_development_fixtures, true)
    Application.put_env(:new_you, :p8_15_browser_development_fixtures, false)

    on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end)
  end

  test "recovery clears credentials, requires a fresh login and rechecks revoked sessions" do
    P805.with_credential_fixture(fn ->
      request = registered_account()

      prior =
        login(
          recycle(get(build_conn(), "/start/nuwe-jy?locale=af")),
          request.email,
          request.password
        )

      assert get(recycle(prior), "/entry/nuwe-jy?locale=af").status == 200

      {confirmation, proof} = begin_recovery(prior, request.email)
      credential = confirm(confirmation, proof)
      assert credential.resp_body =~ ~s(autocomplete="new-password")
      completion_id = field(credential, "operation_id")
      P805.track_operation(completion_id)

      completed =
        submit(credential, "/recovery/complete", %{
          proof: proof,
          locale: "af",
          operation_id: completion_id,
          password: @replacement
        })

      assert completed.status == 200
      refute get_session(completed, :identity_session_id)
      refute get_session(completed, :identity_token)
      assert get_session(completed, :restricted_locale) == "af"
      assert get_session(completed, :restricted_entry) == "nuwe-jy"
      assert get(recycle(completed), "/entry/nuwe-jy?locale=af").status == 401
      assert get(recycle(prior), "/entry/nuwe-jy?locale=af").status == 401

      login_page = get(recycle(completed), link(completed, "/login"))

      first =
        submit(login_page, "/login", %{email: request.email, password: @replacement, locale: "af"})

      assert redirected_to(first) == "/entry/nuwe-jy?locale=af"
      first_entry = get(recycle(first), redirected_to(first))
      assert first_entry.status == 200
      assert first_entry.resp_body =~ ~r/<h1[^>]*>\s*Nuwe Jy\s*<\/h1>/

      second_start = get(build_conn(), "/start/nuwe-jy?locale=af")
      assert redirected_to(second_start) == "/login?locale=af"
      second_page = get(recycle(second_start), redirected_to(second_start))

      second =
        submit(second_page, "/login", %{
          email: request.email,
          password: @replacement,
          locale: "af"
        })

      assert redirected_to(second) == "/entry/nuwe-jy?locale=af"
      assert get(recycle(second), redirected_to(second)).status == 200

      actor = %{
        session_id: get_session(second, :identity_session_id),
        token: get_session(second, :identity_token)
      }

      target = get_session(first, :identity_session_id)
      assert {:ok, :revoked} = Identity.revoke_other_session(actor, target)
      assert {:ok, :already_ended} = Identity.revoke_other_session(actor, target)
      assert get(recycle(first), "/entry/nuwe-jy?locale=af").status == 401
      assert get(recycle(first), "/entry/nuwe-jy?locale=af").status == 401
      assert get(recycle(second), "/entry/nuwe-jy?locale=af").status == 200

      replay = confirm(confirmation, proof)
      refute replay.resp_body =~ ~s(autocomplete="new-password")
      assert get(recycle(replay), "/entry/nuwe-jy?locale=af").status == 401
    end)
  end

  test "withdrawal during recovery denies completion and sign-in before mutation" do
    P805.with_credential_fixture(fn ->
      request = registered_account()
      {confirmation, proof} = begin_recovery(build_conn(), request.email)
      credential = confirm(confirmation, proof)
      assert credential.resp_body =~ ~s(autocomplete="new-password")
      completion_id = field(credential, "operation_id")
      P805.track_operation(completion_id)
      Application.put_env(:new_you, :restricted_account_entries, [])

      completed =
        submit(credential, "/recovery/complete", %{
          proof: proof,
          locale: "af",
          operation_id: completion_id,
          password: @replacement
        })

      assert completed.status == 404

      assert post(recycle(credential), "/login", %{
               email: request.email,
               password: @replacement,
               locale: "af"
             }).status == 404

      assert {:ok, _} = Identity.sign_in_with_password(request.email, request.password)
      assert get(recycle(credential), "/login?locale=af").status == 404
      assert get(recycle(credential), "/entry/nuwe-jy?locale=af").status == 404
      assert get(build_conn(), "/start/nuwe-jy?locale=af").status == 404
    end)
  end

  test "cancelled recovery cannot open the restricted destination" do
    P805.with_credential_fixture(fn ->
      request = registered_account()
      {confirmation, proof} = begin_recovery(build_conn(), request.email)
      operation = Ecto.UUID.generate()
      P805.track_operation(operation)

      assert submit(confirmation, "/recovery/cancel", %{
               proof: proof,
               locale: "af",
               operation_id: operation
             }).status == 204

      denied = confirm(confirmation, proof)
      refute denied.resp_body =~ ~s(autocomplete="new-password")
      assert get(recycle(denied), "/entry/nuwe-jy?locale=af").status == 401
    end)
  end

  test "a deliberate language switch preserves the case language until fresh sign-in" do
    P805.with_credential_fixture(fn ->
      request = registered_account()

      prior =
        login(
          recycle(get(build_conn(), "/start/nuwe-jy?locale=af")),
          request.email,
          request.password
        )

      {confirmation, proof} = begin_recovery(prior, request.email, "en")
      assert field(confirmation, "locale") == "af"
      assert confirmation.resp_body =~ ~s(lang="af")

      wrong =
        submit(confirmation, "/recovery/confirm", %{
          operation_id: field(confirmation, "operation_id"),
          proof: proof,
          locale: "en"
        })

      assert wrong.status == 200
      assert link(wrong, "/recovery") == "/recovery?locale=en"
      refute wrong.resp_body =~ ~s(autocomplete="new-password")
      assert get(recycle(wrong), "/entry/nuwe-jy?locale=en").status == 401

      credential = confirm(confirmation, field(confirmation, "proof"))
      assert field(credential, "locale") == "af"
      assert credential.resp_body =~ ~s(autocomplete="new-password")
      operation = field(credential, "operation_id")
      P805.track_operation(operation)

      completed =
        submit(credential, "/recovery/complete", %{
          operation_id: operation,
          proof: field(credential, "proof"),
          locale: field(credential, "locale"),
          password: @replacement
        })

      assert completed.status == 200
      refute get_session(completed, :identity_session_id)
      refute get_session(completed, :identity_token)
      assert get_session(completed, :restricted_locale) == "en"
      assert link(completed, "/login") == "/login?locale=en"
      login_page = get(recycle(completed), link(completed, "/login"))
      assert field(login_page, "locale") == "en"

      signed =
        submit(login_page, "/login", %{email: request.email, password: @replacement, locale: "en"})

      assert redirected_to(signed) == "/entry/nuwe-jy?locale=en"
      entry = get(recycle(signed), redirected_to(signed))
      assert entry.status == 200
      assert entry.resp_body =~ ~s(lang="en")
      assert entry.resp_body =~ "Nuwe Jy"
    end)
  end

  test "nil configuration leaves ordinary sign-in unchanged" do
    P805.with_credential_fixture(fn ->
      Application.delete_env(:new_you, :restricted_account_entries)
      request = registered_account()
      signed_in = login(build_conn(), request.email, request.password)
      assert redirected_to(signed_in) == "/session/protected"
      assert get(recycle(signed_in), "/session/protected").status == 200
    end)
  end

  defp registered_account do
    request = P805.request(%{preferred_language: :af})
    assert {:ok, registration} = Identity.register(request)
    assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    request
  end

  defp begin_recovery(conn, email, switch_to \\ nil) do
    start = get(recycle(conn), "/start/nuwe-jy?locale=af")
    assert redirected_to(start) == "/login?locale=af"
    login_page = get(recycle(start), redirected_to(start))
    recovery = get(recycle(login_page), link(login_page, "/recovery"))
    operation = field(recovery, "operation_id")
    P805.track_operation(operation)

    assert submit(recovery, "/recovery", %{email: email, locale: "af", operation_id: operation}).status ==
             200

    intent =
      NewYou.Communications.MessageIntent
      |> Ash.Query.filter(source_operation_id == ^operation and role == :account_recovery)
      |> Ash.read_one!(authorize?: false)

    assert {:ok, {:ok, proof}} =
             Ash.transact(Identity.Account, fn ->
               Identity.recovery_delivery(intent.source_reference, email, "af")
             end)

    browser =
      if switch_to, do: get(recycle(recovery), "/login?locale=#{switch_to}"), else: recovery

    confirmation =
      get(recycle(browser), "/recovery/confirm?locale=af&proof=" <> URI.encode_www_form(proof))

    {confirmation, proof}
  end

  defp confirm(page, proof) do
    operation = field(page, "operation_id")
    P805.track_operation(operation)

    submit(page, "/recovery/confirm", %{
      proof: proof,
      locale: field(page, "locale"),
      operation_id: operation
    })
  end

  defp login(conn, email, password) do
    post(conn, "/login", %{email: email, password: password, locale: "af"})
  end

  defp submit(page, action, fields) do
    page
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post(action, Map.put(fields, :_csrf_token, field(page, "_csrf_token")))
  end

  defp field(page, name) do
    [_, value] = Regex.run(~r/name="#{name}"[^>]*value="([^"]+)"/, page.resp_body)
    value
  end

  defp link(page, prefix) do
    page.resp_body
    |> LazyHTML.from_document()
    |> LazyHTML.query(~s(a[href^="#{prefix}"]))
    |> LazyHTML.attribute("href")
    |> List.first()
    |> then(fn href ->
      assert is_binary(href)
      href
    end)
  end
end
