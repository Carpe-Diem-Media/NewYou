defmodule NewYouWeb.PricingTransportTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  @endpoint NewYouWeb.Endpoint

  test "a request without an identity session cannot mount the workspace" do
    response = get(build_conn(), "/operations/pricing")
    assert redirected_to(response) == "/login/magic"
    refute response.resp_body =~ "pricing-draft"
  end

  test "authenticated HTTP mount keeps the operator bearer out of telemetry and signed HTML" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      credentials = NewYou.PricingFixtures.operator()
      parent = self()
      ref = make_ref()

      :ok =
        :telemetry.attach(
          ref,
          [:phoenix, :live_view, :mount, :start],
          &__MODULE__.observe/4,
          {parent, credentials.token}
        )

      try do
        response =
          build_conn()
          |> init_test_session(%{
            identity_session_id: credentials.session_id,
            identity_locale: "en",
            identity_token: credentials.token
          })
          |> get("/operations/pricing")

        assert response.status == 200
        assert response.resp_body =~ "data-phx-session"
        assert response.resp_body =~ "pricing-draft"
        assert not String.contains?(response.resp_body, credentials.token)
        assert_receive {:mount_leaked, false}
        refute Map.has_key?(response.private, :plug_session)
      after
        :telemetry.detach(ref)
      end
    end)
  end

  def observe(_, _, metadata, {parent, token}) do
    send(
      parent,
      {:mount_leaked, :binary.match(:erlang.term_to_binary(metadata), token) != :nomatch}
    )
  end
end
