if System.get_env("WELL326_BROWSER_PROOF") == "1" do
  defmodule NewYouWeb.DeclaredProfileBrowserTest do
    use ExUnit.Case, async: false
    alias NewYou.{Identity, Temperament}
    alias NewYou.Commerce.PaidFixtureBundle
    alias NewYou.Proof.{P805, P805Browser, DeclarationFixtures}
    alias NewYou.Privacy.SyntheticSuppression

    @tag timeout: 120_000
    test "AC043/072 real signed-in journey with language change and no browser persistence" do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        request = P805.request()
        {:ok, registration} = Identity.register(request)
        {:ok, :verified} = Identity.verify_email(registration.verification_proof)
        {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
        :ok = SyntheticSuppression.register(credentials)
        party = %{account_id: registration.account_id, credentials: credentials}
        {:ok, _} = NewYou.Commerce.OfferFixtures.set_credit(party, :none)
        source = PaidFixtureBundle.grant_unrelated_plan!(party)
        DeclarationFixtures.allow(party)
        before = DeclarationFixtures.rights(party)

        {:ok, server} =
          Bandit.start_link(
            plug: {P805Browser.Endpoint, {self(), make_ref()}},
            ip: {127, 0, 0, 1},
            port: 0
          )

        try do
          {:ok, {_, port}} = ThousandIsland.listener_info(server)

          input = %{
            origin: "http://127.0.0.1:#{port}",
            email: request.email,
            password: request.password
          }

          result =
            P805Browser.run_port(
              System.find_executable("node"),
              Path.expand("../../proof/well326_profile_browser.mjs", __DIR__),
              Jason.encode!(input)
            )

          assert result == %{"stage" => "passed"}

          assert {:ok, %{primary: :blue, origin: :book_derived, secondary: :green}} =
                   Temperament.selected_profile(credentials, source.purchase_id)

          assert DeclarationFixtures.rights(party) == before
        after
          Supervisor.stop(server)
        end
      end)
    end
  end
end
