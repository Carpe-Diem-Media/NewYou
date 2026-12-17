defmodule NewYou.Identity.PublicNavigationTest do
  use ExUnit.Case, async: false

  alias NewYou.Identity
  alias NewYou.Identity.{Account, Session, Token}
  alias NewYou.Proof.P805
  alias NewYou.Repo

  test "status and preference use current credentials without changing the session" do
    P805.with_fixture(fn ->
      request = P805.request(%{email: "nav-#{Ecto.UUID.generate()}@example.test"})
      assert {:ok, registration} = Identity.register(request)
      assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
      assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
      before_session = Ash.get!(Session, credentials.session_id, authorize?: false)

      assert :public = Identity.public_navigation_status(%{session_id: nil, token: nil})
      assert :unavailable = Identity.public_navigation_status(%{session_id: nil, token: "bad"})

      assert {:ok, %{preferred_language: initial}} =
               Identity.public_navigation_status(credentials)

      language = if initial == :en, do: "af", else: "en"
      assert {:ok, selected} = Identity.update_preferred_language(credentials, language)
      assert selected == String.to_existing_atom(language)

      assert {:ok, %{preferred_language: ^selected}} =
               Identity.public_navigation_status(credentials)

      assert Ash.get!(Account, before_session.account_id, authorize?: false).preferred_language ==
               selected

      assert {:error, :authentication_unavailable} =
               Identity.update_preferred_language(credentials, "xx")

      assert Ash.get!(Session, credentials.session_id, authorize?: false) == before_session
    end)
  end

  test "expired, revoked and mismatched credentials cannot read or update preference" do
    P805.with_fixture(fn ->
      make_credentials = fn ->
        request = P805.request(%{email: "nav-#{Ecto.UUID.generate()}@example.test"})
        assert {:ok, registration} = Identity.register(request)
        assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)

        assert {:ok, credentials} =
                 Identity.authenticate_password(request.email, request.password)

        credentials
      end

      credentials = make_credentials.()
      other = make_credentials.()
      mismatched = %{credentials | token: other.token}
      assert :unavailable = Identity.public_navigation_status(mismatched)

      assert {:error, :authentication_unavailable} =
               Identity.update_preferred_language(mismatched, "af")

      session = Ash.get!(Session, credentials.session_id, authorize?: false)

      Repo.query!(
        "UPDATE sessions SET idle_expires_at = now() - interval '1 minute' WHERE id = $1",
        [Ecto.UUID.dump!(session.id)]
      )

      expired = Ash.get!(Session, session.id, authorize?: false)
      assert :unavailable = Identity.public_navigation_status(credentials)

      assert {:error, :authentication_unavailable} =
               Identity.update_preferred_language(credentials, "af")

      assert Ash.get!(Session, session.id, authorize?: false) == expired

      other_session = Ash.get!(Session, other.session_id, authorize?: false)
      token = Ash.get!(Token, other_session.token_jti, authorize?: false)
      assert {:ok, _} = Ash.update(token, %{}, action: :revoke_authentication, authorize?: false)
      assert :unavailable = Identity.public_navigation_status(other)

      assert {:error, :authentication_unavailable} =
               Identity.update_preferred_language(other, "af")
    end)
  end
end
