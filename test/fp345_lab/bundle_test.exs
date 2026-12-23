if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule FP345Lab.BundleTest do
    use ExUnit.Case, async: false
    alias NewYou.Commerce.PaidFixtureBundle
    alias NewYou.FP004Lab.HeldRight

    test "only the actual bundle recipient can observe the held plan component" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        PaidFixtureBundle.with_paid_bundle(fn paid ->
          assert {:ok, :held} = HeldRight.observe(paid.recipient.credentials, paid.consequence)
          assert {:error, _} = HeldRight.observe(paid.payer.credentials, paid.consequence)
        end)
      end)
    end

    if System.get_env("FP345_CONTENTION") == "1" do
      test "a contended Bundle rechecks the recipient and session after releasing Identity" do
        NewYou.Proof.P805.with_credential_fixture(fn ->
          PaidFixtureBundle.with_paid_bundle(fn paid ->
            recipient = paid.recipient.account_id
            purchase = paid.accepted.purchase_id

            wait = fn credentials, finish ->
              NewYou.FP004Lab.OrderedRace.run(
                NewYou.Commerce.Purchase,
                fn -> NewYou.Commerce.locked_hosted_component_source(paid.consequence) end,
                fn -> HeldRight.observe(credentials, paid.consequence) end,
                fn {:ok, %{purchase_id: ^purchase, recipient_id: ^recipient, components: parts}} ->
                  assert :plan in parts and :assessment in parts
                  finish.()
                end
              )
            end

            check = fn -> NewYou.Identity.locked_fixture_recipient(recipient) end
            assert {{:ok, :allowed}, {:ok, :held}} = wait.(paid.recipient.credentials, check)

            assert {{:ok, :allowed}, {:error, :unavailable}} =
                     wait.(paid.payer.credentials, check)

            assert {:ok, {:error, :unavailable}} =
                     wait.(paid.recipient.credentials, fn ->
                       NewYou.Identity.revoke_session(paid.recipient.credentials)
                     end)
          end)
        end)
      end
    end
  end
end
