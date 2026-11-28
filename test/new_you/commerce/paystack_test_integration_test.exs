defmodule NewYou.Commerce.PaystackTestIntegrationTest do
  use ExUnit.Case, async: false

  alias NewYou.Commerce.PaystackTestIntegration

  @attempt "1179dc31-72bc-4f01-a2cd-78f59ccd45ac"
  @credential "rk_test_restricted_canary"
  @email "private-customer-canary@example.test"
  @key :binary.copy(<<119>>, 32)
  @enabled "NEW_YOU_PAYSTACK_TEST_ENABLED"
  @approved "NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID"
  @restricted "NEW_YOU_PAYSTACK_TEST_RESTRICTED_KEY"
  @email_setting "NEW_YOU_PAYSTACK_TEST_EMAIL"
  @capability "NEW_YOU_PAYSTACK_TEST_CAPABILITY_KEY"

  setup do
    valid = %{
      @enabled => "true",
      @approved => @attempt,
      @restricted => @credential,
      @email_setting => @email,
      @capability => Base.encode64(@key)
    }

    prior = Map.new(valid, fn {key, _} -> {key, System.get_env(key)} end)
    previous_config = Application.fetch_env(:new_you, :paystack_test_checkout)
    Application.delete_env(:new_you, :paystack_test_checkout)
    System.put_env(valid)

    on_exit(fn ->
      for {key, value} <- prior, do: restore(key, value)

      case previous_config do
        {:ok, settings} -> Application.put_env(:new_you, :paystack_test_checkout, settings)
        :error -> Application.delete_env(:new_you, :paystack_test_checkout)
      end
    end)

    :ok
  end

  test "enabled external runtime settings are rejected in TEST" do
    assert {:error, :checkout_unavailable} = PaystackTestIntegration.settings(@attempt)

    Application.put_env(:new_you, :paystack_test_checkout, %{listener: :paystack})
    assert {:error, :checkout_unavailable} = PaystackTestIntegration.settings(@attempt)
  end

  test "a fixture listener and explicit provider activation cannot share configuration" do
    Application.put_env(:new_you, :paystack_test_checkout, %{
      attempt_id: @attempt,
      restricted_key: @credential,
      email: @email,
      capability_key: @key,
      listener: %{port: 1, certificate: <<0>>}
    })

    assert {:error, :checkout_unavailable} = PaystackTestIntegration.settings(@attempt)

    System.delete_env(@enabled)
    assert {:ok, %{listener: %{port: 1}}} = PaystackTestIntegration.settings(@attempt)
  end

  defp restore(key, nil), do: System.delete_env(key)
  defp restore(key, value), do: System.put_env(key, value)
end
