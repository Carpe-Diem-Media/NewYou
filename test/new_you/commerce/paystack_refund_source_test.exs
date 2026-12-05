defmodule NewYou.Commerce.PaystackRefundSourceTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Repo}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants

  alias NewYou.Commerce.{
    HostedCheckout,
    HostedCheckoutReceiver,
    HostedDispatch,
    HostedPaymentEvidence,
    HostedPaymentReceipt,
    OfferAdmission,
    PaystackCheckout,
    PaystackExcessBinding,
    PaystackRefundDispatch,
    PaystackRefundIntent,
    PaystackRefundReceipt,
    PaystackRefundRound,
    PaystackRefundSource,
    Purchase,
    VerifiedPayment
  }

  alias NewYou.Proof.P813HoldFixture

  import NewYou.Commerce.OfferFixtures
  require Ash.Query

  test "settlement commits before contradictory signed evidence" do
    exercise_refund_order(:settlement_first)
  end

  test "contradictory signed evidence commits before settlement" do
    exercise_refund_order(:receipt_first)
  end

  test "a pending dispute fences settlement and retains the processed provider observation" do
    exercise_refund_order(:dispute_first)
  end

  test "a pending refund that fails still leaves the approved refund owed" do
    exercise_refund_order(:provider_failed)
  end

  test "a needs-attention refund remains owed and cannot deliver a correction" do
    exercise_refund_order(:provider_needs_attention)
  end

  test "a provider rejection and empty lookup preserve the exact owed refund" do
    exercise_refund_order(:provider_rejected)
  end

  test "an insufficient provider balance preserves the original owed refund for Finance" do
    exercise_refund_order(:provider_insufficient_balance)
  end

  test "a verified bound second collection records and settles only its own make-whole debt" do
    exercise_refund_order(:excess_conflict_after)
  end

  test "a contradictory bound Verify fences dispatch without cancelling the excess debt" do
    exercise_refund_order(:excess_conflict_before)
  end

  test "a contradictory collection after dispatch withholds settlement and retains evidence" do
    exercise_refund_order(:excess_conflict_before_settlement)
  end

  test "a qualified Paystack failure preserves the exact excess debt and purchased right" do
    exercise_refund_order(:excess_provider_failed)
  end

  test "a crash after the committed excess claim leaves the original mutation fenced" do
    exercise_refund_order(:excess_crash_after_claim)
  end

  test "early signed provider refunds preserve bounded recovery of the bound excess debt" do
    exercise_refund_order(:excess_verify)
  end

  test "an early signed provider failure fences contradictory processed reconciliation" do
    exercise_refund_order(:excess_verify_early_failure)
  end

  test "secondary Verify retains an exact response mismatch without admitting excess money" do
    exercise_refund_order(:excess_verify_mismatch)
  end

  test "secondary Initialize consumes one committed claim and replays the retained checkout" do
    exercise_refund_order(:excess_initialize)
  end

  test "secondary Initialize stays fenced after the receiver drops the response" do
    exercise_refund_order(:excess_initialize_lost)
  end

  test "same-source partial refunds respect capacity and reversed evidence preserves other rights" do
    P813HoldFixture.with_fixture(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:bundle)
      source = qualified_plan_source(payer, recipient, :bundle)
      assert {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)

      grant_original_plan(source)

      # The independent TEST grant establishes an unconsumed right for the
      # accepted, paid component, without invoking customer delivery.
      assert {:ok, _} =
               Ash.create(
                 NewYou.Entitlements.PlanRight,
                 assessment
                 |> Map.take([:purchase_id, :payment_id, :recipient_id])
                 |> Map.put(:component, :assessment),
                 action: :grant,
                 authorize?: false
               )

      publish!(:plan)
      unrelated = qualified_plan_source(payer, verified_party())
      grant_original_plan(unrelated)

      publish!(:bundle, %{
        amount_minor: 56_900,
        plan_list_minor: 40_900,
        assessment_list_minor: 25_900
      })

      grants = correction_grants(fixture, source)
      {plan_refund, _, _} = approve_component_refund(source, grants)
      {assessment_refund, _, _} = approve_component_refund(assessment, grants)

      assert {:ok, plan} =
               PaystackRefundDispatch.reserve_approved(
                 payer.credentials,
                 source.payment_id,
                 :plan
               )

      assert_cumulative_guard(plan, assessment, assessment_refund)

      assert {:ok, credit} =
               PaystackRefundDispatch.reserve_approved(
                 payer.credentials,
                 source.payment_id,
                 :assessment
               )

      assert %{state: :owed, claim_id: nil} = plan
      assert %{state: :owed, claim_id: nil} = credit
      assert plan.amount_minor + credit.amount_minor == 54_900
      assert {plan.amount_minor, credit.amount_minor} == {34_900, 20_000}
      refute plan.reference == credit.reference

      with_partial_refund_receiver([plan, credit], fn listener, tag ->
        assert {:ok, %{state: :unresolved}} =
                 PaystackRefundDispatch.dispatch(payer.credentials, plan.id, listener)

        assert {:ok, %{state: :unresolved}} =
                 PaystackRefundDispatch.dispatch(payer.credentials, credit.id, listener)

        assert {34_900, 20_000} == {
                 Ash.get!(PaystackRefundIntent, plan.id, authorize?: false).amount_minor,
                 Ash.get!(PaystackRefundIntent, credit.id, authorize?: false).amount_minor
               }

        assert %{state: :owed} = read_obligation(plan_refund)
        assert %{state: :owed} = read_obligation(assessment_refund)
        assert_reversed_transaction(source)

        assert {:ok, %{plan: :held_unconsumed, assessment: :available_unused}} =
                 NewYou.Entitlements.fixture_purchase_rights(
                   recipient.credentials,
                   source.purchase_id
                 )

        assert {:ok, %{status: :processed, amount_minor: 34_900}} = recover(plan.id, listener)
        assert :ok = Commerce.deliver_fixture_refund(plan_refund)

        assert %{state: :processed, amount_minor: 34_900} = read_obligation(plan_refund)
        assert %{state: :owed, amount_minor: 20_000} = read_obligation(assessment_refund)

        assert {:ok, %{plan: :ended, assessment: :available_unused}} =
                 NewYou.Entitlements.fixture_purchase_rights(
                   recipient.credentials,
                   source.purchase_id
                 )

        assert_source_right(unrelated, :held_unconsumed)
        assert {:ok, %{status: :processed, amount_minor: 20_000}} = recover(credit.id, listener)
        assert :ok = Commerce.deliver_fixture_refund(assessment_refund)
        assert %{state: :processed, amount_minor: 20_000} = read_obligation(assessment_refund)
        assert_source_right(unrelated, :held_unconsumed)
        assert_partial_refund_exchanges(tag, source, [plan, credit])
      end)
    end)
  end

  defp assert_cumulative_guard(plan, assessment, assessment_refund) do
    assert {:ok, {:ok, %{id: ^assessment_refund, reference: reference}, authority}} =
             Ash.transact(Purchase, fn ->
               Commerce.FixtureRefunds.approved_paystack_refund_locked(assessment)
             end)

    attrs = Map.put(assessment, :reference, reference)
    assert {:ok, body} = PaystackCheckout.refund_request_body(attrs)

    attrs =
      Map.merge(attrs, %{
        authority_digest: authority,
        request_digest: :crypto.hash(:sha256, body)
      })

    plan_id = Ecto.UUID.dump!(plan.id)

    # Legitimate immutable allocations sum exactly to principal. Inject one
    # excess minor unit into the existing reservation only inside this rollback.
    probe =
      Repo.transact(fn ->
        assert %{num_rows: 1} =
                 Repo.query!(
                   "UPDATE commerce_paystack_refund_intents SET amount_minor = amount_minor + 1 WHERE id = $1",
                   [plan_id]
                 )

        case record(attrs) do
          {:error, _} = error -> error
          {:ok, _} -> {:error, :unexpectedly_admitted}
        end
      end)

    assert {:error, %Ash.Changeset{errors: errors}} = probe

    assert Enum.any?(errors, &match?(%Ash.Error.Changes.InvalidAttribute{field: :allocation}, &1))

    assert %{amount_minor: amount, reference: reference, claim_id: nil} =
             Ash.get!(PaystackRefundIntent, plan.id, authorize?: false)

    assert {amount, reference} == {plan.amount_minor, plan.reference}
  end

  defp assert_reversed_transaction(source) do
    payment = Ash.get!(VerifiedPayment, source.payment_id, authorize?: false)
    original = Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)

    response = %{
      "id" => source.transaction_id,
      "reference" => original.reference,
      "amount" => original.amount_minor,
      "currency" => original.currency,
      "status" => "reversed",
      "domain" => "test",
      "channel" => "card"
    }

    assert %{outcome: :unknown, transaction_id: transaction_id} =
             observation = Commerce.PaystackPaymentObservation.normalize(response)

    assert transaction_id == source.transaction_id

    receipt =
      Ash.create!(
        HostedPaymentReceipt,
        observation
        |> Map.take([:reference, :transaction_id, :amount_minor, :currency, :outcome])
        |> Map.merge(%{
          source: :verify,
          requested_reference: original.reference,
          integration: :local_fixture,
          digest: :crypto.hash(:sha256, Jason.encode!(response))
        }),
        action: :receive_evidence,
        authorize?: false
      )

    assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

    assert %{state: :quarantined, classification: :unknown} =
             Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

    assert Ash.get!(VerifiedPayment, payment.id, authorize?: false) == payment
    assert Ash.get!(HostedPaymentReceipt, original.id, authorize?: false) == original
  end

  defp with_partial_refund_receiver(intents, run) do
    accepted = start_supervised!({Agent, fn -> [] end}, id: :partial_refunds)

    refund_data =
      Map.new(intents, fn intent ->
        {intent.reference,
         %{
           "id" => large_provider_id(),
           "reference" => intent.reference,
           "transaction" => %{"id" => intent.transaction_id},
           "amount" => intent.amount_minor,
           "currency" => "ZAR",
           "domain" => "test",
           "status" => "processed"
         }}
      end)

    reply = fn
      %{method: "POST"} = conn, %{"reference" => ref} ->
        Agent.update(accepted, &[Map.fetch!(refund_data, ref) | &1])
        HostedCheckoutReceiver.json(conn, 200, %{status: true})

      %{path_info: ["refund"]} = conn, _ ->
        query = URI.decode_query(conn.query_string)

        rows =
          Agent.get(accepted, &Enum.flat_map(&1, fn row -> list_accepted_refund(query, row) end))

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: rows,
          meta: %{page: 1, perPage: 10, total: length(rows), pageCount: 1}
        })

      %{path_info: ["refund", id]} = conn, _ ->
        row = Agent.get(accepted, &Enum.find(&1, fn row -> row["id"] == id end))
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: row})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, run)
  end

  defp assert_partial_refund_exchanges(tag, source, intents) do
    for intent <- intents do
      assert_receive {^tag, "POST", "/refund", _, body}

      assert body == %{
               "transaction" => source.transaction_id,
               "reference" => intent.reference,
               "amount" => intent.amount_minor,
               "currency" => "ZAR"
             }

      assert_receive {^tag, "GET", "/refund", _, _}
      assert_receive {^tag, "GET", "/refund", _, _}
      assert_receive {^tag, "GET", "/refund/" <> _, _, _}
    end

    refute_received {^tag, _, _, _, _}
  end

  defp exercise_refund_order(order) do
    P813HoldFixture.with_fixture(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)

      independent =
        if order == :excess_conflict_after do
          other = qualified_plan_source(payer, verified_party())
          grant_original_plan(other)
          assert other.payment_id != source.payment_id and other.payer_id == source.payer_id
          other
        end

      finish_order(order, source, payer, recipient, fixture)

      if independent, do: assert_source_right(independent, :held_unconsumed)
    end)
  end

  defp qualified_plan_source(payer, recipient, product \\ :plan) do
    authority = parties(payer, recipient)

    assert {:ok, accepted} =
             OfferAdmission.accept(authority, acceptance(quote!(authority, product)))

    purchase = Ash.get!(Purchase, accepted.purchase_id, authorize?: false)
    transaction_id = large_provider_id()
    reference = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

    attempt =
      Ash.create!(
        HostedDispatch,
        %{
          attempt_id: purchase.attempt_id,
          reference: reference,
          source_digest: HostedDispatch.source_digest(OfferAdmission.bound_snapshot(purchase)),
          provider: :paystack,
          integration: :voelgoedwinkel,
          environment: :test,
          channel: :card
        },
        action: :bind,
        authorize?: false
      )

    Ash.update!(attempt, %{claim_id: uuid()}, action: :claim, authorize?: false)

    receipt =
      Ash.create!(
        HostedPaymentReceipt,
        %{
          source: :verify,
          integration: :voelgoedwinkel,
          digest: :crypto.hash(:sha256, reference),
          requested_reference: reference,
          reference: reference,
          transaction_id: transaction_id,
          amount_minor: purchase.amount_minor,
          currency: "ZAR",
          outcome: :succeeded
        },
        action: :receive_evidence,
        authorize?: false
      )

    payment =
      Ash.create!(
        VerifiedPayment,
        %{
          purchase_id: purchase.id,
          provider_receipt_id: receipt.id,
          provider_transaction_id: transaction_id
        },
        action: :apply,
        authorize?: false
      )

    refute_source(payer.credentials, payment.id, :plan)

    Ash.update!(receipt, %{state: :qualified, classification: :applied},
      action: :classify,
      authorize?: false
    )

    assert {:ok, source} = lookup(payer.credentials, payment.id, :plan)

    assert source == %{
             purchase_id: purchase.id,
             quote_id: purchase.quote_id,
             payment_id: payment.id,
             payer_id: payer.account_id,
             recipient_id: recipient.account_id,
             transaction_id: transaction_id,
             allocation: :plan,
             amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, :plan),
             currency: "ZAR"
           }

    if product == :plan, do: refute_source(payer.credentials, payment.id, :assessment)
    refute_source(recipient.credentials, payment.id, :plan)

    assert {:error, :refund_source_unavailable} =
             PaystackRefundSource.locked(payer.credentials, payment.id, :plan)

    source
  end

  defp finish_order(mode, source, _payer, _recipient, _)
       when mode in [:excess_initialize, :excess_initialize_lost] do
    grant_original_plan(source)
    {:ok, binding} = Commerce.bind_paystack_excess_reference(source.payment_id)
    operation = uuid()
    url = "https://checkout.paystack.com/secondary-fixture"
    parent = self()

    reply = secondary_initialize_reply(mode, binding, operation, parent, url)

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      with_secondary_initialize_settings(binding, operation, listener, fn scope, settings ->
        assert_secondary_initialize(mode, binding, operation, tag, url)
        assert_changed_initialize_denied(binding, operation, scope, settings)
        refute_receive {^tag, _, _, _, _}
      end)
    end)

    assert_source_right(source, :held_unconsumed)
    assert {:ok, []} = Commerce.open_plan_payment_consequences(source.purchase_id)
  end

  defp finish_order(order, source, payer, _recipient, _)
       when order in [:excess_verify, :excess_verify_early_failure, :excess_verify_mismatch] do
    grant_original_plan(source)
    {:ok, binding} = Commerce.bind_paystack_excess_reference(source.payment_id)
    operation = uuid()
    transaction = large_provider_id()
    path = "/transaction/verify/" <> binding.reference

    {response_reference, state} =
      case order do
        order when order in [:excess_verify, :excess_verify_early_failure] ->
          {binding.reference, :qualified}

        :excess_verify_mismatch ->
          {Commerce.PaystackExcess.new_reference(), :quarantined}
      end

    reply = fn
      %{method: "POST"} = conn, %{"reference" => reference} ->
        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: %{
            reference: reference,
            authorization_url: "https://checkout.paystack.com/secondary-fixture",
            access_code: "secondary-fixture"
          }
        })

      conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: %{
            id: transaction,
            reference: response_reference,
            domain: "test",
            channel: "card",
            currency: source.currency,
            amount: source.amount_minor,
            requested_amount: source.amount_minor,
            status: "success"
          }
        })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      scope = "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_VERIFY"
      previous = System.get_env(scope)
      System.put_env(scope, binding.id <> ":" <> operation)

      try do
        assert {:error, :unavailable} =
                 HostedPaymentEvidence.verify_excess(binding.id, operation, listener)

        refute_received {^tag, _, _, _, _}
        initialize_secondary_fixture(binding, listener, tag)

        if order == :excess_verify do
          forged = excess_receipt(source, binding.reference, large_provider_id(), 9)
          assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(forged.id)
        end

        assert {:error, :unavailable} =
                 HostedPaymentEvidence.verify_excess(binding.id, uuid(), listener)

        refute_received {^tag, _, _, _, _}

        assert [{:error, :unavailable}, {:ok, ^state}] =
                 contend(fn ->
                   HostedPaymentEvidence.verify_excess(binding.id, operation, listener)
                 end)
                 |> Enum.sort()

        assert_receive {^tag, "GET", ^path, _, _}

        assert {:error, :unavailable} =
                 HostedPaymentEvidence.verify_excess(binding.id, operation, listener)

        refute_received {^tag, _, _, _, _}
      after
        if previous, do: System.put_env(scope, previous), else: System.delete_env(scope)
      end
    end)

    receipts =
      Ash.Query.filter(
        HostedPaymentReceipt,
        requested_reference == ^binding.reference and excess_verify_operation_id == ^operation
      )

    assert [%{reference: ^response_reference, state: ^state}] =
             Ash.read!(receipts, authorize?: false)

    assert_secondary_verify_effect(state, source, transaction, payer, binding.reference, order)
    assert_source_right(source, :held_unconsumed)
    assert {:ok, []} = Commerce.open_plan_payment_consequences(source.purchase_id)
  end

  defp finish_order(order, source, payer, _recipient, _)
       when order in [
              :excess_conflict_before,
              :excess_conflict_before_settlement,
              :excess_conflict_after,
              :excess_provider_failed,
              :excess_crash_after_claim
            ] do
    grant_original_plan(source)
    assert {:error, :refund_unavailable} = Commerce.reserve_paystack_excess(source.payment_id)

    repriced = publish!(:plan, %{amount_minor: 41_900, plan_list_minor: 41_900})
    refute repriced.amount_minor == source.amount_minor

    assert [{:ok, binding}, {:ok, replay}] =
             contend(fn -> Commerce.bind_paystack_excess_reference(source.payment_id) end)

    assert binding.id == replay.id

    unmatched =
      excess_receipt(source, Commerce.PaystackExcess.new_reference(), large_provider_id(), 1)

    assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(unmatched.id)

    # This TEST-only setup stands in for the independently proven TLS Initialize.
    assert {:ok, binding} =
             Ash.update(
               binding,
               %{initialize_operation_id: uuid(), initialize_digest: <<0::256>>},
               action: :claim_initialize,
               authorize?: false
             )

    transaction = large_provider_id()
    first = bound_excess_receipt(source, binding, transaction, 2)
    duplicate = bound_excess_receipt(source, binding, transaction, 3)

    assert [{:ok, :qualified}, {:ok, :qualified}] =
             contend_pair(
               fn -> Commerce.apply_paystack_excess_evidence(first.id) end,
               fn -> Commerce.apply_paystack_excess_evidence(duplicate.id) end
             )

    assert {:ok, :qualified} = Commerce.apply_paystack_excess_evidence(first.id)

    assert [%{id: id, provider_transaction_id: ^transaction}] =
             VerifiedPayment
             |> Ash.Query.filter(
               purchase_id == ^source.purchase_id and collection_kind == :excess
             )
             |> Ash.read!(authorize?: false)

    assert [{:ok, intent}, {:ok, replayed}] =
             contend(fn -> Commerce.reserve_paystack_excess(id) end)

    assert intent.id == replayed.id
    assert intent.payer_id == source.payer_id and intent.amount_minor == source.amount_minor
    assert intent.allocation == :excess

    invalid =
      bound_excess_receipt(%{source | amount_minor: 1}, binding, large_provider_id(), 4)

    assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(invalid.id)
    primary = bound_excess_receipt(source, binding, source.transaction_id, 6)
    assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(primary.id)
    assert {:ok, :clear} = Commerce.paystack_excess_reconciliation(id)

    conflict = fn ->
      second_id = large_provider_id()
      receipt = bound_excess_receipt(source, binding, second_id, 5)
      assert {:ok, :collection_identity_unresolved} = Commerce.paystack_excess_reconciliation(id)
      assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(receipt.id)

      assert %{
               state: :quarantined,
               classification: :collection_identity_conflict,
               transaction_id: ^second_id
             } =
               Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

      assert {:ok, :collection_identity_unresolved} = Commerce.paystack_excess_reconciliation(id)
    end

    assert_excess_order(order, intent, payer, conflict)

    assert excess_debt(id).payer_id == source.payer_id
    assert_source_right(source, :held_unconsumed)
    assert {:ok, []} = Commerce.open_plan_payment_consequences(source.purchase_id)
  end

  defp finish_order(order, source, payer, recipient, fixture) do
    assert_rolled_back_intent(source)

    assert {:error, :refund_dispatch_unavailable} =
             PaystackRefundDispatch.reserve_approved(payer.credentials, source.payment_id, :plan)

    assert_independent_claim_winner(
      source,
      payer,
      recipient,
      approve_refund(fixture, source),
      order
    )
  end

  defp secondary_initialize_reply(:excess_initialize_lost, _, _, _, _) do
    fn _conn, _ -> Process.exit(self(), :kill) end
  end

  defp secondary_initialize_reply(:excess_initialize, binding, operation, parent, url) do
    fn conn, _ ->
      send(
        parent,
        {:secondary_claim_at_receiver, observe_initialize_claim(binding.id, operation)}
      )

      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: %{
          reference: binding.reference,
          authorization_url: url,
          access_code: "secondary-fixture"
        }
      })
    end
  end

  defp observe_initialize_claim(binding_id, operation) do
    Sandbox.unboxed_run(Repo, fn ->
      Ash.transact(
        Purchase,
        fn ->
          match?(
            {:ok, %PaystackExcessBinding{initialize_operation_id: ^operation}, _},
            Commerce.PaystackExcess.initialize_source_locked(binding_id)
          )
        end,
        timeout: 1_000
      )
    end)
  end

  defp assert_secondary_initialize(mode, binding, operation, tag, url) do
    assert {:error, :checkout_unavailable} = HostedCheckout.initialize_excess(binding.id, uuid())
    refute_received {^tag, _, _, _, _}

    {status, expected_url} =
      if mode == :excess_initialize, do: {:retained, url}, else: {:ambiguous, nil}

    initialize = fn -> HostedCheckout.initialize_excess(binding.id, operation) end
    results = contend(initialize)

    assert Enum.any?(
             results,
             &match?({:ok, %{status: ^status, authorization_url: ^expected_url}}, &1)
           )

    reference = binding.reference

    assert_receive {^tag, "POST", "/transaction/initialize", ["Bearer rk_test_fixture_well218"],
                    %{
                      "reference" => ^reference,
                      "currency" => "ZAR",
                      "amount" => "39900",
                      "channels" => ["card"],
                      "email" => "checkout-fixture@example.com"
                    } = payload}

    assert map_size(payload) == 5

    if mode == :excess_initialize, do: assert_receive({:secondary_claim_at_receiver, {:ok, true}})
    assert {:ok, %{status: ^status, authorization_url: ^expected_url}} = initialize.()
  end

  defp assert_changed_initialize_denied(binding, operation, scope, settings) do
    Application.put_env(:new_you, :paystack_test_checkout, %{
      settings
      | email: "changed@example.com"
    })

    assert {:error, :checkout_unavailable} =
             HostedCheckout.initialize_excess(binding.id, operation)

    replacement = uuid()
    Application.put_env(:new_you, :paystack_test_checkout, %{settings | attempt_id: replacement})
    System.put_env(scope, binding.id <> ":" <> replacement)

    assert {:error, :checkout_unavailable} =
             HostedCheckout.initialize_excess(binding.id, replacement)
  end

  defp initialize_secondary_fixture(binding, listener, tag) do
    operation = uuid()

    with_secondary_initialize_settings(binding, operation, listener, fn _, _ ->
      assert {:ok, %{status: :retained}} = HostedCheckout.initialize_excess(binding.id, operation)
      ref = binding.reference
      assert_receive {^tag, "POST", "/transaction/initialize", _, %{"reference" => ^ref}}
    end)
  end

  defp with_secondary_initialize_settings(binding, operation, listener, run) do
    scope = "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE"
    key = :paystack_test_checkout
    previous_scope = System.get_env(scope)
    previous_settings = Application.get_env(:new_you, key)

    settings = %{
      attempt_id: operation,
      restricted_key: "rk_test_fixture_well218",
      email: "checkout-fixture@example.com",
      capability_key: :crypto.strong_rand_bytes(32),
      listener: listener
    }

    System.put_env(scope, binding.id <> ":" <> operation)
    Application.put_env(:new_you, key, settings)

    try do
      run.(scope, settings)
    after
      if previous_scope, do: System.put_env(scope, previous_scope), else: System.delete_env(scope)

      if previous_settings,
        do: Application.put_env(:new_you, key, previous_settings),
        else: Application.delete_env(:new_you, key)
    end
  end

  defp assert_secondary_verify_effect(:qualified, source, transaction, payer, reference, order) do
    assert [%{id: excess_id, provider_transaction_id: ^transaction}] =
             VerifiedPayment
             |> Ash.Query.filter(
               purchase_id == ^source.purchase_id and collection_kind == :excess
             )
             |> Ash.read!(authorize?: false)

    assert %{state: :owed, amount_minor: amount, payer_id: payer_id} = excess_debt(excess_id)
    assert amount == source.amount_minor
    assert payer_id == source.payer_id

    assert {:ok, intent} = Commerce.reserve_paystack_excess(excess_id)
    assert_provider_shaped_webhook(intent, reference, payer, order)
  end

  defp assert_secondary_verify_effect(
         :quarantined,
         source,
         _transaction,
         _payer,
         _reference,
         _order
       ) do
    assert [] ==
             VerifiedPayment
             |> Ash.Query.filter(
               purchase_id == ^source.purchase_id and collection_kind == :excess
             )
             |> Ash.read!(authorize?: false)
  end

  defp assert_provider_shaped_webhook(intent, reference, payer, order) do
    provider_id = large_provider_id()

    now = System.system_time(:second)
    key = :crypto.strong_rand_bytes(32)
    integration = 123

    payload = %{
      "id" => provider_id,
      "reference" => intent.reference,
      "refund_reference" => nil,
      "transaction_reference" => reference,
      "integration" => integration,
      "amount" => intent.amount_minor,
      "currency" => "ZAR",
      "domain" => "test",
      "status" => "processed"
    }

    send_event = fn data, tamper? ->
      raw = Jason.encode!(%{event: "refund." <> data["status"], data: data})
      hash = :crypto.mac(:hmac, :sha512, key, [Integer.to_string(now), ".", raw])
      signature = ["t=#{now},v1=synthetic:#{Base.encode16(hash, case: :lower)}"]
      body = if tamper?, do: raw <> " ", else: raw

      HostedPaymentEvidence.ingest_paystack_refund_fixture(
        body,
        signature,
        {:v1, [key]},
        now,
        &HostedPaymentEvidence.qualify_provider_refund(&1, &2, integration)
      )
    end

    early_status = if order == :excess_verify_early_failure, do: :failed, else: :processed
    early_payload = %{payload | "status" => Atom.to_string(early_status)}

    early_delivery = fn round ->
      before_delivery = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

      assert %{state: :unresolved, reconcile_round: ^round, reconcile_after: %DateTime{}} =
               before_delivery

      assert :ok = send_event.(early_payload, false)
      assert :ok = send_event.(early_payload, false)

      assert [%{provider_refund_id: ^provider_id, status: ^early_status}] =
               refund_receipts(intent.id, :webhook)

      assert [] = refund_receipts(intent.id, :reconciliation)
      assert Ash.get!(PaystackRefundIntent, intent.id, authorize?: false) == before_delivery
      assert %{state: :owed, paystack_processed_receipt_id: nil} = excess_debt(intent.payment_id)
    end

    assert :ok =
             settle_excess(
               intent,
               payer,
               fn -> if early_status == :processed, do: early_delivery.(0) end,
               fn -> :ok end,
               {:targeted, provider_id, early_status, early_delivery}
             )

    assert [%{id: settlement_id, provider_refund_id: ^provider_id, status: :processed}] =
             refund_receipts(intent.id, :reconciliation)

    settled = excess_debt(intent.payment_id)

    case early_status do
      :failed ->
        assert %{state: :owed, paystack_processed_receipt_id: nil} = settled

        assert [%{provider_refund_id: ^provider_id, status: :failed}] =
                 refund_receipts(intent.id, :webhook)

      :processed ->
        assert %{state: :processed, paystack_processed_receipt_id: ^settlement_id} = settled
        assert_provider_webhook_replays(intent, provider_id, payload, send_event)
    end

    assert excess_debt(intent.payment_id) == settled
  end

  defp assert_provider_webhook_replays(intent, provider_id, payload, send_event) do
    assert {:error, :unauthenticated} = send_event.(payload, true)

    for {field, value} <- [
          {"id", large_provider_id()},
          {"reference", String.duplicate("a", 32)},
          {"transaction_reference", "excess-unknown"},
          {"integration", payload["integration"] + 1},
          {"amount", intent.amount_minor + 1},
          {"currency", "USD"},
          {"domain", "live"}
        ] do
      assert {:error, :unsupported} = send_event.(Map.put(payload, field, value), false)
    end

    assert [%{status: :processed}] = refund_receipts(intent.id, :webhook)
    assert :ok = send_event.(payload, false)
    assert :ok = send_event.(payload, false)

    assert :ok = send_event.(%{payload | "status" => "pending"}, false)

    assert [
             %{provider_refund_id: ^provider_id, status: :pending},
             %{provider_refund_id: ^provider_id, status: :processed}
           ] =
             Enum.sort_by(refund_receipts(intent.id, :webhook), & &1.status)
  end

  defp assert_excess_order(:excess_conflict_before, intent, payer, conflict) do
    conflict.()
    original = excess_debt(intent.payment_id)
    assert original.state == :owed

    HostedCheckoutReceiver.with_bound_receiver(
      fn conn, _ -> HostedCheckoutReceiver.json(conn, 200, %{status: true}) end,
      fn listener, tag ->
        assert {:error, :refund_dispatch_unavailable} =
                 PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

        refute_received {^tag, "POST", "/refund", _, _}
      end
    )

    assert %{claim_id: nil, state: :owed} =
             Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

    assert original == excess_debt(intent.payment_id)
  end

  defp assert_excess_order(:excess_crash_after_claim, intent, _payer, _conflict) do
    HostedCheckoutReceiver.with_bound_receiver(
      fn conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: [],
          meta: %{page: 1, perPage: 10, total: 0, pageCount: 0}
        })
      end,
      fn listener, tag ->
        dispatch = fn ->
          PaystackRefundDispatch.dispatch_owned_excess(intent.id, intent.request_digest, listener)
        end

        crash_at_refund_checkpoint(:dispatch_claimed, dispatch)
        persisted = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)
        assert persisted.state == :unresolved
        assert is_binary(persisted.claim_id)
        assert persisted.reference == intent.reference
        assert persisted.request_digest == intent.request_digest
        assert {:ok, %{claim_id: claim}} = dispatch.()
        assert claim == persisted.claim_id
        refute_receive {^tag, "POST", "/refund", _, _}

        assert {:unresolved, :uncorroborated_refund} = recover(intent.id, listener)
        assert_receive {^tag, "GET", "/refund", _, _}

        assert %{state: :owed, paystack_processed_receipt_id: nil} =
                 excess_debt(intent.payment_id)
      end
    )
  end

  defp assert_excess_order(:excess_conflict_before_settlement, intent, payer, conflict) do
    original = excess_debt(intent.payment_id)

    assert {:unresolved, :collection_identity_unresolved} = settle_excess(intent, payer, conflict)
    assert original.state == :owed
    assert original == excess_debt(intent.payment_id)

    assert [%{source: :reconciliation, status: :processed}] =
             PaystackRefundReceipt
             |> Ash.Query.filter(intent_id == ^intent.id)
             |> Ash.read!(authorize?: false)
  end

  defp assert_excess_order(:excess_conflict_after, intent, payer, conflict) do
    after_settlement = fn ->
      settled = excess_debt(intent.payment_id)
      assert settled.state == :processed

      assert [%{id: evidence_id, source: :reconciliation, status: :processed}] =
               PaystackRefundReceipt
               |> Ash.Query.filter(intent_id == ^intent.id)
               |> Ash.read!(authorize?: false)

      assert settled.paystack_processed_receipt_id == evidence_id
      conflict.()
      assert settled == excess_debt(intent.payment_id)
    end

    assert {:ok, %{status: :processed}} =
             settle_excess(intent, payer, fn -> :ok end, after_settlement)
  end

  defp assert_excess_order(:excess_provider_failed, intent, payer, _conflict) do
    original = excess_debt(intent.payment_id)

    assert {:ok, %{status: :failed}} =
             settle_excess(intent, payer, fn -> :ok end, fn -> :ok end, "failed")

    assert original.state == :owed
    assert original == excess_debt(intent.payment_id)
    assert original.amount_minor == intent.amount_minor

    assert [%{source: :reconciliation, status: :failed}] =
             PaystackRefundReceipt
             |> Ash.Query.filter(intent_id == ^intent.id)
             |> Ash.read!(authorize?: false)
  end

  defp excess_debt(payment_id) do
    [debt] =
      Commerce.FixtureRefund
      |> Ash.Query.filter(payment_id == ^payment_id and allocation == :excess)
      |> Ash.read!(authorize?: false)

    debt
  end

  defp excess_receipt(source, reference, transaction_id, sequence) do
    Ash.create!(
      HostedPaymentReceipt,
      Map.merge(excess_attributes(source, reference, transaction_id, sequence), %{
        source: :verify,
        integration: :voelgoedwinkel
      }),
      action: :receive_evidence,
      authorize?: false
    )
  end

  defp bound_excess_receipt(source, binding, transaction, sequence) do
    operation = uuid()
    reference = binding.reference

    assert {:ok, {:ok, ^reference}} =
             Ash.transact(Purchase, fn ->
               Commerce.PaystackExcess.reserve_verify(binding.id, operation)
             end)

    attrs = excess_attributes(source, reference, transaction, sequence)

    Ash.create!(HostedPaymentReceipt, Map.put(attrs, :excess_verify_operation_id, operation),
      action: :receive_excess_verify,
      authorize?: false
    )
  end

  defp excess_attributes(source, reference, transaction, sequence) do
    %{
      digest: :crypto.hash(:sha256, <<sequence>>),
      requested_reference: reference,
      reference: reference,
      transaction_id: transaction,
      amount_minor: source.amount_minor,
      currency: source.currency,
      outcome: :succeeded
    }
  end

  defp settle_excess(
         intent,
         _payer,
         after_dispatch,
         after_reconciliation \\ fn -> :ok end,
         status \\ "processed"
       ) do
    {provider_id, provider_status} =
      case status do
        {:targeted, id, _, _} -> {id, "processed"}
        status -> {large_provider_id(), status}
      end

    data = %{
      "id" => provider_id,
      "reference" => intent.reference,
      "transaction" => intent.transaction_id,
      "domain" => "test",
      "currency" => intent.currency,
      "amount" => intent.amount_minor,
      "status" => provider_status
    }

    reply = fn
      %{method: "POST"} = conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{status: true})

      %{request_path: "/refund"} = conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: [data],
          meta: %{page: 1, perPage: 10, total: 1, pageCount: 1}
        })

      conn, _ ->
        deliver_during_fetch(status)
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: data})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      assert {:error, :refund_dispatch_unavailable} =
               PaystackRefundDispatch.dispatch_owned_excess(intent.id, <<0::256>>, listener)

      dispatch = fn ->
        PaystackRefundDispatch.dispatch_owned_excess(intent.id, intent.request_digest, listener)
      end

      assert [{:ok, %{claim_id: claim}}, {:ok, %{claim_id: claim}}] = contend(dispatch)
      after_dispatch.()

      result =
        if match?({:targeted, _, _, _}, status) do
          assert_targeted_excess_round(intent, tag, data["id"], status)
        else
          recover(intent.id, listener)
        end

      after_reconciliation.()
      assert {:ok, %{claim_id: ^claim}} = dispatch.()
      assert_receive {^tag, "POST", "/refund", _, _}
      refute_received {^tag, "POST", "/refund", _, _}
      result
    end)
  end

  defp deliver_during_fetch({:targeted, _, :failed, before_fetch}) do
    Sandbox.unboxed_run(Repo, fn -> before_fetch.(1) end)
  end

  defp deliver_during_fetch(_), do: :ok

  defp assert_targeted_excess_round(intent, tag, provider_id, status) do
    assert :ok = PaystackRefundRound.run(intent.id, intent.request_digest)

    assert %{reconcile_round: 1, reconcile_after: reconcile_after} =
             Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

    case status do
      {:targeted, _, :processed, _} -> assert is_nil(reconcile_after)
      {:targeted, _, :failed, _} -> assert %DateTime{} = reconcile_after
    end

    assert {:error, :refund_round_unavailable} =
             PaystackRefundRound.run(intent.id, intent.request_digest)

    assert_received {^tag, "GET", "/refund", _, _}
    assert_received {^tag, "GET", "/refund", _, _}
    fetch_path = "/refund/" <> to_string(provider_id)
    assert_received {^tag, "GET", ^fetch_path, _, _}
    refute_received {^tag, "GET", _, _, _}
    :ok
  end

  defp grant_original_plan(source) do
    assert {:ok, consequence} =
             Ash.create(
               Commerce.PaymentConsequence,
               Map.take(source, [:purchase_id, :payment_id]) |> Map.put(:delivery_kind, :plan),
               action: :establish,
               authorize?: false
             )

    assert {:ok, _} = Commerce.deliver_plan_payment_consequence(consequence.id)
  end

  defp approve_refund(fixture, source) do
    grant_original_plan(source)
    approve_component_refund(source, correction_grants(fixture, source))
  end

  defp correction_grants(fixture, source) do
    issuer = P813HoldFixture.factor_member()

    grant =
      Grants.approve(
        source.purchase_id,
        source.payer_id,
        issuer,
        fixture.approver,
        :approve_finance_commercial_grant
      )

    Grants.step_up!(issuer)
    propose = Grants.issue!(issuer, grant, fixture.actor, :finance_correct_propose)
    check = Grants.issue!(issuer, grant, fixture.reviewer, :finance_correct_approve)
    apply = Grants.issue!(issuer, grant, fixture.actor, :finance_correct_apply)
    inspect_grant = Grants.issue!(issuer, grant, fixture.actor, :finance_inspect)
    maker = Grants.step_up!(fixture.actor)
    checker = Grants.step_up!(fixture.reviewer)
    assert :ok = NewYou.Privacy.allow_fixture_commercial_case(source.payer_id, source.purchase_id)

    {maker, checker, propose.id, check.id, apply.id, inspect_grant.id}
  end

  defp approve_component_refund(source, {maker, checker, propose, check, apply, inspect_grant}) do
    request =
      source
      |> Map.take([:purchase_id, :payment_id, :allocation, :amount_minor])
      |> Map.put(:reason, :unused_component)

    assert {:ok, %{id: decision}} =
             Commerce.propose_fixture_commercial_correction(maker, propose, request)

    assert {:error, :commercial_correction_unavailable} =
             Commerce.apply_fixture_commercial_correction(maker, apply, decision)

    assert {:ok, %{state: :approved}} =
             Commerce.review_fixture_commercial_correction(checker, check, decision, :approve)

    assert {:ok, %{state: :applied, refund_id: id}} =
             Commerce.apply_fixture_commercial_correction(maker, apply, decision)

    {id, maker, inspect_grant}
  end

  defp assert_rolled_back_intent(source) do
    {:ok, attrs, _} = intent_attributes(source)
    cut = make_ref()

    assert {:error, _} =
             Ash.transact(Purchase, fn ->
               assert {:ok, %{state: :owed}} = record(attrs)
               send(self(), cut)
               Ash.DataLayer.rollback(Purchase, :discard_synthetic_intent)
             end)

    assert_received ^cut

    assert {:ok, false} =
             PaystackRefundIntent
             |> Ash.Query.filter(payment_id == ^source.payment_id)
             |> Ash.exists(authorize?: false)
  end

  defp assert_intent_binding(source, attributes, body, intent) do
    assert Jason.decode!(body) == %{
             "transaction" => source.transaction_id,
             "reference" => attributes.reference,
             "amount" => source.amount_minor,
             "currency" => "ZAR"
           }

    assert {:error, _} =
             Ash.create(PaystackRefundIntent, %{attributes | request_digest: <<0::256>>},
               action: :record_obligation,
               authorize?: false
             )

    wrong_allocation = %{
      attributes
      | reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
        allocation: :assessment
    }

    assert {:error, _} =
             Ash.create(PaystackRefundIntent, wrong_allocation,
               action: :record_obligation,
               authorize?: false
             )

    assert {:ok, replayed} =
             Ash.create(PaystackRefundIntent, attributes,
               action: :record_obligation,
               authorize?: false
             )

    assert replayed.id == intent.id

    different_authority = %{attributes | authority_digest: <<1::256>>}
    assert {:error, _} = record(different_authority)
  end

  defp assert_independent_claim_winner(source, payer, recipient, finance, order) do
    {refund_id, _, _} = finance

    assert [{:ok, %{id: id, state: :owed} = persisted}, {:ok, %{id: id, state: :owed}}] =
             contend(fn ->
               PaystackRefundDispatch.reserve_approved(
                 payer.credentials,
                 source.payment_id,
                 :plan
               )
             end)

    attrs =
      Map.take(persisted, [:authority_digest, :request_digest, :reference | Map.keys(source)])

    assert {:ok, body} = PaystackCheckout.refund_request_body(attrs)
    assert_intent_binding(source, attrs, body, persisted)
    assert %{reference: reference, payer_id: payer_id, state: :owed} = read_obligation(refund_id)
    assert reference == persisted.reference and payer_id == payer.account_id

    parent = self()
    provider = start_supervised!({Agent, fn -> nil end})
    before_fetch = start_supervised!({Agent, fn -> fn -> :ok end end}, id: :before_fetch)

    refund = %{
      "id" => large_provider_id(),
      "reference" => attrs.reference,
      "transaction" => %{"id" => attrs.transaction_id},
      "domain" => "test",
      "currency" => "ZAR",
      "amount" => attrs.amount_minor,
      "status" => initial_refund_status(order)
    }

    reply = fn
      %{method: "POST", request_path: "/refund"} = conn, payload ->
        accepted = %{
          refund
          | "reference" => Map.fetch!(payload, "reference"),
            "transaction" => %{"id" => Map.fetch!(payload, "transaction")},
            "amount" => Map.fetch!(payload, "amount"),
            "currency" => Map.fetch!(payload, "currency")
        }

        observed =
          Sandbox.unboxed_run(Repo, fn ->
            Ash.get!(PaystackRefundIntent, persisted.id, authorize?: false)
          end)

        send(parent, {:claim_at_wire, observed.state, observed.claim_id, observed.request_digest})

        simulated_refund_response(order, conn, provider, accepted)

      %{method: "GET", request_path: "/refund"} = conn, _ ->
        query = URI.decode_query(conn.query_string)
        accepted = Agent.get(provider, & &1)

        rows =
          list_accepted_refund(query, accepted)

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: rows,
          meta: %{page: 1, perPage: 10, total: length(rows), pageCount: length(rows)}
        })

      %{method: "GET", path_info: ["refund", provider_id]} = conn, _
      when provider_id == :erlang.map_get("id", refund) ->
        callback = Agent.get_and_update(before_fetch, &{&1, fn -> :ok end})
        callback.()
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: Agent.get(provider, & &1)})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      refute function_exported?(PaystackCheckout, :build_claimed_refund_fixture, 2)
      refute function_exported?(PaystackCheckout, :read_claimed_refund_fixture, 2)

      forged = %{persisted | state: :unresolved, claim_id: uuid()}

      assert {:error, :refund_dispatch_unavailable} =
               PaystackRefundDispatch.dispatch(payer.credentials, forged, listener)

      assert {:unresolved, :uncorroborated_refund} =
               PaystackRefundDispatch.reconcile({persisted.id, {:id, refund["id"]}}, listener)

      refute_received {^tag, "GET", _, _, _}

      assert {:error, :refund_dispatch_unavailable} =
               PaystackRefundDispatch.dispatch(recipient.credentials, persisted.id, listener)

      assert {:ok, :inside_transaction} =
               Ash.transact(Purchase, fn ->
                 assert {:error, :refund_dispatch_unavailable} =
                          PaystackRefundDispatch.dispatch(
                            payer.credentials,
                            persisted.id,
                            listener
                          )

                 :inside_transaction
               end)

      refute_received {^tag, "POST", "/refund", _, _}
      assert is_nil(Agent.get(provider, & &1))

      results =
        contend(fn ->
          PaystackRefundDispatch.dispatch(payer.credentials, persisted.id, listener)
        end)

      assert Enum.all?(results, &match?({:ok, %{state: :unresolved}}, &1))

      assert_receive {^tag, "POST", "/refund", _, payload}

      assert payload == %{
               "transaction" => attrs.transaction_id,
               "reference" => attrs.reference,
               "amount" => attrs.amount_minor,
               "currency" => "ZAR"
             }

      assert_receive {:claim_at_wire, :unresolved, claim, digest}
      assert is_binary(claim) and digest == attrs.request_digest
      refute_received {^tag, "POST", "/refund", _, _}

      assert {:ok, %{state: :unresolved, claim_id: ^claim}} =
               PaystackRefundDispatch.dispatch(payer.credentials, persisted.id, listener)

      assert_settlement_order(
        order,
        source,
        refund_id,
        persisted.id,
        refund,
        listener,
        before_fetch,
        provider
      )

      assert_recovery_reads(tag, order)

      refute_receive {^tag, "POST", "/refund", _, _}, 6_000
      assert_finance_outstanding(source, finance, order)

      assert {:ok, %{claim_id: ^claim, state: :unresolved}} = record(attrs)
    end)
  end

  defp assert_recovery_reads(tag, :provider_insufficient_balance) do
    for _ <- 1..6, do: assert_receive({^tag, "GET", "/refund", _, _})
    refute_received {^tag, "GET", _, _, _}
  end

  defp assert_recovery_reads(tag, :provider_rejected) do
    assert_receive {^tag, "GET", "/refund", _, _}
  end

  defp assert_recovery_reads(tag, _) do
    assert_receive {^tag, "GET", "/refund", _, _}
    assert_receive {^tag, "GET", "/refund", _, _}
  end

  defp initial_refund_status(:provider_failed), do: "pending"
  defp initial_refund_status(:provider_needs_attention), do: "needs-attention"
  defp initial_refund_status(_), do: "processed"

  defp simulated_refund_response(:provider_rejected, conn, _provider, _accepted) do
    HostedCheckoutReceiver.json(conn, 400, %{status: false, code: "invalid_params"})
  end

  defp simulated_refund_response(:provider_insufficient_balance, conn, _provider, _accepted) do
    HostedCheckoutReceiver.json(conn, 400, %{
      status: false,
      message: "Insufficient balance to fulfill this refund. Please top up."
    })
  end

  defp simulated_refund_response(_, conn, provider, accepted) do
    Agent.update(provider, fn _ -> accepted end)
    # Cut the TLS connection after reading all request bytes and before sending headers.
    {Bandit.Adapter, %{transport: %Bandit.HTTP1.Socket{socket: socket}}} = conn.adapter
    :ok = ThousandIsland.Socket.close(socket)
    Plug.Conn.halt(%{conn | state: :sent})
  end

  defp assert_settlement_order(
         :settlement_first,
         source,
         refund_id,
         intent_id,
         refund,
         listener,
         before_fetch,
         _provider
       ) do
    assert %{status: :ok, cleanup: :confirmed, marker: :well221_completed} =
             recover_in_fresh_beam(refund_id, intent_id)

    assert {:ok, %{status: :processed, provider_refund_id: provider_id}} =
             recover(intent_id, listener)

    assert provider_id == refund["id"]
    assert %{state: :processed, processed_receipt_id: receipt_id} = read_obligation(refund_id)
    assert :ok = Commerce.deliver_fixture_refund(refund_id)
    assert :ok = Commerce.deliver_fixture_refund(refund_id)
    assert_source_right(source, :ended)

    assert_signed_receipts(intent_id, refund, listener, before_fetch)
    assert %{state: :processed, processed_receipt_id: ^receipt_id} = read_obligation(refund_id)
    assert_source_right(source, :ended)
  end

  defp assert_settlement_order(
         :receipt_first,
         source,
         refund_id,
         intent_id,
         refund,
         listener,
         before_fetch,
         _provider
       ) do
    assert_signed_receipts(intent_id, refund, listener, before_fetch)
    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
    assert {:error, :refund_unavailable} = Commerce.deliver_fixture_refund(refund_id)
    assert_source_right(source, :held_unconsumed)
  end

  defp assert_settlement_order(
         :dispute_first,
         source,
         refund_id,
         intent_id,
         _refund,
         listener,
         before_fetch,
         _provider
       ) do
    Agent.update(before_fetch, fn _ -> fn -> record_pending_dispute(source) end end)

    assert {:unresolved, :competing_dispute} = recover(intent_id, listener)
    assert [%{status: :processed}] = refund_receipts(intent_id, :reconciliation)
    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
    assert_source_right(source, :held_unconsumed)
    assert_all_recovery_rounds(intent_id, refund_id, before_fetch)
  end

  defp assert_settlement_order(
         :provider_failed,
         source,
         refund_id,
         intent_id,
         _refund,
         listener,
         _before_fetch,
         provider
       ) do
    assert_reservation_crash(intent_id)
    assert {:ok, %{status: :pending, provider_refund_id: id}} = recover(intent_id, listener)
    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
    Agent.update(provider, &Map.put(&1, "status", "failed"))
    assert {:ok, %{status: :failed}} = recover(intent_id, listener)
    assert %{reconcile_round: 2} = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    assert MapSet.new(
             refund_receipts(intent_id, :reconciliation),
             &{&1.provider_refund_id, &1.status}
           ) == MapSet.new([{id, :pending}, {id, :failed}])

    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
    assert_source_right(source, :held_unconsumed)
  end

  defp assert_settlement_order(
         :provider_insufficient_balance,
         source,
         refund_id,
         intent_id,
         _refund,
         _listener,
         _before_fetch,
         _provider
       ) do
    original = read_obligation(refund_id)
    intent = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    assert %{status: :ok, cleanup: :confirmed, marker: :well221_completed} =
             recover_in_fresh_beam(refund_id, intent_id, "paystack_empty_reconciliation")

    for round <- 2..6 do
      assert %{reconcile_after: %DateTime{} = due} =
               Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

      assert :ok = read_at(intent_id, due)

      assert %{reconcile_round: ^round} =
               Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)
    end

    assert %{reconcile_after: nil, reconcile_round: 6, state: :unresolved} =
             exhausted = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    AshOban.Test.refute_would_schedule(exhausted, :read_due)
    assert :ok = read_at(intent_id, DateTime.add(DateTime.utc_now(), 86_400))
    assert Ash.get!(PaystackRefundIntent, intent_id, authorize?: false) == exhausted
    assert exhausted.reference == intent.reference
    assert exhausted.claim_id == intent.claim_id
    assert exhausted.request_digest == intent.request_digest
    assert read_obligation(refund_id) == original
    assert [] = refund_receipts(intent_id, :reconciliation)
    assert {:error, :refund_unavailable} = Commerce.deliver_fixture_refund(refund_id)
    assert_source_right(source, :held_unconsumed)
  end

  defp assert_settlement_order(order, source, refund_id, intent_id, _, listener, _, _)
       when order in [
              :provider_needs_attention,
              :provider_rejected
            ] do
    case order do
      :provider_needs_attention ->
        assert {:ok, %{status: :needs_attention}} = recover(intent_id, listener)
        assert [%{status: :needs_attention}] = refund_receipts(intent_id, :reconciliation)

      _ ->
        assert {:unresolved, :uncorroborated_refund} = recover(intent_id, listener)
        assert [] = refund_receipts(intent_id, :reconciliation)
    end

    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
    assert {:error, :refund_unavailable} = Commerce.deliver_fixture_refund(refund_id)
    assert_source_right(source, :held_unconsumed)
  end

  defp assert_reservation_crash(intent_id) do
    before = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    crash_at_refund_checkpoint(:read_reserved, fn ->
      read_at(intent_id, before.reconcile_after)
    end)

    assert [] = refund_receipts(intent_id, :reconciliation)

    assert %{reconcile_round: 1, reconcile_after: next} =
             Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    assert DateTime.compare(next, before.reconcile_after) == :gt
    assert :ok = read_at(intent_id, next)
    assert %{reconcile_round: 2} = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)
  end

  defp crash_at_refund_checkpoint(event, operation) do
    {pid, monitor} =
      spawn_monitor(fn ->
        receive do
          :start ->
            Sandbox.unboxed_run(Repo, operation)
        end
      end)

    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :paystack_refund, event],
        fn _, _, _, crashed ->
          if self() == crashed, do: Process.exit(self(), :kill)
        end,
        pid
      )

    try do
      send(pid, :start)
      assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 3_000
    after
      :telemetry.detach(handler)
    end
  end

  defp assert_all_recovery_rounds(intent_id, refund_id, before_fetch) do
    intent = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    assert {:error, _} =
             Ash.update(intent, %{reconcile_round: 5, reconcile_after: nil},
               action: :reserve_reconciliation,
               authorize?: false
             )

    for round <- 1..6 do
      due = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false).reconcile_after

      if round == 1 do
        assert_slow_round_is_not_replaced(intent_id, before_fetch, due)
      else
        assert automatic_fetches(intent_id, before_fetch, due) == [:ok, :ok]
      end

      assert_received :automatic_fetch
      refute_received :automatic_fetch

      assert %{reconcile_round: ^round} =
               Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)
    end

    assert automatic_fetches(intent_id, before_fetch, DateTime.add(DateTime.utc_now(), 86_400)) ==
             [:ok, :ok]

    refute_received :automatic_fetch

    assert %{reconcile_round: 6, reconcile_after: nil} =
             exhausted =
             Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    AshOban.Test.refute_would_schedule(exhausted, :read_due)
    assert %{state: :owed, processed_receipt_id: nil} = read_obligation(refund_id)
  end

  defp assert_slow_round_is_not_replaced(intent_id, before_fetch, due) do
    parent = self()

    callback = fn ->
      send(parent, {:held_fetch, self()})

      receive do
        :finish_fetch -> send(parent, :automatic_fetch)
      after
        1_000 -> flunk("the controlled Fetch was not released")
      end
    end

    Agent.update(before_fetch, fn _ -> callback end)
    worker = Task.async(fn -> contend(fn -> read_at(intent_id, due) end) end)

    assert_receive {:held_fetch, receiver}, 1_000

    try do
      assert :ok = read_at(intent_id, DateTime.add(due, 60))
      assert %{reconcile_round: 1} = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)
    after
      send(receiver, :finish_fetch)
    end

    assert [:ok, :ok] = Task.await(worker)
  end

  defp automatic_fetches(intent_id, before_fetch, due) do
    parent = self()

    Agent.update(before_fetch, fn _ -> fn -> send(parent, :automatic_fetch) end end)

    contend(fn -> read_at(intent_id, due) end)
  end

  defp read_at(intent_id, now) do
    key = {PaystackRefundIntent, :recovery_clock}
    Process.put(key, now)

    try do
      PaystackRefundDispatch.read_due(intent_id)
    after
      Process.delete(key)
    end
  end

  defp record_pending_dispute(source) do
    Sandbox.unboxed_run(Repo, fn ->
      assert {:ok, _} =
               Ash.transact(Purchase, fn ->
                 assert {:ok, _} =
                          Commerce.FixtureCorrectionSource.lock_purchase(source.purchase_id)

                 Ash.create!(
                   Commerce.FixtureDisputeReceipt,
                   %{
                     source: :discovery,
                     payment_id: source.payment_id,
                     digest: :crypto.strong_rand_bytes(32),
                     dispute_id: large_provider_id(),
                     amount_minor: source.amount_minor,
                     revision: 1,
                     outcome: :contested
                   },
                   action: :receive,
                   authorize?: false
                 )
               end)
    end)
  end

  defp assert_finance_outstanding(source, {_refund_id, credentials, grant}, order) do
    assert {:ok, view} =
             Commerce.read_fixture_commercial_case(
               credentials,
               source.purchase_id,
               {:finance, grant}
             )

    assert view.outstanding_amount_minor ==
             if(order == :settlement_first, do: 0, else: source.amount_minor)

    if order in [:dispute_first, :provider_insufficient_balance] do
      assert view.refund_recovery == :automatic_reads_exhausted
    else
      refute Map.has_key?(view, :refund_recovery)
    end
  end

  defp read_obligation(id), do: Ash.get!(Commerce.FixtureRefund, id, authorize?: false)

  defp assert_source_right(source, state) do
    assert [%{state: ^state}] =
             NewYou.Entitlements.PlanRight
             |> Ash.Query.filter(
               payment_id == ^source.payment_id and recipient_id == ^source.recipient_id
             )
             |> Ash.read!(authorize?: false)
  end

  defp list_accepted_refund(
         %{"page" => "1", "perPage" => "10", "reference" => ref},
         %{"reference" => ref} = accepted
       ),
       do: [accepted]

  defp list_accepted_refund(
         %{"page" => "1", "perPage" => "10", "transaction" => id},
         %{"transaction" => %{"id" => id}} = accepted
       ),
       do: [accepted]

  defp list_accepted_refund(_, _), do: []

  defp recover_in_fresh_beam(refund_id, intent_id, phase \\ "paystack_reconciliation") do
    {executable, arguments} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well221_refund_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        phase: phase,
        refund_id: refund_id,
        intent_id: intent_id
      })

    NewYou.Proof.P815Port.run(executable, arguments, payload, 60_000)
  end

  defp recover(id, listener) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn -> PaystackRefundDispatch.reconcile(id, listener) end)
    end)
    |> Task.await()
  end

  defp assert_signed_receipts(intent_id, refund, listener, before_fetch) do
    now = System.system_time(:second)
    key = :crypto.strong_rand_bytes(32)
    mode = {:v1, [key]}

    sign = fn body ->
      timestamp = Integer.to_string(now)
      hash = :crypto.mac(:hmac, :sha512, key, [timestamp, ".", body])
      ["t=#{timestamp},v1=local:#{Base.encode16(hash, case: :lower)}"]
    end

    processed = Jason.encode!(%{event: "refund.processed", data: refund})

    pending =
      Jason.encode!(%{event: "refund.pending", data: Map.put(refund, "status", "pending")})

    wrong_amount =
      Jason.encode!(%{event: "refund.processed", data: Map.update!(refund, "amount", &(&1 + 1))})

    wrong_environment =
      Jason.encode!(%{event: "refund.processed", data: Map.put(refund, "domain", "live")})

    assert {:error, :unauthenticated} =
             HostedPaymentEvidence.ingest_paystack_refund_fixture(
               processed,
               sign.(pending),
               mode,
               now
             )

    for body <- [wrong_amount, wrong_environment] do
      assert {:error, :unsupported} =
               HostedPaymentEvidence.ingest_paystack_refund_fixture(body, sign.(body), mode, now)
    end

    assert [:ok, :ok] =
             contend(fn ->
               HostedPaymentEvidence.ingest_paystack_refund_fixture(
                 processed,
                 sign.(processed),
                 mode,
                 now
               )
             end)

    for status <- ["pending", "processing", "needs-attention"] do
      body = Jason.encode!(%{event: "refund." <> status, data: Map.put(refund, "status", status)})

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_refund_fixture(body, sign.(body), mode, now)
    end

    receipts = refund_receipts(intent_id, :webhook)

    assert Enum.sort(Enum.map(receipts, & &1.status)) ==
             [:needs_attention, :pending, :processed, :processing]

    assert Enum.map(receipts, & &1.provider_refund_id) |> Enum.uniq() == [refund["id"]]
    assert %{state: :unresolved} = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    failed = Jason.encode!(%{event: "refund.failed", data: Map.put(refund, "status", "failed")})

    parent = self()
    header = sign.(failed)

    callback = fn ->
      result =
        Sandbox.unboxed_run(Repo, fn ->
          HostedPaymentEvidence.ingest_paystack_refund_fixture(failed, header, mode, now)
        end)

      send(parent, {:conflicting_receipt, result})
    end

    Agent.update(before_fetch, fn _ -> callback end)

    assert {:unresolved, :conflicting_signed_evidence} = recover(intent_id, listener)
    assert_received {:conflicting_receipt, :ok}

    assert Enum.sort(Enum.map(refund_receipts(intent_id, :webhook), & &1.status)) ==
             [:failed, :needs_attention, :pending, :processed, :processing]

    assert [%{status: :processed}] = refund_receipts(intent_id, :reconciliation)
  end

  defp refund_receipts(intent_id, source) do
    PaystackRefundReceipt
    |> Ash.Query.filter(intent_id == ^intent_id and source == ^source)
    |> Ash.read!(authorize?: false)
  end

  defp contend(operation), do: contend_pair(operation, operation)

  defp contend_pair(first_action, second_action) do
    parent = self()

    tasks = [start_contender(parent, first_action), start_contender(parent, second_action)]

    assert_receive {:ready, first, first_backend}, 2_000
    assert_receive {:ready, second, second_backend}, 2_000
    refute first_backend == second_backend
    send(first, :contend)
    send(second, :contend)
    Task.await_many(tasks)
  end

  defp start_contender(parent, operation) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn -> await_contender_start(parent, operation) end)
    end)
  end

  defp await_contender_start(parent, operation) do
    [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
    send(parent, {:ready, self(), backend})

    receive do
      :contend -> operation.()
    after
      2_000 -> flunk("refund contender did not receive the start signal")
    end
  end

  defp intent_attributes(source) do
    source =
      Map.put(source, :reference, Base.encode16(:crypto.strong_rand_bytes(16), case: :lower))

    assert {:ok, body} = PaystackCheckout.refund_request_body(source)

    attrs =
      Map.merge(source, %{
        authority_digest: :crypto.hash(:sha256, "synthetic proof authorization"),
        request_digest: :crypto.hash(:sha256, body)
      })

    {:ok, attrs, body}
  end

  defp record(attrs) do
    Ash.create(PaystackRefundIntent, attrs, action: :record_obligation, authorize?: false)
  end

  defp refute_source(credentials, id, component) do
    assert {:error, :refund_source_unavailable} = lookup(credentials, id, component)
  end

  defp lookup(credentials, id, component) do
    assert {:ok, {:lookup, result}} =
             Ash.transact(Purchase, fn ->
               {:lookup, PaystackRefundSource.locked(credentials, id, component)}
             end)

    result
  end
end
