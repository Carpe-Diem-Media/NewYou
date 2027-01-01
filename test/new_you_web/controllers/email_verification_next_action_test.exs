defmodule NewYouWeb.EmailVerificationNextActionTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.Identity
  alias NewYou.Proof.{P805, VerificationScannerCases}
  alias NewYouWeb.{CopyRegistry, DevelopmentEntry, SignInCopy, VerificationCopy}

  @endpoint NewYouWeb.Endpoint
  @locales [{"en", :en, "Log in"}, {"af", :af, "Meld aan"}]

  test "successful verification offers only the eligible localized sign-in entry" do
    for {locale, language, label} <- @locales do
      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        Application.put_env(:new_you, :p8_08_browser_development_fixtures, false)
        assert DevelopmentEntry.enabled?()
        assert SignInCopy.available?()

        {:ok, registration} = Identity.register(P805.request(%{preferred_language: language}))
        confirmed = submit_confirmation(registration, locale)
        assert_result(confirmed, locale, :verified)
        assert VerificationScannerCases.account(registration).email_verified?

        href = "/login?locale=#{locale}"
        assert navigation(document(confirmed, locale)) == [{href, label}]

        sign_in = confirmed |> recycle() |> get(href)
        sign_in_doc = document(sign_in, locale)
        assert text(sign_in_doc, "h1") == SignInCopy.text!("identity.login.title", locale)

        assert Enum.count(LazyHTML.query(sign_in_doc, ~s(form#password-login[action="/login"]))) ==
                 1

        assert :ok = VerificationScannerCases.no_login(sign_in)

        replay = submit_confirmation(registration, locale)
        assert_result(replay, locale, :unavailable)
        assert_registration_fallback(replay, locale)
        assert VerificationScannerCases.account(registration).email_verified?
      end)
    end
  end

  test "fixture-only sign-in does not displace the existing registration fallback" do
    for {locale, language, _label} <- @locales do
      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, false)
        refute DevelopmentEntry.enabled?()

        fixture_sign_in = get(build_conn(), "/login?locale=#{locale}")

        assert Enum.count(
                 LazyHTML.query(document(fixture_sign_in, locale), "form#password-login")
               ) ==
                 1

        {:ok, registration} = Identity.register(P805.request(%{preferred_language: language}))
        confirmed = submit_confirmation(registration, locale)
        assert_result(confirmed, locale, :verified)
        assert_registration_fallback(confirmed, locale)
        assert VerificationScannerCases.account(registration).email_verified?
      end)
    end
  end

  defp submit_confirmation(registration, locale) do
    params = %{"proof" => registration.verification_proof, "locale" => locale}
    initial = get(build_conn(), "/verification/confirm?" <> URI.encode_query(params))
    doc = document(initial, locale)
    assert navigation(doc) == []

    form =
      LazyHTML.query(
        doc,
        ~s(form#email-confirmation[action="/verification/confirm"][method="post"])
      )

    assert Enum.count(form) == 1

    [csrf] =
      form
      |> LazyHTML.query(~s(input[name="_csrf_token"]))
      |> LazyHTML.attribute("value")

    initial
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post("/verification/confirm", Map.put(params, "_csrf_token", csrf))
  end

  defp assert_result(conn, locale, state) do
    doc = document(conn, locale)

    assert text(doc, "h1") ==
             VerificationCopy.text!("identity.verification.result.#{state}.title", locale)

    assert text(doc, "p[role=status]") ==
             VerificationCopy.text!("identity.verification.result.#{state}.body", locale)

    assert Enum.empty?(LazyHTML.query(doc, "main form, main input"))
    assert :ok = VerificationScannerCases.no_login(conn)
  end

  defp assert_registration_fallback(conn, locale) do
    label =
      CopyRegistry.text!("identity.registration.title", locale, %{
        "platform_name" => NewYou.platform_name()
      })

    assert navigation(document(conn, locale)) == [{"/register?locale=#{locale}", label}]
  end

  defp document(conn, locale) do
    doc = conn |> html_response(200) |> LazyHTML.from_document()
    assert LazyHTML.attribute(LazyHTML.query(doc, "html"), "lang") == [locale]
    doc
  end

  defp navigation(doc) do
    doc
    |> LazyHTML.query("main a[href]")
    |> Enum.map(fn link ->
      [href] = LazyHTML.attribute(link, "href")
      {href, String.trim(LazyHTML.text(link))}
    end)
  end

  defp text(doc, selector) do
    doc |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end
end
