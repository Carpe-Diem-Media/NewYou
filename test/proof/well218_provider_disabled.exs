alias NewYou.Commerce.{HostedCheckout, PaystackCheckout, PaystackTestIntegration}

scope = %{provider: :paystack, integration: :voelgoedwinkel, environment: :test, channel: :card}
fixture_scope = %{scope | integration: :local_fixture}
attempt = "1179dc31-72bc-4f01-a2cd-78f59ccd45ac"

fixture = %{
  attempt_id: attempt,
  listener: %{port: 1, certificate: <<0>>},
  restricted_key: "rk_test_fixture_canary",
  email: "fixture@example.test",
  capability_key: :binary.copy(<<251>>, 32)
}

Application.put_env(:new_you, :paystack_test_checkout, fixture)

System.put_env(%{
  "NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID" => attempt,
  "NEW_YOU_PAYSTACK_TEST_RESTRICTED_KEY" => "rk_test_runtime_canary",
  "NEW_YOU_PAYSTACK_TEST_EMAIL" => "runtime@example.test",
  "NEW_YOU_PAYSTACK_TEST_CAPABILITY_KEY" => Base.encode64(:binary.copy(<<81>>, 32))
})

true = Code.ensure_loaded?(PaystackCheckout)
true = Code.ensure_loaded?(PaystackTestIntegration)
false = function_exported?(PaystackCheckout, :build, 3)
false = function_exported?(PaystackCheckout, :build_provider, 3)
false = function_exported?(PaystackCheckout, :build_verify, 2)
{:error, :provider_disabled} = HostedCheckout.initialize(%{}, %{}, fixture_scope, 1)
nil = Process.whereis(NewYou.Repo)

case Mix.env() do
  :dev ->
    System.delete_env("NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE")
    System.delete_env("NEW_YOU_PAYSTACK_TEST_ENABLED")
    {:error, :checkout_unavailable} = PaystackTestIntegration.settings(attempt)
    System.put_env("NEW_YOU_PAYSTACK_TEST_ENABLED", "true")
    {:ok, %{listener: :paystack} = settings} = PaystackTestIntegration.settings(attempt)
    {:error, :checkout_unavailable} = PaystackTestIntegration.settings(Ecto.UUID.generate())
    operation = Ecto.UUID.generate()
    {:error, :checkout_unavailable} = HostedCheckout.initialize_excess(attempt, operation)

    System.put_env(
      "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE",
      attempt <> ":" <> operation
    )

    {:ok, %{listener: :paystack, attempt_id: ^operation}} =
      PaystackTestIntegration.excess_initialize_settings(attempt, operation)

    {:error, :checkout_unavailable} =
      HostedCheckout.initialize_excess(Ecto.UUID.generate(), operation)

    System.delete_env("NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE")

    for value <- [attempt, settings.restricted_key, settings.email, settings.capability_key] do
      false = String.contains?(inspect(settings), value)
    end

    for {suffix, invalid} <- [
          {"ENABLED", "false"},
          {"APPROVED_ATTEMPT_ID", nil},
          {"RESTRICTED_KEY", nil},
          {"RESTRICTED_KEY", "rk_live_canary"},
          {"RESTRICTED_KEY", "sk_test_unrestricted_canary"},
          {"RESTRICTED_KEY", "rk_test_x y"},
          {"EMAIL", nil},
          {"EMAIL", "invalid\nemail"},
          {"EMAIL", "email@."},
          {"EMAIL", "noncanonical@example.TEST"},
          {"CAPABILITY_KEY", nil},
          {"CAPABILITY_KEY", "invalid*base64"},
          {"CAPABILITY_KEY", Base.encode64(<<0>>)}
        ] do
      name = "NEW_YOU_PAYSTACK_TEST_" <> suffix
      previous = System.fetch_env!(name)
      if is_nil(invalid), do: System.delete_env(name), else: System.put_env(name, invalid)
      {:error, :checkout_unavailable} = PaystackTestIntegration.settings(attempt)
      System.put_env(name, previous)
    end

    false = Code.ensure_loaded?(NewYouWeb.FixtureWebhook)
    false = Code.ensure_loaded?(NewYou.Commerce.Workers.VerifyFixtureReference)
    nil = Ash.Resource.Info.action(NewYou.Commerce.HostedDispatch, :verify_fixture_reference)

    [
      %{
        name: :verify_paystack_test_reference,
        worker: NewYou.Commerce.Workers.VerifyPaystackTestReference
      }
    ] =
      AshOban.Info.oban_triggers_and_scheduled_actions(NewYou.Commerce.HostedDispatch)

    [
      %{
        name: :process_paystack_test_receipt,
        worker: NewYou.Commerce.Workers.ProcessPaystackTestReceipt
      }
    ] =
      AshOban.Info.oban_triggers_and_scheduled_actions(NewYou.Commerce.HostedPaymentReceipt)

    true = Code.ensure_loaded?(NewYouWeb.PaystackTestWebhook)

    flag = "NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED"
    System.delete_env(flag)
    {:error, :unavailable} = NewYou.Commerce.HostedPaymentEvidence.verify_due(attempt)
    :error = PaystackTestIntegration.webhook_settings()
    System.put_env(flag, "true")
    {:error, :unavailable} = NewYou.Commerce.HostedPaymentEvidence.verify_due("fixture-only")
    System.delete_env(flag)

    {:ok, {HostedCheckout, [imports: imports]}} =
      :beam_lib.chunks(:code.which(HostedCheckout), [:imports])

    false = Enum.any?(imports, fn {module, _, _} -> module == Ecto.Adapters.SQL.Sandbox end)
    {:error, :checkout_unavailable} = HostedCheckout.prepare(%{}, %{}, scope)

    approval_key = "NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL"
    System.delete_env(approval_key)
    {:error, :purchase_unavailable} = NewYou.LocalConfig.paystack_development_plan()

    approval = %{
      "payer_id" => attempt,
      "operation_id" => Ecto.UUID.generate(),
      "offer_id" => Ecto.UUID.generate(),
      "approval_id" => Ecto.UUID.generate(),
      "disclosure_en_id" => Ecto.UUID.generate(),
      "disclosure_af_id" => Ecto.UUID.generate()
    }

    System.put_env(approval_key, Jason.encode!(approval))
    {:ok, ^approval} = NewYou.LocalConfig.paystack_development_plan()
    {:error, :purchase_unavailable} = NewYou.Commerce.PaystackDevelopmentSource.authorize(%{})

  :prod ->
    System.put_env("NEW_YOU_PAYSTACK_TEST_ENABLED", "true")
    System.put_env("NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED", "true")
    # AshAuthentication uses Req. Prove the compiled Commerce modules have no
    # provider HTTP imports even when the HTTP libraries are installed.
    for module <- [HostedCheckout, PaystackCheckout, NewYou.Commerce.HostedPaymentEvidence] do
      {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(:code.which(module), [:imports])

      false =
        Enum.any?(imports, fn {imported, _, _} ->
          [namespace | _] = String.split(inspect(imported), ".", parts: 2)
          namespace in ["Req", "Finch", "Mint"]
        end)
    end

    false = Code.ensure_loaded?(NewYou.Commerce.PaystackRefundDispatch)
    false = function_exported?(PaystackCheckout, :verify_paystack_test, 3)
    false = function_exported?(PaystackCheckout, :transport_options, 2)
    true = Code.ensure_loaded?(NewYou.Commerce.PaystackResponse)
    true = Code.ensure_loaded?(NewYou.Commerce.PaystackPaymentObservation)
    false = function_exported?(NewYou.Commerce.PaystackResponse, :initialize_failure, 2)
    false = function_exported?(NewYou.Commerce.PaystackPaymentObservation, :verify_retry_delay, 2)
    false = function_exported?(PaystackTestIntegration, :settings, 1)
    {:error, :provider_disabled} = HostedCheckout.prepare(%{}, %{}, scope)
    {:error, :provider_disabled} = HostedCheckout.initialize(%{}, %{}, scope)
    {:error, :provider_disabled} = HostedCheckout.initialize_excess(attempt, attempt)
    false = function_exported?(PaystackTestIntegration, :excess_initialize_settings, 2)
    {:error, :provider_disabled} = HostedCheckout.recover(%{}, %{}, scope)
    false = Code.ensure_loaded?(NewYouWeb.PaystackTestWebhook)
    false = Code.ensure_loaded?(NewYou.Commerce.Workers.VerifyPaystackTestReference)
    false = Code.ensure_loaded?(NewYou.Commerce.Workers.ProcessPaystackTestReceipt)
    true = Code.ensure_loaded?(NewYou.Commerce.PaymentRecoveryMetrics)
    false = function_exported?(NewYou.Commerce.PaymentRecoveryMetrics, :publish, 0)
    [] = AshOban.Info.oban_triggers_and_scheduled_actions(NewYou.Commerce.HostedDispatch)
    [] = AshOban.Info.oban_triggers_and_scheduled_actions(NewYou.Commerce.HostedPaymentReceipt)

    {:error, :provider_disabled} =
      NewYou.Commerce.HostedPaymentEvidence.verify_due("fixture-only")

    false = function_exported?(NewYou.Commerce.HostedPaymentEvidence, :verify_excess, 2)
    false = function_exported?(NewYou.Commerce.HostedPaymentEvidence, :verify_excess, 3)
    {:error, :unavailable} = NewYou.Commerce.apply_hosted_payment_evidence("fixture-only")
end

IO.puts("WELL-190 checkout build boundary passed for #{Mix.env()}")

# The E1b-F fixture remains unavailable in both non-TEST builds.
false = Code.ensure_loaded?(NewYouWeb.FixtureWebhook)
false = Code.ensure_loaded?(NewYou.Identity.SyntheticPurchaseParties)
false = Code.ensure_loaded?(NewYou.Proof.PlanPaymentObservation)
false = Code.ensure_loaded?(NewYou.Commerce.Workers.VerifyFixtureReference)
false = Code.ensure_loaded?(NewYou.Commerce.Workers.ProcessFixtureReceipt)

IO.puts("WELL-219 fixture ingress, Verify and settlement exclusion passed for #{Mix.env()}")

if Mix.env() == :prod do
  false = Code.ensure_loaded?(NewYou.Commerce.PaystackListCompatibility)
  false = Code.ensure_loaded?(NewYou.Commerce.PaystackListRow)
  false = Code.ensure_loaded?(NewYou.Commerce.PaystackListPage)
end
