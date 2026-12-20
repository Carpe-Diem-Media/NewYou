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
  end
end
