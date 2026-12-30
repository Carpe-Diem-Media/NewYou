defmodule NewYouWeb.Well407SignInFocusTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.Identity
  alias NewYou.Proof.P805
  alias NewYouWeb.SignInCopy

  @endpoint NewYouWeb.Endpoint

  setup do
    key = :p8_08_browser_development_fixtures
    prior = Application.fetch_env(:new_you, key)
    Application.put_env(:new_you, key, true)

    on_exit(fn ->
      case prior do
        {:ok, value} -> Application.put_env(:new_you, key, value)
        :error -> Application.delete_env(:new_you, key)
      end
    end)
  end

  test "only a sign-in error receives initial focus and keeps the regular credential order in both languages" do
    P805.with_fixture(fn ->
      input = P805.request()
      {:ok, registration} = Identity.register(input)
      {:ok, :verified} = Identity.verify_email(registration.verification_proof)

      for locale <- ~w(en af) do
        page = get(build_conn(), "/login?locale=#{locale}")
        initial = document(page, 200, locale)
        assert [] == initial |> LazyHTML.query("[autofocus]") |> LazyHTML.attribute("id")
        assert [] == initial |> LazyHTML.query("#sign-in-error") |> LazyHTML.attribute("id")
        assert_credentials(initial)

        failure =
          post(recycle(page), "/login", %{
            email: input.email,
            password: "synthetic-incorrect-password",
            locale: locale
          })

        expired = get(build_conn(), "/session/protected?locale=#{locale}")

        for {response, status, message} <- [
              {failure, 200, "identity.login.credential_failure"},
              {expired, 401, "identity.session.reauthentication_required"}
            ] do
          doc = document(response, status, locale)
          alert = LazyHTML.query(doc, ~s(#sign-in-error[autofocus][tabindex="-1"][role="alert"]))
          assert ["sign-in-error"] == LazyHTML.attribute(alert, "id")
          assert SignInCopy.text!(message, locale) == String.trim(LazyHTML.text(alert))
          assert_credentials(doc)

          assert [_, _] =
                   LazyHTML.attribute(
                     LazyHTML.query(
                       doc,
                       ~s(#password-login input[aria-describedby="sign-in-error"])
                     ),
                     "id"
                   )

          refute get_session(response, :identity_session_id)
        end
      end
    end)
  end

  defp document(response, status, locale) do
    doc = LazyHTML.from_document(html_response(response, status))
    assert [^locale] = doc |> LazyHTML.query("html") |> LazyHTML.attribute("lang")
    doc
  end

  defp assert_credentials(doc) do
    form = LazyHTML.query(doc, ~s(form#password-login[action="/login"][method="post"]))

    assert ["email", "password"] ==
             form |> LazyHTML.query("input:not([type=hidden])") |> LazyHTML.attribute("id")

    assert ["username", "current-password"] ==
             form
             |> LazyHTML.query("input:not([type=hidden])")
             |> LazyHTML.attribute("autocomplete")

    assert [] == form |> LazyHTML.query("input:not([type=hidden])") |> LazyHTML.attribute("value")
  end
end
