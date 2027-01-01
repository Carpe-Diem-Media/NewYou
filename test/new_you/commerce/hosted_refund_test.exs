defmodule NewYou.Commerce.HostedRefundTest do
  use ExUnit.Case, async: false
  use Oban.Testing, repo: NewYou.Repo

  alias NewYou.Commerce
  alias NewYou.Entitlements
  alias NewYou.Repo
  alias NewYou.Commerce.{HostedCheckout, HostedCheckoutReceiver, HostedPaymentEvidence}
  alias NewYou.Commerce.{FixtureDispute, FixtureDisputeReceipt, FixtureDisputes}
  alias NewYou.Commerce.{OfferAdmission, VerifiedPayment}
  alias NewYou.Proof.{CommerceRecovery, FixtureFailure, FreshMix, P805, P815Port}
  alias NewYou.Privacy.SyntheticSuppression
  alias Ecto.Adapters.SQL.Sandbox

  import NewYou.Commerce.OfferFixtures

  require Ash.Query

  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
  @amount 47_500

  test "contending bundle reservations respect principal and an outstanding sibling keeps the case open" do
    alias NewYou.Identity.CommercialGrantFixture, as: Grants
    alias NewYou.Proof.P813HoldFixture

    P813HoldFixture.with_fixture(fn fixture ->
      with_paid_commercial_bundle(fn accepted, payment, payer, recipient, consequence, _tag ->
        case_id = accepted.purchase_id
        assert :ok = Commerce.deliver_fixture_components(consequence)
        issuer = P813HoldFixture.factor_member()

        approval =
          Grants.approve(
            case_id,
            payer.account_id,
            issuer,
            fixture.approver,
            :approve_finance_commercial_grant
          )

        Grants.step_up!(issuer)
        propose = Grants.issue!(issuer, approval, fixture.actor, :finance_correct_propose)
        check = Grants.issue!(issuer, approval, fixture.reviewer, :finance_correct_approve)
        apply = Grants.issue!(issuer, approval, fixture.actor, :finance_correct_apply)
        inspect_grant = Grants.issue!(issuer, approval, fixture.actor, :finance_inspect)
        maker = Grants.step_up!(fixture.actor)
        checker = Grants.step_up!(fixture.reviewer)
        assert :ok = NewYou.Privacy.allow_fixture_commercial_case(payer.account_id, case_id)

        approvals =
          for {component, amount} <- [plan: 34_900, assessment: 20_000] do
            assert {:ok, %{id: decision}} =
                     Commerce.propose_fixture_commercial_correction(maker, propose.id, %{
                       purchase_id: case_id,
                       payment_id: payment.id,
                       allocation: component,
                       amount_minor: amount,
                       reason: :unused_component
                     })

            assert {:ok, %{state: :approved}} =
                     Commerce.review_fixture_commercial_correction(
                       checker,
                       check.id,
                       decision,
                       :approve
                     )

            {component, decision}
          end
          |> Map.new()

        apply_component = fn component ->
          Commerce.apply_fixture_commercial_correction(maker, apply.id, approvals[component])
        end

        assert {{:ok, %{refund_id: plan_id}}, {:ok, %{refund_id: assessment_id}}} =
                 race_corrections(
                   :fixture_commercial_decision,
                   :obligation_written,
                   fn -> apply_component.(:plan) end,
                   fn -> apply_component.(:assessment) end
                 )

        assert {:error, :commercial_correction_unavailable} = apply_component.(:plan)
        assert {:error, :commercial_correction_unavailable} = apply_component.(:assessment)

        assert [%{id: ^assessment_id}, %{id: ^plan_id}] =
                 purchase_refunds(accepted) |> Enum.sort_by(& &1.allocation)

        plan = read_refund(plan_id)
        assessment = read_refund(assessment_id)
        assert plan.amount_minor + assessment.amount_minor == accepted.terms.amount_minor
        refute plan.reference == assessment.reference
        assert %{state: :owed, claim_id: nil} = assessment

        assert {:ok, receipt} =
                 Commerce.receive_fixture_commercial_settlement(
                   proof(%{
                     scope: :s3_commercial_settlement,
                     refund_id: plan.id,
                     purchase_id: case_id,
                     payment_id: payment.id,
                     amount_minor: plan.amount_minor,
                     currency: plan.currency,
                     allocation: :plan,
                     outcome: :processed
                   })
                 )

        assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
        assert :ok = Commerce.deliver_fixture_refund(plan.id)
        assert %{state: :processed} = read_refund(plan.id)

        assert {:ok, finance} =
                 Commerce.read_fixture_commercial_case(
                   maker,
                   case_id,
                   {:finance, inspect_grant.id}
                 )

        assert finance.correction_status == :owed
        assert finance.outstanding_amount_minor == assessment.amount_minor
        assert finance.right_status == %{plan: :ended, assessment: :available_unused}

        assert {:ok, %{correction_status: :owed}} =
                 Commerce.read_fixture_commercial_case(payer.credentials, case_id, :payer)

        assert {:ok, %{right_status: rights}} =
                 Commerce.read_fixture_commercial_case(recipient.credentials, case_id, :recipient)

        assert rights == finance.right_status

        with_signing_key(fn key ->
          assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
          assert %{id: dispute_id, state: :contested} = apply_dispute_receipts(payment)
          assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute_id)
        end)
      end)
    end)
  end

  for {component, amount} <- [plan: 34_900, assessment: 20_000] do
    test "staff correction of #{component} uses the accepted bundle allocation and recovers without staff authority" do
      component = unquote(component)
      amount = unquote(amount)
      alias NewYou.Identity.CommercialGrantFixture
      alias NewYou.Privacy
      alias NewYou.Proof.P813HoldFixture

      P813HoldFixture.with_fixture(fn fixture ->
        with_paid_commercial_bundle(fn accepted, payment, payer, recipient, consequence, tag ->
          case_id = accepted.purchase_id
          assert :ok = Commerce.deliver_fixture_components(consequence)

          assert {:ok, original_rights} =
                   Entitlements.fixture_purchase_rights(recipient.credentials, case_id)

          assert original_rights == %{plan: :held_unconsumed, assessment: :available_unused}

          repriced =
            publish!(:bundle, %{
              amount_minor: 56_900,
              plan_list_minor: 40_900,
              assessment_list_minor: 25_900
            })

          refute repriced.allocation_version == accepted.terms.allocation_version

          issuer = P813HoldFixture.factor_member()

          approval =
            CommercialGrantFixture.approve(
              case_id,
              payer.account_id,
              issuer,
              fixture.approver,
              :approve_finance_commercial_grant
            )

          CommercialGrantFixture.step_up!(issuer)
          maker = fixture.actor
          checker = fixture.reviewer

          propose =
            CommercialGrantFixture.issue!(issuer, approval, maker, :finance_correct_propose)

          check_maker =
            CommercialGrantFixture.issue!(issuer, approval, maker, :finance_correct_approve)

          check =
            CommercialGrantFixture.issue!(issuer, approval, checker, :finance_correct_approve)

          apply_maker =
            CommercialGrantFixture.issue!(issuer, approval, maker, :finance_correct_apply)

          apply_checker =
            CommercialGrantFixture.issue!(issuer, approval, checker, :finance_correct_apply)

          close = CommercialGrantFixture.issue!(issuer, approval, maker, :finance_close)
          reconcile = CommercialGrantFixture.issue!(issuer, approval, maker, :finance_reconcile)
          maker_credentials = CommercialGrantFixture.step_up!(maker)
          checker_credentials = CommercialGrantFixture.step_up!(checker)
          assert :ok = Privacy.allow_fixture_commercial_case(payer.account_id, case_id)

          request = %{
            purchase_id: case_id,
            payment_id: payment.id,
            allocation: component,
            amount_minor: amount,
            reason: :unused_component
          }

          denied = {:error, :commercial_correction_unavailable}

          assert denied ==
                   Commerce.propose_fixture_commercial_correction(
                     maker_credentials,
                     propose.id,
                     %{request | amount_minor: amount + 1_000}
                   )

          {:ok, %{id: expired_id}} =
            Commerce.propose_fixture_commercial_correction(maker_credentials, propose.id, request)

          {:ok, %{expires_at: deadline}} =
            Commerce.review_fixture_commercial_correction(
              checker_credentials,
              check.id,
              expired_id,
              :approve
            )

          assert DateTime.compare(deadline, check.expires_at) in [:lt, :eq]
          assert DateTime.diff(deadline, DateTime.utc_now(), :second) <= 86_400
          clock = {NewYou.Commerce.FixtureCommercialDecisions, :clock}
          Process.put(clock, deadline)

          try do
            assert denied ==
                     Commerce.apply_fixture_commercial_correction(
                       maker_credentials,
                       apply_maker.id,
                       expired_id
                     )
          after
            Process.delete(clock)
          end

          assert %{state: :expired, refund_id: nil} =
                   Ash.get!(Commerce.FixtureCommercialDecision, expired_id, authorize?: false)

          {:ok, %{id: revoked_id}} =
            Commerce.propose_fixture_commercial_correction(maker_credentials, propose.id, request)

          {:ok, %{state: :approved}} =
            Commerce.review_fixture_commercial_correction(
              checker_credentials,
              check.id,
              revoked_id,
              :approve
            )

          assert denied ==
                   race_staff_invalidation(
                     NewYou.Identity.IdentityGrant,
                     fn ->
                       assert {:ok, %{state: :revoked}} =
                                NewYou.Identity.revoke_fixture_commercial_grant(
                                  issuer.credentials,
                                  approval.id,
                                  check.id
                                )
                     end,
                     fn ->
                       Commerce.apply_fixture_commercial_correction(
                         maker_credentials,
                         apply_maker.id,
                         revoked_id
                       )
                     end
                   )

          assert %{state: :invalidated, refund_id: nil} =
                   Ash.get!(Commerce.FixtureCommercialDecision, revoked_id, authorize?: false)

          check =
            CommercialGrantFixture.issue!(issuer, approval, checker, :finance_correct_approve)

          checker_credentials = CommercialGrantFixture.step_up!(checker)

          assert {:ok, %{id: proposal_id, state: :proposed}} =
                   Commerce.propose_fixture_commercial_correction(
                     maker_credentials,
                     propose.id,
                     request
                   )

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     maker_credentials,
                     apply_maker.id,
                     proposal_id
                   )

          assert denied ==
                   Commerce.review_fixture_commercial_correction(
                     maker_credentials,
                     check_maker.id,
                     proposal_id,
                     :approve
                   )

          assert [] == purchase_refunds(accepted)

          assert {:ok, %{state: :approved}} =
                   Commerce.review_fixture_commercial_correction(
                     checker_credentials,
                     check.id,
                     proposal_id,
                     :approve
                   )

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     checker_credentials,
                     apply_checker.id,
                     proposal_id
                   )

          assert [] == purchase_refunds(accepted)

          P805.with_rejected_insert("evidence_obligations", fn reached? ->
            assert denied ==
                     Commerce.apply_fixture_commercial_correction(
                       maker_credentials,
                       apply_maker.id,
                       proposal_id
                     )

            assert reached?.()
          end)

          assert [] == purchase_refunds(accepted)

          results =
            race_staff_apply(fn ->
              Commerce.apply_fixture_commercial_correction(
                maker_credentials,
                apply_maker.id,
                proposal_id
              )
            end)

          assert [denied] == Enum.filter(results, &match?({:error, _}, &1))

          assert [{:ok, %{state: :applied, refund_id: refund_id}}] =
                   Enum.filter(results, &match?({:ok, _}, &1))

          assert [%{id: ^refund_id, state: :owed, amount_minor: ^amount, allocation: ^component}] =
                   purchase_refunds(accepted)

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     maker_credentials,
                     apply_maker.id,
                     proposal_id
                   )

          assert {:ok, %{refund_state: :owed, closed_at: nil}} =
                   Commerce.finish_fixture_commercial_correction(
                     maker_credentials,
                     reconcile.id,
                     proposal_id,
                     :reconcile
                   )

          assert denied ==
                   Commerce.finish_fixture_commercial_correction(
                     maker_credentials,
                     close.id,
                     proposal_id,
                     :close
                   )

          assert {:error, :refund_unavailable} =
                   Commerce.reserve_fixture_refund(payer.credentials, refund_id)

          assert {:ok, %{state: :revoked}} =
                   NewYou.Identity.revoke_fixture_commercial_grant(
                     issuer.credentials,
                     approval.id,
                     apply_maker.id
                   )

          settlement = %{
            scope: :s3_commercial_settlement,
            refund_id: refund_id,
            purchase_id: case_id,
            payment_id: payment.id,
            amount_minor: amount,
            currency: "ZAR",
            allocation: component,
            outcome: :processed
          }

          assert function_exported?(Commerce, :receive_fixture_commercial_settlement, 1)

          assert {:error, :refund_unavailable} =
                   Commerce.receive_fixture_commercial_settlement(
                     proof(%{settlement | amount_minor: amount - 1})
                   )

          assert {:ok, receipt_id} =
                   Commerce.receive_fixture_commercial_settlement(proof(settlement))

          assert {:ok, ^receipt_id} =
                   Commerce.receive_fixture_commercial_settlement(proof(settlement))

          assert :ok = Commerce.apply_fixture_refund_receipt(receipt_id)

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     maker_credentials,
                     apply_maker.id,
                     proposal_id
                   )

          unrelated_id = grant_unrelated_plan(payer, verified_party())
          unrelated = stored_plan_right(unrelated_id)
          assert %{state: :held_unconsumed} = unrelated
          rights = stored_component_rights(case_id, payment.id)
          target = Map.fetch!(rights, component)
          assert %{state: :held_unconsumed} = target

          prepare_commercial_refund_recovery(component, refund_id, target.id)
          run_recovery(refund_id, "acknowledge")

          # Read the durable target before any direct delivery or replay. The
          # participant projection can report :ended from processed money alone.
          assert %{state: :processed, acknowledged_at: %DateTime{}} =
                   recovered_refund = read_refund(refund_id)

          recovered_rights = Map.put(rights, component, %{target | state: :ended})
          assert stored_component_rights(case_id, payment.id) == recovered_rights
          assert stored_plan_right(unrelated_id) == unrelated

          assert Enum.any?(refund_delivery_jobs(refund_id), fn
                   [_, "completed", _, _] -> true
                   _ -> false
                 end)

          assert :ok = Commerce.deliver_fixture_refund(refund_id)
          assert :ok = Commerce.deliver_fixture_components(consequence)
          assert read_refund(refund_id) == recovered_refund
          assert stored_component_rights(case_id, payment.id) == recovered_rights
          assert stored_plan_right(unrelated_id) == unrelated

          assert {:ok, corrected_rights} =
                   Entitlements.fixture_purchase_rights(recipient.credentials, case_id)

          assert corrected_rights == Map.put(original_rights, component, :ended)

          refreshed_maker = CommercialGrantFixture.step_up!(maker)

          assert {:ok, %{refund_state: :processed, closed_at: %DateTime{}}} =
                   Commerce.finish_fixture_commercial_correction(
                     refreshed_maker,
                     close.id,
                     proposal_id,
                     :close
                   )

          assert [%{id: ^refund_id, state: :processed, acknowledged_at: %DateTime{}}] =
                   purchase_refunds(accepted)

          [sibling] = Map.keys(original_rights) -- [component]
          sibling_amount = accepted.terms.components[sibling].amount_minor

          replacement =
            CommercialGrantFixture.issue!(issuer, approval, maker, :finance_correct_apply)

          {:ok, %{id: withdrawn_id}} =
            Commerce.propose_fixture_commercial_correction(refreshed_maker, propose.id, %{
              request
              | allocation: sibling,
                amount_minor: sibling_amount
            })

          {:ok, %{state: :approved}} =
            Commerce.review_fixture_commercial_correction(
              checker_credentials,
              check.id,
              withdrawn_id,
              :approve
            )

          assert denied ==
                   race_staff_invalidation(
                     Privacy.FixtureCommercialPurpose,
                     fn ->
                       assert :ok =
                                Privacy.withdraw_fixture_commercial_case(
                                  payer.account_id,
                                  case_id
                                )
                     end,
                     fn ->
                       Commerce.apply_fixture_commercial_correction(
                         refreshed_maker,
                         replacement.id,
                         withdrawn_id
                       )
                     end
                   )

          assert %{state: :invalidated, refund_id: nil} =
                   Ash.get!(Commerce.FixtureCommercialDecision, withdrawn_id, authorize?: false)

          assert :ok =
                   SyntheticSuppression.suppress(
                     proof(%{scope: :completed_deletion, subject_id: recipient.account_id})
                   )

          assert :ok = Commerce.apply_hosted_payment_evidence(payment.fixture_receipt_id)

          assert {:error, :rights_unavailable} =
                   Entitlements.fixture_purchase_rights(recipient.credentials, case_id)

          refute_receive {^tag, "POST", "/refund", _, _}
          refute_receive {^tag, "GET", "/refund/" <> _, _, _}
        end)
      end)
    end
  end

  test "staff apply and a competing dispute preserve the one authoritative ordering" do
    for order <- [:dispute_first, :staff_first] do
      NewYou.Proof.P813HoldFixture.with_fixture(fn fixture ->
        with_paid_plan(fn accepted, payment, payer, _recipient, _listener, tag ->
          apply = approved_staff_plan_correction(fixture, accepted, payer, payment)

          with_signing_key(fn key ->
            exercise_staff_dispute_race(order, apply, accepted, payment, key)

            assert {:ok, %{dispute_statuses: [:contested]}} =
                     Commerce.read_fixture_commercial_case(
                       payer.credentials,
                       accepted.purchase_id,
                       :payer
                     )

            refute_receive {^tag, "POST", "/refund", _, _}
          end)
        end)
      end)
    end
  end

  test "distinct approved proposals compete for the same immutable source allocation" do
    with_staff_plan(fn accepted, _payment, _payer, recipient, tag, authority, request ->
      first = approve_staff_request(authority, request)
      second = approve_staff_request(authority, request)
      refute first == second
      denied = {:error, :commercial_correction_unavailable}

      assert {{:ok, %{refund_id: refund_id}}, ^denied} =
               race_corrections(
                 :fixture_commercial_decision,
                 :obligation_written,
                 fn -> apply_staff_request(authority, first) end,
                 fn -> apply_staff_request(authority, second) end
               )

      assert %{state: :applied, refund_id: ^refund_id} = staff_decision(first)
      assert %{state: :invalidated, refund_id: nil} = staff_decision(second)
      assert [%{id: ^refund_id, state: :owed, dispatchable?: false}] = purchase_refunds(accepted)

      assert {:ok, %{plan: :held_unconsumed}} =
               Entitlements.fixture_purchase_rights(recipient.credentials, accepted.purchase_id)

      refute_receive {^tag, "POST", "/refund", _, _}
    end)
  end

  test "payer refund authority and approved staff apply obey both Purchase lock orderings" do
    for order <- [:payer_first, :staff_first] do
      with_staff_plan(fn accepted, payment, payer, recipient, tag, authority, request ->
        decision = approve_staff_request(authority, request)
        apply = fn -> apply_staff_request(authority, decision) end
        payer_proof = proof(refund_fields(accepted, payment, payer, recipient))
        admit = fn -> Commerce.authorize_fixture_refund(payer.credentials, payer_proof) end

        case order do
          :payer_first ->
            assert {:error, :commercial_correction_unavailable} ==
                     race_staff_invalidation(
                       Commerce.Purchase,
                       fn ->
                         assert {:ok, %{dispatchable?: true}} = admit.()
                       end,
                       apply
                     )

            assert %{state: :invalidated, refund_id: nil} = staff_decision(decision)
            assert [%{state: :owed, dispatchable?: true}] = purchase_refunds(accepted)

          :staff_first ->
            assert {{:ok, %{refund_id: refund_id}}, {:ok, %{id: payer_refund_id}}} =
                     race_corrections(
                       :fixture_commercial_decision,
                       :obligation_written,
                       apply,
                       admit
                     )

            assert refund_id == payer_refund_id
            assert %{state: :applied, refund_id: ^refund_id} = staff_decision(decision)

            assert [%{id: ^refund_id, state: :owed, dispatchable?: false}] =
                     purchase_refunds(accepted)

            assert {:error, :refund_unavailable} =
                     Commerce.dispatch_fixture_refund(payer.credentials, refund_id)
        end

        assert {:ok, %{plan: :held_unconsumed}} =
                 Entitlements.fixture_purchase_rights(recipient.credentials, accepted.purchase_id)

        refute_receive {^tag, "POST", "/refund", _, _}
      end)
    end
  end

  test "explicit proposal withdrawal and staff apply obey both Purchase lock orderings" do
    for order <- [:withdraw_first, :staff_first] do
      with_staff_plan(fn accepted, _payment, _payer, _recipient, tag, authority, request ->
        decision = approve_staff_request(authority, request)
        apply = fn -> apply_staff_request(authority, decision) end

        withdraw = fn ->
          Commerce.review_fixture_commercial_correction(
            authority.maker,
            authority.propose.id,
            decision,
            :withdraw
          )
        end

        denied = {:error, :commercial_correction_unavailable}

        case order do
          :withdraw_first ->
            assert {{:ok, %{state: :withdrawn}}, ^denied} =
                     race_corrections(:fixture_commercial_decision, :withdrawn, withdraw, apply)

            assert %{state: :withdrawn, refund_id: nil} = staff_decision(decision)
            assert [] = purchase_refunds(accepted)

          :staff_first ->
            assert {{:ok, %{refund_id: refund_id}}, ^denied} =
                     race_corrections(
                       :fixture_commercial_decision,
                       :obligation_written,
                       apply,
                       withdraw
                     )

            assert %{state: :applied, refund_id: ^refund_id} = staff_decision(decision)
            assert [%{id: ^refund_id, state: :owed}] = purchase_refunds(accepted)
        end

        refute_receive {^tag, "POST", "/refund", _, _}
      end)
    end
  end

  test "operational closure waits for current qualified correction evidence on the same collection" do
    with_staff_plan([:finance_close], fn accepted,
                                         payment,
                                         _payer,
                                         recipient,
                                         _tag,
                                         authority,
                                         request ->
      decision = approve_staff_request(authority, request)
      assert {:ok, %{refund_id: refund_id}} = apply_staff_request(authority, decision)
      assert :ok = settle_plan_staff_refund(refund_id)
      assert %{state: :processed, acknowledged_at: %DateTime{}} = read_refund(refund_id)

      assert {:ok, %{plan: :ended}} =
               Entitlements.fixture_purchase_rights(recipient.credentials, accepted.purchase_id)

      with_signing_key(fn key ->
        receipt = receive_commercial_dispute(key, payment)
        assert :ok = Commerce.apply_fixture_dispute_receipt(receipt)
        assert %{id: dispute_id, state: :contested} = dispute_for_payment(payment)
        assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute_id)

        assert {:error, :commercial_correction_unavailable} =
                 close_staff_request(authority, decision)

        assert %{closed_at: nil} = staff_decision(decision)

        restored = %{dispute_data(payment) | revision: 2, outcome: "restored"}
        assert 202 == send_event(key, "fixture.dispute", restored)
        assert %{state: :restored} = apply_dispute_receipts(payment)
        assert {:ok, :none} = FixtureDisputes.correction_overlap(dispute_id)

        assert {:ok, %{closed_at: %DateTime{}, refund_state: :processed}} =
                 close_staff_request(authority, decision)
      end)
    end)
  end

  test "operational closure and competing evidence serialize in both Purchase lock orderings" do
    for order <- [:evidence_first, :closure_first] do
      with_staff_plan([:finance_close], fn _accepted,
                                           payment,
                                           _payer,
                                           _recipient,
                                           _tag,
                                           authority,
                                           request ->
        decision = approve_staff_request(authority, request)
        assert {:ok, %{refund_id: refund_id}} = apply_staff_request(authority, decision)
        assert :ok = settle_plan_staff_refund(refund_id)
        assert %{state: :processed, acknowledged_at: %DateTime{}} = read_refund(refund_id)

        with_signing_key(fn key ->
          close = fn -> close_staff_request(authority, decision) end

          dispute = fn ->
            send_event(key, "fixture.dispute", dispute_data(payment), track?: false)
          end

          assert_close_order(order, close, dispute, decision, key, payment)
        end)
      end)
    end
  end

  defp assert_close_order(:evidence_first, close, dispute, decision, _key, _payment) do
    assert {202, {:error, :commercial_correction_unavailable}} =
             race_corrections(:fixture_dispute, :receipt_written, dispute, close)

    assert %{closed_at: nil} = staff_decision(decision)
  end

  defp assert_close_order(:closure_first, close, dispute, decision, key, payment) do
    establish_unrelated_disputes(key, payment)

    assert {{:ok, %{closed_at: %DateTime{} = closed_at}}, 202} =
             race_corrections(:fixture_commercial_decision, :closed, close, dispute)

    assert %{id: dispute_id} = apply_dispute_receipts(payment)
    assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute_id)
    assert %{closed_at: ^closed_at} = staff_decision(decision)
    assert {:ok, %{closed_at: ^closed_at}} = close.()

    assert [_] =
             Enum.filter(
               commercial_decision_evidence(decision),
               &(&1.evidence_type == :fixture_commercial_correction_closed)
             )
  end

  defp establish_unrelated_disputes(key, primary) do
    original =
      Ash.get!(Commerce.HostedPaymentReceipt, primary.fixture_receipt_id, authorize?: false)

    excess_tx = large_provider_id()
    assert 202 == send_event(key, "charge.excess", charge_data(original.reference, excess_tx))

    assert [receipt] =
             Enum.filter(payment_receipts(original.reference), &(&1.transaction_id == excess_tx))

    assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

    excess =
      VerifiedPayment
      |> Ash.Query.filter(fixture_transaction_id == ^excess_tx)
      |> Ash.read_one!(authorize?: false)

    assert excess.purchase_id == primary.purchase_id
    assert 202 == send_event(key, "fixture.dispute", dispute_data(excess))
    assert %{state: :contested, allocation: :excess} = apply_dispute_receipts(excess)

    with_paid_plan(fn other, payment, _, _, _, _ ->
      refute other.purchase_id == primary.purchase_id
      assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
      assert %{state: :contested} = apply_dispute_receipts(payment)
    end)
  end

  test "an original Plan grant without a dispute waits for the recipient's security hold to clear" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, _payer, recipient, _, _ ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert is_nil(dispute_for_payment(payment))
        assert [] == dispute_receipts(payment)
        assert [] == purchase_refunds(accepted)

        held = place_recipient_hold(recipient.account_id)

        assert {:error, :delivery_unavailable} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, [^grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        refute payment_plan_right?(payment)

        release_recipient_hold(held)

        assert {:ok, %{id: right_id, state: :held_unconsumed, payment_id: payment_id}} =
                 Commerce.deliver_plan_payment_consequence(grant)

        assert payment_id == payment.id
        assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

        assert {:ok, %{id: ^right_id, state: :held_unconsumed}} =
                 Commerce.deliver_plan_payment_consequence(grant)

        assert [%{id: ^right_id, recipient_id: recipient_id, state: :held_unconsumed}] =
                 Entitlements.PlanRight
                 |> Ash.Query.filter(payment_id == ^payment.id and component == :plan)
                 |> Ash.read!(authorize?: false)

        assert recipient_id == recipient.account_id
      end)
    end)
  end

  test "late grants and dispute delivery both wait for the recipient's security hold to clear" do
    for order <- [:grant_first, :dispute_first] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(fn accepted, payment, _payer, recipient, _, _ ->
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

          with_signing_key(fn key ->
            data = dispute_data(payment)
            assert 202 == send_event(key, "fixture.dispute", data)
            dispute = apply_dispute_receipts(payment)
            assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

            held = place_recipient_hold(recipient.account_id)

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "restored"})

            assert %{state: :restored} = apply_dispute_receipts(payment)

            deliver_grant = fn -> Commerce.deliver_plan_payment_consequence(grant) end
            deliver_dispute = fn -> Commerce.deliver_fixture_dispute(dispute.id) end

            results =
              case order do
                :grant_first ->
                  {deliver_grant.(), deliver_dispute.()}

                :dispute_first ->
                  dispute_result = deliver_dispute.()
                  {deliver_grant.(), dispute_result}
              end

            assert {{:error, :delivery_unavailable}, {:error, :dispute_unavailable}} = results
            assert {:ok, [^grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
            refute payment_plan_right?(payment)
            assert {:error, :rights_unavailable} = Entitlements.plan_rights(recipient.credentials)

            release_recipient_hold(held)

            right =
              case order do
                :grant_first ->
                  assert {:ok, right} = deliver_grant.()
                  assert :ok = deliver_dispute.()
                  right

                :dispute_first ->
                  assert :ok = deliver_dispute.()
                  refute payment_plan_right?(payment)
                  assert {:ok, right} = deliver_grant.()
                  right
              end

            assert %{id: right_id, state: :held_unconsumed, payment_id: payment_id} = right
            assert payment_id == payment.id
            assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
            assert {:ok, %{id: ^right_id, state: :held_unconsumed}} = deliver_grant.()
            assert :ok = deliver_dispute.()
          end)
        end)
      end)
    end
  end

  defp payment_plan_right?(payment) do
    Entitlements.PlanRight
    |> Ash.Query.filter(payment_id == ^payment.id and component == :plan)
    |> Ash.exists?(authorize?: false)
  end

  defp place_recipient_hold(recipient_id) do
    account = Ash.get!(NewYou.Identity.Account, recipient_id, authorize?: false)

    Ash.update!(account, %{expected_hold_version: account.hold_version},
      action: :place_security_hold,
      authorize?: false
    )
  end

  defp release_recipient_hold(held) do
    Ash.update!(
      held,
      %{
        expected_hold_version: held.hold_version,
        hold_version: held.hold_version + 1,
        security_version: held.security_version + 1
      },
      action: :release_security_hold,
      authorize?: false
    )
  end

  defp assert_unrelated_status_denied(recipient, purchase_id) do
    for locale <- ["en", "af"] do
      response =
        :get
        |> Plug.Test.conn("/checkout/#{locale}/status/#{purchase_id}")
        |> Plug.Test.init_test_session(%{
          identity_session_id: recipient.credentials.session_id,
          identity_token: recipient.credentials.token
        })
        |> NewYouWeb.Endpoint.call([])

      assert response.status == 404
    end
  end

  test "approved checkout shows recipient correction status in both locales" do
    for terminal <- ["restored", "lost"] do
      P805.with_credential_fixture(fn ->
        payer = verified_party()
        recipient = verified_party()

        publish = fn ->
          {:ok, draft} = draft_offer(:plan)

          {:ok, _} =
            Commerce.OfferCatalogue.approve(
              approval(draft, %{
                disclosure_en_id: NewYouWeb.CheckoutCopy.disclosure_id(:plan, "en"),
                disclosure_af_id: NewYouWeb.CheckoutCopy.disclosure_id(:plan, "af")
              })
            )
        end

        with_checkout(
          payer,
          recipient,
          large_provider_id(),
          &default_refund_reply/2,
          fn accepted, reference, _, tag ->
            assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
            assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, _}
            purchase_id = accepted.purchase_id

            assert [payment] =
                     VerifiedPayment
                     |> Ash.Query.filter(purchase_id == ^purchase_id)
                     |> Ash.read!(authorize?: false)

            assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase_id)
            assert {:ok, _} = Commerce.deliver_plan_payment_consequence(grant)

            with_signing_key(fn key ->
              data = %{dispute_data(payment) | amount: accepted.terms.amount_minor}
              assert 202 == send_event(key, "fixture.dispute", data)
              dispute = apply_dispute_receipts(payment)
              assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
              assert_approved_correction_status(recipient, purchase_id, "suspended")

              assert 202 ==
                       send_event(key, "fixture.dispute", %{data | revision: 2, outcome: terminal})

              dispute = apply_dispute_receipts(payment)
              assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
              assert_approved_correction_status(recipient, purchase_id, terminal)
            end)
          end,
          publish
        )
      end)
    end
  end

  defp assert_approved_correction_status(recipient, purchase_id, suffix) do
    for locale <- ["en", "af"] do
      assert {:ok, message} =
               NewYouWeb.CheckoutCopy.fetch("commerce.entitlement.plan.#{suffix}", locale)

      response =
        :get
        |> Plug.Test.conn("/checkout/#{locale}/status/#{purchase_id}")
        |> Plug.Test.init_test_session(%{
          identity_session_id: recipient.credentials.session_id,
          identity_token: recipient.credentials.token
        })
        |> NewYouWeb.Endpoint.call([])

      assert response.status == 200
      escaped = Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(message))

      assert String.contains?(response.resp_body, escaped),
             "missing #{suffix} in #{locale} status"
    end
  end

  test "qualified disputes fence refund dispatch and converge the original right" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(grant)
        assert [%{id: original}] = plan_rights(recipient)

        assert {:ok, refund} =
                 request(
                   payer.credentials,
                   proof(refund_fields(accepted, payment, payer, recipient))
                 )

        assert {:ok, %{state: :reserved}} =
                 Commerce.reserve_fixture_refund(payer.credentials, refund.id)

        with_signing_key(fn key ->
          data = dispute_data(payment)
          assert 401 == send_event(key, "fixture.dispute", data, authenticated?: false)
          assert 401 == send_event(key, "fixture.dispute", data, modified?: true)

          for invalid <- [
                %{data | reference: String.duplicate("0", 32)},
                %{data | transaction: "17"},
                %{data | amount: @amount + 1},
                %{data | currency: "USD"},
                %{data | id: "099"},
                %{data | scope: "production"},
                %{data | outcome: "success"},
                Map.put(data, :health, "must never persist")
              ] do
            assert 400 == send_event(key, "fixture.dispute", invalid)
          end

          P805.with_rejected_insert("commerce_fixture_dispute_receipts", fn reached? ->
            assert 503 == send_event(key, "fixture.dispute", data)
            assert reached?.()
          end)

          assert 202 == send_event(key, "fixture.dispute", data)
          assert 202 == send_event(key, "fixture.dispute", data)
          assert [_one] = dispute_receipts(payment)

          refute FixtureDispute
                 |> Ash.Query.filter(payment_id == ^payment.id)
                 |> Ash.exists?(authorize?: false)

          assert {:error, :refund_unavailable} =
                   Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

          dispute = apply_dispute_receipts(payment)
          assert dispute.state == :contested
          assert [] = plan_rights(recipient)

          assert {:error, :refund_unavailable} =
                   Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

          refute_received {^tag, "POST", "/refund", _, _}
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

          assert %{state: :suspended} =
                   Ash.get!(NewYou.Entitlements.PlanRight, original, authorize?: false)

          assert_unrelated_status_denied(recipient, accepted.purchase_id)

          assert 202 ==
                   send_event(key, "fixture.dispute", %{
                     data
                     | revision: 3,
                       outcome: "under_review"
                   })

          assert 202 ==
                   send_event(key, "fixture.dispute", %{
                     data
                     | revision: 2,
                       outcome: "awaiting_feedback"
                   })

          assert %{state: :under_review, revision: 3} = apply_dispute_receipts(payment)

          assert 202 ==
                   send_event(key, "fixture.dispute", %{data | revision: 4, outcome: "restored"})

          assert %{state: :restored} = apply_dispute_receipts(payment)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [%{id: ^original}] = plan_rights(recipient)
          assert_unrelated_status_denied(recipient, accepted.purchase_id)
          assert 202 == send_event(key, "fixture.dispute", %{data | revision: 5, outcome: "lost"})
          assert %{state: :restored, conflict?: true} = apply_dispute_receipts(payment)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [] = plan_rights(recipient)

          assert %{state: :reserved, amount_minor: @amount, claim_id: nil} =
                   read_refund(refund.id)
        end)
      end)
    end)
  end

  test "a final loss before component delivery preserves the unrelated Assessment component" do
    alias NewYou.Proof.P813HoldFixture
    parent = self()

    P813HoldFixture.with_fixture(fn _fixture ->
      with_paid_commercial_bundle(fn accepted, payment, _payer, _recipient, consequence, _tag ->
        dispute =
          Ash.create!(
            FixtureDispute,
            %{
              dispute_id: large_provider_id(payment.id),
              payment_id: payment.id,
              purchase_id: accepted.purchase_id,
              amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, :plan),
              allocation: :plan,
              state: :lost,
              revision: 1,
              verify_after: DateTime.utc_now()
            },
            action: :bind,
            authorize?: false
          )

        assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

        # A Plan-only final loss leaves the accepted Assessment component
        # independently eligible for its TEST right.
        result = Commerce.deliver_fixture_components(consequence)

        if result == :ok do
          fulfilled = Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)
          replay = Commerce.deliver_fixture_components(consequence)
          fulfilled_after = Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)

          rights =
            Entitlements.PlanRight
            |> Ash.Query.filter(payment_id == ^payment.id)
            |> Ash.read!(authorize?: false)

          send(parent, {:final_loss_delivery, result, replay, fulfilled, fulfilled_after, rights})
        else
          send(parent, {:final_loss_delivery, result})
        end
      end)
    end)

    assert_receive message when elem(message, 0) == :final_loss_delivery

    assert {:final_loss_delivery, result, replay, fulfilled, fulfilled_after, rights} = message
    assert result == :ok
    assert %DateTime{} = fulfilled.fulfilled_at
    assert replay == :ok
    assert fulfilled_after == fulfilled
    assert [%{component: :assessment, state: :held_unconsumed}] = rights
  end

  test "a lost hosted bundle ends its held Plan before delivery without activating Assessment" do
    alias NewYou.Proof.P813HoldFixture

    P813HoldFixture.with_fixture(fn _fixture ->
      with_paid_commercial_bundle(fn accepted, payment, _payer, recipient, consequence, _tag ->
        plan =
          Ash.create!(
            Entitlements.PlanRight,
            %{
              purchase_id: accepted.purchase_id,
              payment_id: payment.id,
              recipient_id: recipient.account_id,
              component: :plan
            },
            action: :grant,
            authorize?: false
          )

        _dispute =
          Ash.create!(
            FixtureDispute,
            %{
              dispute_id: large_provider_id(payment.id),
              payment_id: payment.id,
              purchase_id: accepted.purchase_id,
              amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, :plan),
              allocation: :plan,
              state: :lost,
              revision: 1,
              verify_after: DateTime.utc_now()
            },
            action: :bind,
            authorize?: false
          )

        assert {:ok, {:ok, resolution_id}} =
                 Ash.transact(NewYou.Commerce.Purchase, fn ->
                   Entitlements.apply_hosted_fixture_components(consequence)
                 end)

        assert %{state: :ended} = Ash.get!(Entitlements.PlanRight, plan.id, authorize?: false)

        assessment_rights =
          Entitlements.PlanRight
          |> Ash.Query.filter(payment_id == ^payment.id and component == :assessment)
          |> Ash.read!(authorize?: false)

        assert [%{component: :assessment, payment_id: payment_id}] = assessment_rights
        assert payment_id == payment.id

        after_first_delivery =
          Entitlements.PlanRight
          |> Ash.Query.filter(payment_id == ^payment.id)
          |> Ash.read!(authorize?: false)

        replay =
          Ash.transact(NewYou.Commerce.Purchase, fn ->
            Entitlements.apply_hosted_fixture_components(consequence)
          end)

        assert {:ok, {:ok, ^resolution_id}} = replay

        assert after_first_delivery ==
                 Entitlements.PlanRight
                 |> Ash.Query.filter(payment_id == ^payment.id)
                 |> Ash.read!(authorize?: false)

        assert :ok = Commerce.deliver_fixture_components(consequence)

        assert %{state: :reconciled, resolution_id: assessment_id} =
                 Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id, authorize?: false)

        assert assessment_id == hd(assessment_rights).id
        refute assessment_id == consequence

        consequence_after_first =
          Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)

        assert %DateTime{} = consequence_after_first.fulfilled_at
        assert :ok = Commerce.deliver_fixture_components(consequence)

        assert consequence_after_first ==
                 Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)
      end)
    end)
  end

  test "restored hosted bundle delivery is withheld when either party is privacy-suppressed" do
    alias NewYou.Proof.P813HoldFixture
    parent = self()

    for suppressed_party <- [:payer, :recipient] do
      P813HoldFixture.with_fixture(fn _fixture ->
        with_paid_commercial_bundle(fn accepted, payment, payer, recipient, consequence, _tag ->
          dispute =
            Ash.create!(
              FixtureDispute,
              %{
                dispute_id: large_provider_id(payment.id),
                payment_id: payment.id,
                purchase_id: accepted.purchase_id,
                amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, :plan),
                allocation: :plan,
                state: :restored,
                revision: 1,
                verify_after: DateTime.utc_now()
              },
              action: :bind,
              authorize?: false
            )

          assert {:ok, :restore} = Commerce.FixtureDisputes.right_effect(payment.id, :plan)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

          subject = if suppressed_party == :payer, do: payer, else: recipient

          assert :ok =
                   SyntheticSuppression.suppress(
                     proof(%{
                       scope: :completed_deletion,
                       subject_id: subject.account_id
                     })
                   )

          delivery_result = Commerce.deliver_fixture_components(consequence)

          rights =
            Entitlements.PlanRight
            |> Ash.Query.filter(payment_id == ^payment.id)
            |> Ash.read!(authorize?: false)

          admission =
            Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id, authorize?: false)

          consequence_state =
            Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)

          fixture_effect = Commerce.FixtureDisputes.right_effect(payment.id, :plan)

          restore_guard =
            Ash.transact(NewYou.Commerce.Purchase, fn ->
              Commerce.paystack_dispute_restore_clear_locked?(payment.id)
            end)

          send(
            parent,
            {:restored_bundle_delivery, suppressed_party, delivery_result, rights, admission,
             consequence_state, fixture_effect, restore_guard}
          )
        end)
      end)

      assert_receive {:restored_bundle_delivery, ^suppressed_party, delivery_result, rights,
                      admission, consequence_state, fixture_effect, restore_guard}

      assert fixture_effect == {:ok, :restore}
      assert match?({:error, _}, restore_guard)

      assert delivery_result == {:error, :delivery_unavailable},
             "#{suppressed_party} suppression returned #{inspect(delivery_result)}"

      assert rights == []
      assert %{state: :paid, resolution_id: nil} = admission
      assert %{fulfilled_at: nil} = consequence_state
    end
  end

  test "a processed Plan-only refund ends Plan and preserves Assessment delivery" do
    alias NewYou.Proof.P813HoldFixture

    P813HoldFixture.with_fixture(fn _fixture ->
      with_paid_commercial_bundle(fn accepted, payment, payer, recipient, consequence, _tag ->
        component_amount = accepted.terms.components.plan.amount_minor

        authorization =
          refund_fields(accepted, payment, payer, recipient)
          |> Map.put(:amount_minor, component_amount)

        assert {:ok, refund} =
                 Commerce.authorize_fixture_refund(payer.credentials, proof(authorization))

        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, refund.id)
        assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

        with_signing_key(fn key ->
          evidence = refund_data(refund) |> Map.put(:amount, component_amount)
          assert 202 == send_evidence(key, evidence, "processed")
          process_evidence(refund.reference)
        end)

        assert %{state: :processed} = read_refund(refund.id)
        assert :ok = Commerce.deliver_fixture_refund(refund.id)
        assert :ok = Commerce.deliver_fixture_components(consequence)

        plan_rights = stored_component_rights(accepted.purchase_id, payment.id)
        assert %{assessment: %{state: :held_unconsumed} = assessment} = plan_rights

        plan_state_ok? =
          case Map.get(plan_rights, :plan) do
            nil -> true
            %{state: :ended} -> true
            _ -> false
          end

        assert plan_state_ok?

        assert %{state: :reconciled, resolution_id: assessment_id} =
                 Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id, authorize?: false)

        assert assessment_id == assessment.id

        assert %{fulfilled_at: %DateTime{}} =
                 Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)

        assert :ok = Commerce.deliver_fixture_components(consequence)
        assert stored_component_rights(accepted.purchase_id, payment.id) == plan_rights
      end)
    end)
  end

  test "hosted component acknowledgement rejects a payment consequence as Assessment resolution" do
    alias NewYou.Proof.P813HoldFixture

    P813HoldFixture.with_fixture(fn _fixture ->
      with_paid_commercial_bundle(fn accepted, _payment, _payer, _recipient, consequence, _tag ->
        assert {:ok, {:ok, assessment_id}} =
                 Ash.transact(NewYou.Commerce.Purchase, fn ->
                   Entitlements.apply_hosted_fixture_components(consequence)
                 end)

        assert {:error, _} =
                 Ash.transact(NewYou.Commerce.Purchase, fn ->
                   {:ok, source} = Commerce.locked_hosted_component_source(consequence)

                   Commerce.AssessmentAdmissions.acknowledge_hosted_components(
                     source,
                     consequence
                   )
                 end)

        assert assessment_id != consequence

        assert %{state: :paid, resolution_id: nil} =
                 Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id, authorize?: false)

        assert %{fulfilled_at: nil} =
                 Ash.get!(Commerce.PaymentConsequence, consequence, authorize?: false)
      end)
    end)
  end

  test "an outstanding grant uses current dispute truth and cannot resurrect a lost right" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, _payer, recipient, _, _ ->
        with_signing_key(fn key ->
          data = dispute_data(payment)
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert 202 == send_event(key, "fixture.dispute", data)
          dispute = apply_dispute_receipts(payment)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

          assert {:ok, %{id: id, state: :suspended}} =
                   Commerce.deliver_plan_payment_consequence(grant)

          assert [] = plan_rights(recipient)

          assert 202 == send_event(key, "fixture.dispute", %{data | revision: 4, outcome: "lost"})

          assert 202 ==
                   send_event(key, "fixture.dispute", %{
                     data
                     | revision: 2,
                       outcome: "awaiting_feedback"
                   })

          assert %{state: :lost} = apply_dispute_receipts(payment)

          assert 202 ==
                   send_event(key, "fixture.dispute", %{data | revision: 5, outcome: "restored"})

          assert %{state: :lost, conflict?: true} = apply_dispute_receipts(payment)

          cut_work(:fixture_dispute, :entitlements_committed, fn ->
            Commerce.deliver_fixture_dispute(dispute.id)
          end)

          assert %{state: :ended} = Ash.get!(NewYou.Entitlements.PlanRight, id, authorize?: false)
          assert {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(grant)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [] = plan_rights(recipient)
          assert Ash.get!(VerifiedPayment, payment.id, authorize?: false) == payment
        end)
      end)
    end)
  end

  test "partial loss retains financial evidence without inferring a component" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _, _ ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: id}} = Commerce.deliver_plan_payment_consequence(grant)

        assert {:ok, refund} =
                 request(
                   payer.credentials,
                   proof(refund_fields(accepted, payment, payer, recipient))
                 )

        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, refund.id)
        assert {:ok, claimed} = Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

        with_signing_key(fn key ->
          data = %{dispute_data(payment) | amount: 24_900, outcome: "lost"}
          assert 202 == send_event(key, "fixture.dispute", data)

          assert %{state: :lost, allocation: :unallocated, amount_minor: 24_900} =
                   dispute =
                   apply_dispute_receipts(payment)

          assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [%{id: ^id}] = plan_rights(recipient)

          assert 202 == send_evidence(key, refund_data(refund), "processed")
          process_evidence(refund.reference)
          assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)

          assert %{state: :processed, claim_id: claim_id, amount_minor: @amount} =
                   read_refund(refund.id)

          assert claim_id == claimed.claim_id
          assert :ok = Commerce.deliver_fixture_refund(refund.id)
          assert [] = plan_rights(recipient)
        end)
      end)
    end)
  end

  test "payment restoration rechecks a verified refund, deletion and current access posture" do
    for block <- [:refund, :ambiguous_refund, :deletion, :security_hold] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(fn accepted, payment, payer, recipient, _, _ ->
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert {:ok, %{id: id}} = Commerce.deliver_plan_payment_consequence(grant)

          refund =
            if block in [:refund, :ambiguous_refund] do
              assert {:ok, owed} =
                       request(
                         payer.credentials,
                         proof(refund_fields(accepted, payment, payer, recipient))
                       )

              assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
              assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
              owed
            end

          with_signing_key(fn key ->
            data = dispute_data(payment)
            assert 202 == send_event(key, "fixture.dispute", data)
            dispute = apply_dispute_receipts(payment)
            assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

            assert %{state: :suspended} =
                     Ash.get!(NewYou.Entitlements.PlanRight, id, authorize?: false)

            case block do
              :refund ->
                assert 202 == send_evidence(key, refund_data(refund), "processed")
                process_evidence(refund.reference)

              :ambiguous_refund ->
                assert %{state: :unresolved, claim_id: claim} = read_refund(refund.id)
                assert is_binary(claim)

              :deletion ->
                assert :ok =
                         SyntheticSuppression.suppress(
                           proof(%{scope: :completed_deletion, subject_id: recipient.account_id})
                         )

              :security_hold ->
                account =
                  Ash.get!(NewYou.Identity.Account, recipient.account_id, authorize?: false)

                assert {:ok, _} =
                         Ash.update(account, %{expected_hold_version: account.hold_version},
                           action: :place_security_hold,
                           authorize?: false
                         )
            end

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "restored"})

            assert %{state: :restored, effect_version: version} = apply_dispute_receipts(payment)

            if block == :ambiguous_refund do
              assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)
            end

            if block == :security_hold do
              assert {:error, :dispute_unavailable} = Commerce.deliver_fixture_dispute(dispute.id)

              assert Ash.get!(FixtureDispute, dispute.id, authorize?: false).acknowledged_version <
                       version
            else
              assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
              assert [] = plan_rights(recipient)
            end

            expected = if block == :refund, do: :ended, else: :suspended

            assert %{state: ^expected} =
                     Ash.get!(NewYou.Entitlements.PlanRight, id, authorize?: false)
          end)
        end)
      end)
    end
  end

  test "dispute receipt and consequence telemetry exclude source canaries on committed and failed SQL paths" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn _accepted, payment, _payer, _, _, _ ->
        with_signing_key(fn key ->
          data = dispute_data(payment)
          needles = [data.reference, data.transaction, data.id, payment.id]

          P805.with_rejected_insert("commerce_fixture_dispute_receipts", fn reached? ->
            assert :clean ==
                     observe_restricted_metadata(
                       needles ++ [key],
                       fn ->
                         assert 503 == send_event(key, "fixture.dispute", data)
                       end,
                       :failed_dispute_receipt
                     )

            assert reached?.()
          end)

          assert :clean ==
                   observe_restricted_metadata(
                     needles ++ [key],
                     fn ->
                       assert 202 == send_event(key, "fixture.dispute", data)
                     end,
                     :committed_dispute_receipt
                   )

          assert [receipt] = dispute_receipts(payment)

          assert :clean ==
                   observe_restricted_metadata(
                     needles ++ [key],
                     fn ->
                       assert :ok = Commerce.apply_fixture_dispute_receipt(receipt.id)
                     end,
                     :qualified_dispute_receipt
                   )

          dispute = apply_dispute_receipts(payment)

          assert :clean ==
                   observe_restricted_metadata(
                     needles ++ [key],
                     fn ->
                       assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
                     end,
                     :dispute_effect
                   )
        end)
      end)
    end)
  end

  test "known dispute read recovers missing work after a capped reservation and evidence failure" do
    P805.with_credential_fixture(fn ->
      reply_data = start_supervised!({Agent, fn -> nil end})

      reply = fn conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{data: Agent.get(reply_data, & &1)})
      end

      with_paid_plan(reply, fn accepted, payment, _payer, recipient, _, tag ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

        with_signing_key(fn key ->
          data = dispute_data(payment)
          read_path = "/__test/dispute/#{data.id}"
          assert 202 == send_event(key, "fixture.dispute", data)
          assert [receipt] = dispute_receipts(payment)

          cut_work(:fixture_dispute, :commerce_committed, fn ->
            Commerce.apply_fixture_dispute_receipt(receipt.id)
          end)

          dispute = apply_dispute_receipts(payment)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [] = plan_rights(recipient)
          make_dispute_due(dispute.id, 5)

          cut_work(:fixture_dispute, :read_reserved, fn ->
            FixtureDisputes.read_due(dispute.id)
          end)

          assert %{verify_round: 6} = Ash.get!(FixtureDispute, dispute.id, authorize?: false)
          refute_received {^tag, "GET", ^read_path, _, _}

          make_dispute_due(dispute.id, 6)
          Agent.update(reply_data, fn _ -> %{data | revision: 2, outcome: "restored"} end)

          P805.with_rejected_insert("commerce_fixture_dispute_receipts", fn reached? ->
            assert %{discard: 1, queues_not_drained: []} =
                     AshOban.Test.schedule_and_run_triggers({FixtureDispute, :read_due})

            assert reached?.()
            assert_receive {^tag, "GET", ^read_path, _, _}
          end)

          assert [^receipt] = Enum.map(dispute_receipts(payment), &%{&1 | state: :pending})

          refute_enqueued(
            worker: NewYou.Commerce.Workers.ReadFixtureDispute,
            args: %{"primary_key" => %{"id" => dispute.id}}
          )

          make_dispute_due(dispute.id, 6)

          {executable, arguments} =
            FreshMix.command(["run", "--no-compile", "test/proof/well223_dispute_restart.exs"])

          payload = Jason.encode!(%{id: dispute.id})
          diagnostic = P815Port.run(executable, arguments, payload, 60_000)
          assert_receive {^tag, "GET", ^read_path, _, _}
          assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} = diagnostic
          refute_received {^tag, "GET", ^read_path, _, _}
          assert [%{id: ^right_id}] = plan_rights(recipient)
        end)
      end)
    end)
  end

  test "refund and dispute serialize both orders on independent PostgreSQL writers" do
    for winner <- [:dispute, :refund] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(fn accepted, payment, payer, recipient, _, tag ->
          assert {:ok, refund} =
                   request(
                     payer.credentials,
                     proof(refund_fields(accepted, payment, payer, recipient))
                   )

          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, refund.id)

          with_signing_key(fn key ->
            dispute = fn ->
              send_event(key, "fixture.dispute", dispute_data(payment), track?: false)
            end

            dispatch = fn -> Commerce.dispatch_fixture_refund(payer.credentials, refund.id) end

            case winner do
              :dispute ->
                assert {202, {:error, :refund_unavailable}} =
                         race_corrections(:fixture_dispute, :receipt_written, dispute, dispatch)

                refute_received {^tag, "POST", "/refund", _, _}
                assert %{claim_id: nil, state: :reserved} = read_refund(refund.id)

                assert {:ok, :refund_owed} =
                         FixtureDisputes.correction_overlap(apply_dispute_receipts(payment).id)

              :refund ->
                assert {{:ok, %{state: :unresolved, claim_id: claim}}, 202} =
                         race_corrections(:fixture_refund, :claim_written, dispatch, dispute)

                assert_receive {^tag, "POST", "/refund", _, _}

                assert {:ok, %{claim_id: ^claim}} =
                         Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

                refute_received {^tag, "POST", "/refund", _, _}

                assert {:ok, :unresolved} =
                         FixtureDisputes.correction_overlap(apply_dispute_receipts(payment).id)
            end
          end)
        end)
      end)
    end
  end

  test "a later pinned read can confirm either retained terminal outcome across a restart" do
    reply_data = start_supervised!({Agent, fn -> nil end})

    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{data: Agent.get(reply_data, & &1)})
    end

    for {terminal, contrary, right_state} <- [
          {:restored, :lost, :held_unconsumed},
          {:lost, :restored, :ended}
        ] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(reply, fn accepted, payment, payer, recipient, _, tag ->
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

          assert {:ok, refund} =
                   request(
                     payer.credentials,
                     proof(refund_fields(accepted, payment, payer, recipient))
                   )

          assert {:ok, %{state: :reserved}} =
                   Commerce.reserve_fixture_refund(payer.credentials, refund.id)

          with_signing_key(fn key ->
            data = dispute_data(payment)
            read_path = "/__test/dispute/#{data.id}"
            retained = Atom.to_string(terminal)
            opposite = Atom.to_string(contrary)

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 2, outcome: retained})

            dispute = apply_dispute_receipts(payment)
            assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 1, outcome: opposite})

            assert %{state: ^terminal, conflict?: true} = apply_dispute_receipts(payment)

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 4, outcome: opposite})

            assert %{state: ^terminal, conflict?: true, effect_version: conflict_version} =
                     apply_dispute_receipts(payment)

            assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
            assert [] = plan_rights(recipient)
            interim = if terminal == :restored, do: :suspended, else: :ended

            assert %{state: ^interim} =
                     Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

            assert {:error, :refund_unavailable} =
                     Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

            refute_received {^tag, "POST", "/refund", _, _}

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 6, outcome: retained})

            assert %{conflict?: true} = apply_dispute_receipts(payment)

            for observation <- [
                  %{data | revision: 4, outcome: retained},
                  %{data | revision: 7, outcome: opposite},
                  %{data | revision: 6, outcome: retained},
                  %{data | revision: 8, outcome: retained, reference: String.duplicate("0", 32)}
                ] do
              set_due_dispute_reply(dispute.id, reply_data, observation)
              assert :ok = FixtureDisputes.read_due(dispute.id)
              assert_receive {^tag, "GET", ^read_path, _, _}

              assert %{state: ^terminal, conflict?: true, effect_version: ^conflict_version} =
                       Ash.get!(FixtureDispute, dispute.id, authorize?: false)
            end

            set_due_dispute_reply(dispute.id, reply_data, %{data | revision: 8, outcome: retained})

            {executable, arguments} =
              FreshMix.command(["run", "--no-compile", "test/proof/well223_dispute_restart.exs"])

            diagnostic =
              P815Port.run(
                executable,
                arguments,
                Jason.encode!(%{id: dispute.id, terminal: retained}),
                60_000
              )

            assert_receive {^tag, "GET", ^read_path, _, _}

            assert %{
                     state: ^terminal,
                     conflict?: false,
                     revision: 8,
                     effect_version: effect,
                     acknowledged_version: effect
                   } = Ash.get!(FixtureDispute, dispute.id, authorize?: false)

            assert effect == conflict_version + 1
            assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} = diagnostic

            assert %{state: ^right_state} =
                     Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

            assert_unrelated_status_denied(recipient, accepted.purchase_id)

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 3, outcome: opposite})

            assert %{state: ^terminal, conflict?: false, effect_version: ^effect} =
                     apply_dispute_receipts(payment)

            assert Enum.frequencies_by(dispute_receipts(payment), & &1.state) ==
                     %{applied: 2, conflict: 3, stale: 4}

            assert %{claim_id: nil, state: :reserved, amount_minor: @amount} =
                     read_refund(refund.id)

            assert {:ok, clear?} =
                     NewYou.Commerce.FixtureCorrectionSource.transact(fn ->
                       {:ok, %NewYou.Commerce.Purchase{}} =
                         NewYou.Commerce.FixtureCorrectionSource.lock_purchase(
                           accepted.purchase_id
                         )

                       {:ok, clear?} = FixtureDisputes.refund_clear?(payment.id)
                       clear?
                     end)

            assert clear? == (terminal == :restored)
            refute_received {^tag, "POST", "/refund", _, _}
          end)
        end)
      end)
    end
  end

  test "a stale read token does not erase a committed opposing revision" do
    reply_data = start_supervised!({Agent, fn -> nil end})
    reply = fn conn, _ -> dispute_read_response(conn, Agent.get(reply_data, & &1)) end

    P805.with_credential_fixture(fn ->
      with_paid_plan(reply, fn accepted, payment, _, recipient, _, tag ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

        with_signing_key(fn key ->
          data = dispute_data(payment)

          assert 202 ==
                   send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "restored"})

          dispute = apply_dispute_receipts(payment)
          assert 202 == send_event(key, "fixture.dispute", %{data | revision: 3, outcome: "lost"})
          assert %{conflict?: true} = apply_dispute_receipts(payment)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

          set_due_dispute_reply(dispute.id, reply_data, %{data | revision: 10, outcome: "lost"})

          with_paused_dispute_read(dispute.id, fn ->
            # A later lease supersedes the committed read before its worker classifies it.
            set_due_dispute_reply(dispute.id, reply_data, :miss)
            assert :ok = FixtureDisputes.read_due(dispute.id)
          end)

          assert Enum.any?(dispute_receipts(payment), fn receipt ->
                   receipt.source == :read and receipt.revision == 10 and receipt.state == :stale
                 end)

          for revision <- [4, 10] do
            set_due_dispute_reply(dispute.id, reply_data, %{
              data
              | revision: revision,
                outcome: "restored"
            })

            assert :ok = FixtureDisputes.read_due(dispute.id)
            assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

            assert %{state: :suspended} =
                     Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

            assert {:ok, false} = dispute_refund_clear(accepted.purchase_id, payment.id)
          end

          set_due_dispute_reply(dispute.id, reply_data, %{
            data
            | revision: 11,
              outcome: "restored"
          })

          {executable, arguments} =
            FreshMix.command(["run", "--no-compile", "test/proof/well223_dispute_restart.exs"])

          assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} =
                   P815Port.run(executable, arguments, Jason.encode!(%{id: dispute.id}), 60_000)

          assert %{state: :restored, revision: 11, conflict?: false} =
                   Ash.get!(FixtureDispute, dispute.id, authorize?: false)

          assert [%{id: ^right_id, state: :held_unconsumed}] = plan_rights(recipient)
          assert {:ok, true} = dispute_refund_clear(accepted.purchase_id, payment.id)
          refute_received {^tag, "POST", "/refund", _, _}
        end)
      end)
    end)
  end

  test "committed contradictory terminal receipts keep the right suspended in both worker orders" do
    reply_data = start_supervised!({Agent, fn -> nil end})
    reply = fn conn, _ -> dispute_read_response(conn, Agent.get(reply_data, & &1)) end

    for initial <- [:under_review, :unbound], first <- [:lost, :restored] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(reply, fn accepted, payment, _, recipient, _, _ ->
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

          with_signing_key(fn key ->
            data = dispute_data(payment)

            if initial == :under_review do
              assert 202 == send_event(key, "fixture.dispute", %{data | outcome: "under_review"})
              dispute = apply_dispute_receipts(payment)
              assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
            end

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "lost"})

            assert 202 ==
                     send_event(key, "fixture.dispute", %{data | revision: 3, outcome: "restored"})

            pending = Enum.filter(dispute_receipts(payment), &(&1.state == :pending))

            assert {[first_receipt], [second_receipt]} =
                     Enum.split_with(pending, &(&1.outcome == first))

            for receipt <- [first_receipt, second_receipt] do
              assert :ok = Commerce.apply_fixture_dispute_receipt(receipt.id)
              state = if initial == :unbound, do: :unresolved, else: initial

              assert {:ok, %{id: id, state: ^state, conflict?: true}} =
                       FixtureDisputes.read_identity(data.id)

              assert :ok = Commerce.deliver_fixture_dispute(id)
              assert [] = plan_rights(recipient)

              assert %{state: :suspended} =
                       Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

              assert {:ok, false} = dispute_refund_clear(accepted.purchase_id, payment.id)
            end

            assert %{state: :conflict} =
                     Ash.get!(FixtureDisputeReceipt, first_receipt.id, authorize?: false)

            assert {:ok, %{id: id}} = FixtureDisputes.read_identity(data.id)

            # Equal-revision evidence cannot adjudicate the worker conflict.
            set_due_dispute_reply(id, reply_data, %{data | revision: 3, outcome: "lost"})
            assert :ok = FixtureDisputes.read_due(id)
            assert {:ok, %{conflict?: true}} = FixtureDisputes.read_identity(data.id)

            set_due_dispute_reply(id, reply_data, %{data | revision: 4, outcome: "lost"})
            assert :ok = FixtureDisputes.read_due(id)
            assert :ok = Commerce.deliver_fixture_dispute(id)

            assert {:ok, %{state: :lost, conflict?: false}} =
                     FixtureDisputes.read_identity(data.id)

            assert %{state: :ended} =
                     Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

            assert {:ok, false} = dispute_refund_clear(accepted.purchase_id, payment.id)
          end)
        end)
      end)
    end
  end

  test "a current copy of a terminal loss reconciles after the first read loses its lease" do
    assert_identical_terminal_retry(:lost, :restored, :ended, false)
  end

  test "a current copy of a terminal restoration reconciles after the first read loses its lease" do
    assert_identical_terminal_retry(:restored, :lost, :held_unconsumed, true)
  end

  defp assert_identical_terminal_retry(outcome, opposite, right_state, refund_clear?) do
    reply_data = start_supervised!({Agent, fn -> nil end})
    reply = fn conn, _ -> dispute_read_response(conn, Agent.get(reply_data, & &1)) end
    expected = {outcome, opposite, right_state, refund_clear?}

    P805.with_credential_fixture(fn ->
      with_paid_plan(reply, fn accepted, payment, _, _, _, tag ->
        with_signing_key(
          &exercise_terminal_retry(&1, accepted, payment, tag, reply_data, expected)
        )
      end)
    end)
  end

  defp exercise_terminal_retry(
         key,
         accepted,
         payment,
         tag,
         reply_data,
         {outcome, opposite, right_state, refund_clear?}
       ) do
    assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

    data = dispute_data(payment)
    terminal = Atom.to_string(outcome)
    opposing = Atom.to_string(opposite)
    assert 202 == send_event(key, "fixture.dispute", %{data | outcome: "under_review"})
    dispute = apply_dispute_receipts(payment)

    assert 202 ==
             send_event(key, "fixture.dispute", %{data | revision: 2, outcome: opposing})

    assert 202 ==
             send_event(key, "fixture.dispute", %{data | revision: 3, outcome: terminal})

    assert %{state: :under_review, conflict?: true} = apply_dispute_receipts(payment)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

    authoritative = %{data | revision: 4, outcome: terminal}
    set_due_dispute_reply(dispute.id, reply_data, authoritative)

    with_paused_dispute_read(dispute.id, fn ->
      set_due_dispute_reply(dispute.id, reply_data, :miss)
      assert :ok = FixtureDisputes.read_due(dispute.id)
    end)

    assert [%{revision: 4, outcome: ^outcome, state: :stale}] =
             Enum.filter(dispute_receipts(payment), &(&1.source == :read))

    # A lower current read still loses to the recorded higher revision.
    set_due_dispute_reply(dispute.id, reply_data, %{authoritative | revision: 3})
    assert :ok = FixtureDisputes.read_due(dispute.id)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

    assert %{state: :under_review, conflict?: true} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert %{state: :suspended} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    assert {:ok, false} = dispute_refund_clear(accepted.purchase_id, payment.id)

    set_due_dispute_reply(dispute.id, reply_data, authoritative)
    assert :ok = FixtureDisputes.read_due(dispute.id)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

    assert %{
             state: ^outcome,
             revision: 4,
             conflict?: false,
             effect_version: version,
             acknowledged_version: version
           } = Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert %{state: ^right_state} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    copies =
      Enum.filter(dispute_receipts(payment), &(&1.source == :read and &1.revision == 4))

    assert [%{state: :applied} = applied, %{state: :stale} = stale] =
             Enum.sort_by(copies, & &1.state)

    assert applied.digest == stale.digest
    refute applied.read_token == stale.read_token
    assert :ok = Commerce.apply_fixture_dispute_receipt(applied.id)

    assert %{effect_version: ^version} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert {:ok, ^refund_clear?} = dispute_refund_clear(accepted.purchase_id, payment.id)
    refute_received {^tag, "POST", "/refund", _, _}
  end

  test "retained restoration cannot reconcile below a committed same-outcome revision" do
    assert_retained_revision_floor(:restored, :lost, :suspended, :held_unconsumed)
  end

  test "retained loss cannot reconcile below a committed same-outcome revision" do
    assert_retained_revision_floor(:lost, :restored, :ended, :ended)
  end

  defp assert_retained_revision_floor(outcome, opposite, interim_right, final_right) do
    response = start_supervised!({Agent, fn -> nil end})
    reply = fn conn, _ -> dispute_read_response(conn, Agent.get(response, & &1)) end
    expected = {outcome, opposite, interim_right, final_right}

    P805.with_credential_fixture(fn ->
      with_paid_plan(reply, fn accepted, payment, _, _, _, tag ->
        with_signing_key(
          &exercise_retained_revision_floor(&1, response, accepted, payment, tag, expected)
        )
      end)
    end)
  end

  defp exercise_retained_revision_floor(
         key,
         response,
         accepted,
         payment,
         tag,
         {outcome, opposite, interim_right, final_right}
       ) do
    assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)
    terminal = Atom.to_string(outcome)
    other = Atom.to_string(opposite)
    data = dispute_data(payment)

    assert 202 == send_event(key, "fixture.dispute", %{data | revision: 2, outcome: terminal})
    dispute = apply_dispute_receipts(payment)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
    assert 202 == send_event(key, "fixture.dispute", %{data | revision: 4, outcome: other})
    assert %{state: ^outcome, revision: 2, conflict?: true} = apply_dispute_receipts(payment)

    latest = %{data | revision: 6, outcome: terminal}
    set_due_dispute_reply(dispute.id, response, latest)

    with_paused_dispute_read(dispute.id, fn ->
      set_due_dispute_reply(dispute.id, response, :miss)
      assert :ok = FixtureDisputes.read_due(dispute.id)
    end)

    assert Enum.any?(dispute_receipts(payment), fn receipt ->
             receipt.source == :read and receipt.revision == 6 and receipt.outcome == outcome and
               receipt.state == :stale
           end)

    set_due_dispute_reply(dispute.id, response, %{latest | revision: 5})
    assert :ok = FixtureDisputes.read_due(dispute.id)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

    assert %{state: ^outcome, revision: 2, conflict?: true, effect_version: conflict_version} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert %{state: ^interim_right} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    assert {:ok, false} = dispute_refund_clear(accepted.purchase_id, payment.id)

    set_due_dispute_reply(dispute.id, response, latest)
    assert :ok = FixtureDisputes.read_due(dispute.id)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

    assert %{
             state: ^outcome,
             revision: 6,
             conflict?: false,
             effect_version: version,
             acknowledged_version: version
           } = Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert version == conflict_version + 1

    assert %{state: ^final_right} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    assert Enum.frequencies_by(dispute_receipts(payment), & &1.state) ==
             %{applied: 2, conflict: 1, stale: 2}

    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
    assert %{effect_version: ^version} = Ash.get!(FixtureDispute, dispute.id, authorize?: false)
    refute_received {^tag, "POST", "/refund", _, _}
  end

  test "claimed refunds and restoration serialize in both Purchase lock orders" do
    for first <- [:refund, :restoration] do
      P805.with_credential_fixture(fn ->
        with_paid_plan(fn accepted, payment, payer, recipient, _, tag ->
          with_signing_key(
            &exercise_restoration_overlap(&1, {accepted, payment, payer, recipient, tag}, first)
          )
        end)
      end)
    end
  end

  defp exercise_restoration_overlap(key, {accepted, payment, payer, recipient, tag}, first) do
    assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

    assert {:ok, refund} =
             request(payer.credentials, proof(refund_fields(accepted, payment, payer, recipient)))

    assert {:ok, %{state: :reserved}} =
             Commerce.reserve_fixture_refund(payer.credentials, refund.id)

    data = dispute_data(payment)
    assert 202 == send_event(key, "fixture.dispute", data)
    dispute = apply_dispute_receipts(payment)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
    assert [] = plan_rights(recipient)

    assert 202 == send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "restored"})
    assert %{state: :restored} = apply_dispute_receipts(payment)

    dispatch = fn -> Commerce.dispatch_fixture_refund(payer.credentials, refund.id) end
    restore = fn -> Commerce.deliver_fixture_dispute(dispute.id) end

    assert %{state: :unresolved, claim_id: claim} =
             race_restoration_and_claim(first, dispatch, restore)

    assert_receive {^tag, "POST", "/refund", _, _}
    assert is_binary(claim)

    # A delivery that held the lock before the claim saw a clear source.
    right_state = if first == :restoration, do: :held_unconsumed, else: :suspended

    assert %{state: ^right_state} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)
    assert [] = plan_rights(recipient)
    expected = if first == :restoration, do: 2, else: 1

    assert %{success: ^expected, failure: 0, discard: 0, queues_not_drained: []} =
             AshOban.Test.schedule_and_run_triggers({FixtureDispute, :deliver})

    assert %{state: :suspended} = stored_plan_right(right_id)

    for status <- ["pending", "failed"] do
      assert 202 == send_evidence(key, refund_data(refund), status)
      process_evidence(refund.reference)
      assert %{claim_id: ^claim, state: state} = read_refund(refund.id)
      assert Atom.to_string(state) == status
      assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)

      assert %{success: 1, failure: 0, discard: 0, queues_not_drained: []} =
               AshOban.Test.schedule_and_run_triggers({FixtureDispute, :deliver})

      assert %{state: :suspended} =
               Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)
    end

    assert 202 == send_evidence(key, refund_data(refund), "processed")
    process_evidence(refund.reference)
    assert {:ok, :none} = FixtureDisputes.correction_overlap(dispute.id)

    assert %{success: 2, failure: 0, discard: 0, queues_not_drained: []} =
             AshOban.Test.schedule_and_run_triggers({NewYou.Commerce.FixtureRefund, :deliver})

    assert %{state: :ended} =
             Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)

    assert {:ok, %{claim_id: ^claim, state: :processed}} =
             Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

    refute_received {^tag, "POST", "/refund", _, _}
  end

  defp race_restoration_and_claim(:refund, dispatch, restore) do
    assert {{:ok, claimed}, :ok} =
             race_corrections(:fixture_refund, :claim_written, dispatch, restore)

    claimed
  end

  defp race_restoration_and_claim(:restoration, dispatch, restore) do
    assert {:ok, {:ok, claimed}} =
             race_corrections(:fixture_dispute, :effect_checked, restore, dispatch)

    claimed
  end

  test "a refund claim rediscovers a fully acknowledged restoration in a fresh BEAM" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _, tag ->
        with_signing_key(
          &exercise_claim_after_restoration(&1, {accepted, payment, payer, recipient, tag})
        )
      end)
    end)
  end

  defp exercise_claim_after_restoration(key, {accepted, payment, payer, recipient, tag}) do
    unrelated = grant_unrelated_plan(payer, recipient)

    {dispute, refund, right_id} =
      prepare_restoration_and_refund(key, accepted, payment, payer, recipient)

    worker = NewYou.Commerce.Workers.DeliverFixtureDispute
    before = CommerceRecovery.jobs(worker, dispute.id)
    foreign = pending_foreign_dispute(key)

    CommerceRecovery.drain!({FixtureDispute, :deliver})

    assert [{_, "completed"}] = CommerceRecovery.jobs(worker, dispute.id) -- before
    assert_foreign_dispute_delivered(foreign)

    assert %{effect_version: restored_version, acknowledged_version: restored_version} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    assert %{state: :held_unconsumed} = stored_plan_right(right_id)

    cut_dispatch(payer.credentials, refund.id, :claim_written)
    assert %{state: :reserved, claim_id: nil} = read_refund(refund.id)

    assert %{effect_version: ^restored_version, acknowledged_version: ^restored_version} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    refute_received {^tag, "POST", "/refund", _, _}

    assert {:ok, %{state: :unresolved, claim_id: claim}} =
             Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

    assert_receive {^tag, "POST", "/refund", _, _}
    assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)
    assert [%{id: ^unrelated}] = plan_rights(recipient)
    assert %{state: :held_unconsumed} = stored_plan_right(right_id)
    refute_dispute_delivery_enqueued(dispute.id)

    assert {:ok, %{state: :unresolved, claim_id: ^claim}} =
             Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

    recover_refund_suspension(key, dispute.id, right_id, restored_version)
    assert %{state: :held_unconsumed} = stored_plan_right(unrelated)

    assert 202 == send_evidence(key, refund_data(refund), "processed")
    process_evidence(refund.reference)

    foreign_refund = pending_foreign_refund_delivery(key)
    worker = Commerce.Workers.DeliverFixtureRefund

    assert %{state: :processed, acknowledged_at: nil} = read_refund(refund.id)
    assert [] = CommerceRecovery.jobs(worker, refund.id)
    assert [] = CommerceRecovery.jobs(worker, foreign_refund.id)

    CommerceRecovery.drain!({Commerce.FixtureRefund, :deliver})

    assert [{_, "completed"}] = CommerceRecovery.jobs(worker, refund.id)
    assert [{_, "completed"}] = CommerceRecovery.jobs(worker, foreign_refund.id)

    assert %{state: :processed, claim_id: ^claim, acknowledged_at: %DateTime{}} =
             read_refund(refund.id)

    assert %{state: :processed, acknowledged_at: %DateTime{}} = read_refund(foreign_refund.id)
    assert %{state: :ended} = stored_plan_right(right_id)
    assert [%{id: ^unrelated}] = plan_rights(recipient)
    assert {:ok, :none} = FixtureDisputes.correction_overlap(dispute.id)

    assert {:ok, %{state: :processed, claim_id: ^claim, reference: reference}} =
             Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

    assert reference == refund.reference
    assert [%{id: refund_id}] = purchase_refunds(accepted)
    assert refund_id == refund.id
    refute_received {^tag, "POST", "/refund", _, _}
  end

  defp pending_foreign_refund_delivery(key) do
    with_paid_plan(fn accepted, payment, payer, recipient, _, tag ->
      refund = dispatch_claim(accepted, payment, payer, recipient, tag)
      assert 202 == send_evidence(key, refund_data(refund), "processed")
      process_evidence(refund.reference)

      assert %{state: :processed, acknowledged_at: nil} = pending = read_refund(refund.id)
      AshOban.Test.assert_would_schedule(pending, :deliver)
      pending
    end)
  end

  test "a claim between restoration commit and acknowledgement leaves a discoverable effect" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _, tag ->
        with_signing_key(
          &exercise_claim_before_restoration_ack(&1, {accepted, payment, payer, recipient, tag})
        )
      end)
    end)
  end

  defp exercise_claim_before_restoration_ack(key, {accepted, payment, payer, recipient, tag}) do
    {dispute, refund, right_id} =
      prepare_restoration_and_refund(key, accepted, payment, payer, recipient)

    restored_version = dispute.effect_version
    previous_ack = dispute.acknowledged_version

    queued =
      NewYou.Commerce.Workers.DeliverFixtureDispute.new(%{"primary_key" => %{"id" => dispute.id}})
      |> Oban.insert!()

    with_paused_dispute(
      :entitlements_committed,
      fn -> Commerce.deliver_fixture_dispute(dispute.id) end,
      fn ->
        assert %{state: :held_unconsumed} = stored_plan_right(right_id)

        assert %{effect_version: ^restored_version, acknowledged_version: ^previous_ack} =
                 Ash.get!(FixtureDispute, dispute.id, authorize?: false)

        assert {:ok, %{state: :unresolved}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, refund.id)
      end
    )

    assert_receive {^tag, "POST", "/refund", _, _}
    assert [] = plan_rights(recipient)
    assert %{state: :held_unconsumed} = stored_plan_right(right_id)
    assert :ok = Oban.delete_job(queued)
    refute_dispute_delivery_enqueued(dispute.id)

    assert %{acknowledged_version: ^previous_ack} =
             Ash.get!(FixtureDispute, dispute.id, authorize?: false)

    recover_refund_suspension(key, dispute.id, right_id, restored_version)
    refute_received {^tag, "POST", "/refund", _, _}
  end

  defp prepare_restoration_and_refund(key, accepted, payment, payer, recipient) do
    assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)

    assert {:ok, refund} =
             request(payer.credentials, proof(refund_fields(accepted, payment, payer, recipient)))

    assert {:ok, %{state: :reserved}} =
             Commerce.reserve_fixture_refund(payer.credentials, refund.id)

    data = dispute_data(payment)
    assert 202 == send_event(key, "fixture.dispute", data)
    dispute = apply_dispute_receipts(payment)
    assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
    assert %{state: :suspended} = stored_plan_right(right_id)

    assert 202 == send_event(key, "fixture.dispute", %{data | revision: 2, outcome: "restored"})

    assert %{state: :restored, conflict?: false} = restored = apply_dispute_receipts(payment)
    {restored, refund, right_id}
  end

  defp grant_unrelated_plan(payer, recipient) do
    with_paid_plan(payer, recipient, large_provider_id(), &default_refund_reply/2, fn
      accepted, _, _, _, _, _ ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)
        right_id
    end)
  end

  defp recover_refund_suspension(key, id, right_id, restored_version) do
    foreign = pending_foreign_dispute(key)

    before = Ash.get!(FixtureDispute, id, authorize?: false)

    assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} =
             run_dispute_effect(id)

    assert %{state: :suspended} = stored_plan_right(right_id)
    assert_foreign_dispute_delivered(foreign)

    version = restored_version + 1
    assert before.effect_version == version
    assert before.acknowledged_version <= restored_version

    assert %{
             state: :restored,
             revision: 2,
             conflict?: false,
             effect_version: ^version,
             acknowledged_version: ^version
           } = Ash.get!(FixtureDispute, id, authorize?: false)
  end

  test "foreign delivery cannot certify a target whose worker is still scheduled" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _, _ ->
        with_signing_key(fn key ->
          {target, _, right_id} =
            prepare_restoration_and_refund(key, accepted, payment, payer, recipient)

          AshOban.Test.assert_would_schedule(target, :deliver)

          held_job =
            target
            |> AshOban.build_trigger(:deliver, schedule_in: 3_600)
            |> Oban.insert!()

          foreign = pending_foreign_dispute(key)

          assert %{
                   status: {:exit, 1},
                   cleanup: :confirmed,
                   exit_status: 1,
                   marker: nil,
                   checkpoint?: true,
                   failure_class: :commerce_restart,
                   phases: [:commerce_delivery, :commerce_ack]
                 } = run_dispute_effect(target.id)

          assert_foreign_dispute_delivered(foreign)

          assert %{state: "scheduled", attempt: 0} = Repo.get!(Oban.Job, held_job.id)

          assert %{acknowledged_version: ack} =
                   Ash.get!(FixtureDispute, target.id, authorize?: false)

          assert ack == target.acknowledged_version
          assert %{state: :suspended} = stored_plan_right(right_id)

          assert :ok = Oban.delete_job(held_job)

          assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} =
                   run_dispute_effect(target.id)

          assert %{state: :held_unconsumed} = stored_plan_right(right_id)
        end)
      end)
    end)
  end

  defp run_dispute_effect(id) do
    {executable, arguments} =
      FreshMix.command(["run", "--no-compile", "test/proof/well223_dispute_restart.exs"])

    P815Port.run(executable, arguments, Jason.encode!(%{id: id, phase: "effect"}), 60_000)
  end

  defp assert_foreign_dispute_delivered(foreign) do
    version = foreign.effect_version

    assert %{effect_version: ^version, acknowledged_version: ^version} =
             Ash.get!(FixtureDispute, foreign.id, authorize?: false)

    assert [{_, "completed"}] =
             CommerceRecovery.jobs(NewYou.Commerce.Workers.DeliverFixtureDispute, foreign.id)
  end

  defp pending_foreign_dispute(key) do
    with_paid_plan(fn _, payment, _, _, _, _ ->
      assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
      dispute = apply_dispute_receipts(payment)
      AshOban.Test.assert_would_schedule(dispute, :deliver)
      dispute
    end)
  end

  defp stored_plan_right(id),
    do: Ash.get!(NewYou.Entitlements.PlanRight, id, authorize?: false)

  defp refute_dispute_delivery_enqueued(id) do
    refute_enqueued(
      worker: NewYou.Commerce.Workers.DeliverFixtureDispute,
      args: %{"primary_key" => %{"id" => id}}
    )
  end

  defp with_paused_dispute_read(id, while_paused) do
    with_paused_dispute(:evidence_committed, fn -> FixtureDisputes.read_due(id) end, while_paused)
  end

  defp with_paused_dispute(stage, operation, while_paused) do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :fixture_dispute, :checkpoint],
        fn _, _, metadata, _ ->
          if metadata.stage == stage and self() != parent do
            send(parent, {:dispute_checkpoint_reached, self()})

            receive do
              :resume_dispute -> :ok
            after
              5_000 -> raise "Timed out waiting to resume dispute work"
            end
          end
        end,
        nil
      )

    reader =
      fixture_task(fn -> Sandbox.unboxed_run(Repo, operation) end)

    try do
      assert_receive {:dispute_checkpoint_reached, pid}, 3_000
      assert pid == reader.pid
      while_paused.()
      send(pid, :resume_dispute)
      assert :ok = Task.await(reader)
    after
      :telemetry.detach(handler)
      Task.shutdown(reader, :brutal_kill)
    end
  end

  defp dispute_refund_clear(purchase_id, payment_id) do
    source = NewYou.Commerce.FixtureCorrectionSource

    source.transact(fn ->
      assert {:ok, %NewYou.Commerce.Purchase{}} = source.lock_purchase(purchase_id)
      assert {:ok, clear?} = FixtureDisputes.refund_clear?(payment_id)
      clear?
    end)
  end

  defp set_due_dispute_reply(id, reply_data, observation) do
    make_dispute_due(id, 6)
    Agent.update(reply_data, fn _ -> observation end)
  end

  test "known reads count one request across contenders and retain a retry after miss and throttle" do
    P805.with_credential_fixture(fn ->
      response = start_supervised!({Agent, fn -> :miss end})
      reply = fn conn, _ -> dispute_read_response(conn, Agent.get(response, & &1)) end

      with_paid_plan(reply, fn _, payment, _, _, _, tag ->
        with_signing_key(fn key ->
          data = dispute_data(payment)
          read_path = "/__test/dispute/#{data.id}"
          assert 202 == send_event(key, "fixture.dispute", data)
          dispute = apply_dispute_receipts(payment)

          assert [:ok, :ok] =
                   compete_on_connections(fn -> FixtureDisputes.read_due(dispute.id) end)

          assert_receive {^tag, "GET", ^read_path, _, _}
          refute_received {^tag, "GET", ^read_path, _, _}

          assert %{verify_round: 1, state: :contested} =
                   Ash.get!(FixtureDispute, dispute.id, authorize?: false)

          cases = [:throttle, :timeout, %{data | id: "55", outcome: "lost", revision: 4}]

          for {kind, round} <- Enum.with_index(cases, 1) do
            Agent.update(response, fn _ -> kind end)
            make_dispute_due(dispute.id, round)
            assert :ok = FixtureDisputes.read_due(dispute.id)
            assert_receive {^tag, "GET", ^read_path, _, _}

            assert %{verify_after: due, state: :contested} =
                     Ash.get!(FixtureDispute, dispute.id, authorize?: false)

            if kind == :throttle, do: assert(DateTime.diff(due, DateTime.utc_now()) in 175..180)
          end

          assert [_webhook] = dispute_receipts(payment)
          assert :ok = FixtureDisputes.read_due(dispute.id)
          refute_received {^tag, "GET", ^read_path, _, _}
        end)
      end)
    end)
  end

  test "known-dispute GET sends no request to a replacement TLS listener on the original port" do
    P805.with_credential_fixture(fn ->
      {case_id, pin} =
        with_paid_plan(fn _, payment, _, _, listener, _ ->
          with_signing_key(fn key ->
            assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
            {apply_dispute_receipts(payment).id, listener}
          end)
        end)

      HostedCheckoutReceiver.with_bound_receiver(
        &default_refund_reply/2,
        fn replacement, tag ->
          assert replacement.port == pin.port
          refute replacement.certificate == pin.certificate
          assert :ok = FixtureDisputes.read_due(case_id)

          assert %{state: :contested, verify_round: 1} =
                   Ash.get!(FixtureDispute, case_id, authorize?: false)

          refute_receive {^tag, "GET", "/__test/dispute/" <> _, _, _}, 30
        end,
        port: pin.port
      )
    end)
  end

  test "fresh scheduler processes a committed webhook receipt after missing or exhausted work" do
    with_unrelated_dispute_receipt_job(fn ->
      for queue_state <- [:missing, :exhausted] do
        recover_webhook_receipt(queue_state)
      end
    end)
  end

  defp recover_webhook_receipt(queue_state) do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn _, payment, _, _, _, tag ->
        with_signing_key(&assert_receipt_recovery(&1, payment, tag, queue_state))
      end)
    end)
  end

  defp assert_receipt_recovery(key, payment, tag, queue_state) do
    payment_id = payment.id
    assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
    assert [%{id: receipt_id, state: :pending, source: :webhook}] = dispute_receipts(payment)
    assert [] == dispute_receipt_jobs(receipt_id)
    assert is_nil(dispute_for_payment(payment))

    exhausted = prepare_receipt_queue(queue_state, receipt_id)
    assert is_nil(dispute_for_payment(payment))

    assert NewYou.Commerce.FixtureCorrectionSource.independently_visible?(fn ->
             match?(
               {:ok, %{state: :pending, source: :webhook, payment_id: ^payment_id}},
               Ash.get(FixtureDisputeReceipt, receipt_id, authorize?: false)
             )
           end)

    {executable, arguments} =
      FreshMix.command(["run", "--no-compile", "test/proof/well223_dispute_restart.exs"])

    diagnostic =
      P815Port.run(
        executable,
        arguments,
        Jason.encode!(%{id: receipt_id, phase: "receipt"}),
        60_000
      )

    assert [%{id: ^receipt_id, state: :applied} = applied] = dispute_receipts(payment)
    assert %{status: :ok, cleanup: :confirmed, marker: :well223_completed} = diagnostic

    assert %{state: :contested, effect_version: 1, dispute_id: dispute_id} =
             dispute_for_payment(payment)

    assert dispute_id == applied.dispute_id
    assert [[_, "completed"]] = dispute_receipt_jobs(receipt_id) -- exhausted
    refute_received {^tag, _, _, _, _}
  end

  defp prepare_receipt_queue(:missing, _receipt_id), do: []

  defp prepare_receipt_queue(:exhausted, receipt_id) do
    worker = NewYou.Commerce.Workers.ProcessFixtureDisputeReceipt

    queued =
      worker.new(%{"primary_key" => %{"id" => receipt_id}}, max_attempts: 1)
      |> Oban.insert!()

    P805.with_rejected_insert("commerce_fixture_disputes", fn reached? ->
      assert %{discard: 1} = Oban.drain_queue(queue: :commerce_fixture_dispute)
      assert reached?.()
    end)

    jobs = [[queued.id, "discarded"]]
    assert jobs == dispute_receipt_jobs(receipt_id)
    jobs
  end

  test "two workers running the scheduled receipt job bind one dispute consequence" do
    worker = NewYou.Commerce.Workers.ProcessFixtureDisputeReceipt

    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, _, _, _, _ ->
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: original_right}} = Commerce.deliver_plan_payment_consequence(grant)

        with_signing_key(fn key ->
          data = dispute_data(payment)
          assert 202 == send_event(key, "fixture.dispute", data)
          assert [%{id: receipt_id, state: :pending}] = dispute_receipts(payment)
          args = %{"primary_key" => %{"id" => receipt_id}}
          refute_enqueued(worker: worker, args: args)

          AshOban.Test.schedule_and_run_triggers({FixtureDisputeReceipt, :process},
            drain_queues?: false
          )

          assert %{success: 1, failure: 0, discard: 0} =
                   Oban.drain_queue(queue: :commerce_fixture_dispute, with_limit: 1)

          assert [job] = all_enqueued(worker: worker, args: args)
          attempt = %{job | attempt: 1, attempted_at: DateTime.utc_now()}
          assert [:ok, :ok] = compete_on_connections(fn -> perform_job(attempt) end)
          assert [%{id: ^receipt_id, state: :applied}] = dispute_receipts(payment)
          assert %{state: :contested, effect_version: 1} = dispute = dispute_for_payment(payment)

          assert %{success: 1, failure: 0, discard: 0} =
                   Oban.drain_queue(queue: :commerce_fixture_dispute)

          assert %{success: 1, failure: 0, discard: 0} =
                   AshOban.Test.schedule_and_run_triggers({FixtureDisputeReceipt, :process})

          assert [[job.id, "completed"]] == dispute_receipt_jobs(receipt_id)
          assert dispute == dispute_for_payment(payment)

          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)

          assert [%{id: ^original_right, state: :suspended}] =
                   Entitlements.PlanRight
                   |> Ash.Query.filter(payment_id == ^payment.id)
                   |> Ash.read!(authorize?: false)
        end)
      end)
    end)
  end

  defp dispute_receipt_jobs(receipt_id) do
    Repo.query!(
      """
      SELECT id, state FROM oban_jobs
      WHERE worker = $1 AND args->'primary_key'->>'id' = $2
      ORDER BY id
      """,
      [inspect(NewYou.Commerce.Workers.ProcessFixtureDisputeReceipt), receipt_id]
    ).rows
  end

  test "fixture cleanup removes only its dispute rows and jobs from the shared queue" do
    worker = NewYou.Commerce.Workers.ProcessFixtureDisputeReceipt

    with_unrelated_dispute_receipt_job(fn ->
      {case_id, receipt_id, job_id} =
        P805.with_credential_fixture(fn ->
          with_paid_plan(fn _, payment, _, _, _, _ ->
            with_signing_key(fn key ->
              assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
              assert [receipt] = dispute_receipts(payment)
              dispute = apply_dispute_receipts(payment)
              job = Oban.insert!(worker.new(%{"primary_key" => %{"id" => receipt.id}}))
              {dispute.id, receipt.id, job.id}
            end)
          end)
        end)

      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, nil} = Ash.get(FixtureDispute, case_id, error?: false, authorize?: false)

        assert {:ok, nil} =
                 Ash.get(FixtureDisputeReceipt, receipt_id, error?: false, authorize?: false)

        refute Repo.get(Oban.Job, job_id)
      end)
    end)
  end

  defp with_unrelated_dispute_receipt_job(callback) do
    worker = NewYou.Commerce.Workers.ProcessFixtureDisputeReceipt
    args = %{"primary_key" => %{"id" => uuid()}}

    sentinel =
      Sandbox.unboxed_run(Repo, fn ->
        Oban.insert!(worker.new(args, schedule_in: 3_600))
      end)

    try do
      callback.()

      Sandbox.unboxed_run(Repo, fn ->
        assert %{state: "scheduled", args: ^args} = Repo.get!(Oban.Job, sentinel.id)
      end)
    after
      Sandbox.unboxed_run(Repo, fn -> Oban.delete_job(sentinel.id) end)
    end
  end

  defp dispute_read_response(conn, :miss), do: Plug.Conn.send_resp(conn, 404, "")

  defp dispute_read_response(conn, :throttle) do
    conn |> Plug.Conn.put_resp_header("retry-after", "180") |> Plug.Conn.send_resp(429, "")
  end

  defp dispute_read_response(conn, :timeout) do
    Process.sleep(750)
    Plug.Conn.send_resp(conn, 200, "{}")
  end

  defp dispute_read_response(conn, data),
    do: HostedCheckoutReceiver.json(conn, 200, %{data: data})

  test "correction checkpoint wait accepts a delayed acknowledgement from its exact winner" do
    parent = self()

    winner =
      Task.async(fn ->
        receive do
          :acknowledge -> send(parent, {:locked_correction, self()})
        end

        receive do
          :release_correction -> :ok
        end
      end)

    started = System.monotonic_time(:millisecond)
    Process.send_after(winner.pid, :acknowledge, 150)

    assert :ok = await_locked_correction!(winner)
    assert System.monotonic_time(:millisecond) - started >= 100

    send(winner.pid, :release_correction)
    assert :ok = Task.await(winner)
  end

  test "correction checkpoint wait rejects a missing or wrong winner acknowledgement" do
    winner =
      Task.async(fn ->
        receive do
          :release_correction -> :ok
        end
      end)

    unrelated = make_ref()
    wrong = self()
    send(self(), {:locked_correction, wrong})
    send(self(), {:unrelated, unrelated})

    assert_raise ExUnit.AssertionError,
                 ~r/\A\s*Correction winner checkpoint was not acknowledged\s*\z/,
                 fn ->
                   await_locked_correction!(winner, 0)
                 end

    assert_received {:locked_correction, ^wrong}
    assert_received {:unrelated, ^unrelated}

    send(winner.pid, :release_correction)
    assert :ok = Task.await(winner)
  end

  test "correction checkpoint wait rejects a winner returning before its acknowledgement" do
    winner = Task.async(fn -> :ok end)

    assert_raise ExUnit.AssertionError,
                 ~r/\A\s*Correction winner returned before its checkpoint\s*\z/,
                 fn ->
                   await_locked_correction!(winner)
                 end
  end

  test "correction checkpoint wait rejects a monitored winner exiting before its acknowledgement" do
    supervisor = start_supervised!({Task.Supervisor, []})
    winner = Task.Supervisor.async_nolink(supervisor, fn -> exit(:shutdown) end)

    assert_raise ExUnit.AssertionError,
                 ~r/\A\s*Correction winner exited before its checkpoint\s*\z/,
                 fn ->
                   await_locked_correction!(winner)
                 end
  end

  test "failed correction checkpoint wait stops only its own winner" do
    supervisor = start_supervised!({Task.Supervisor, []})

    winner =
      Task.Supervisor.async_nolink(supervisor, fn ->
        receive do
          :unexpected -> :ok
        end
      end)

    unrelated =
      Task.Supervisor.async_nolink(supervisor, fn ->
        receive do
          :finish -> :ok
        end
      end)

    assert_raise ExUnit.AssertionError,
                 ~r/\A\s*Correction winner checkpoint was not acknowledged\s*\z/,
                 fn ->
                   await_locked_correction_or_stop!(winner, 0)
                 end

    refute Process.alive?(winner.pid)
    assert Process.alive?(unrelated.pid)
    send(unrelated.pid, :finish)
    assert :ok = Task.await(unrelated)
  end

  # Match the bounded same-file staff-obligation checkpoint waits, not a
  # default receive timeout designed for ordinary process messages.
  defp await_locked_correction!(%Task{pid: pid, ref: ref}, timeout \\ 3_000) do
    receive do
      {:locked_correction, ^pid} ->
        :ok

      {^ref, _result} ->
        flunk("Correction winner returned before its checkpoint")

      {:DOWN, ^ref, :process, ^pid, _reason} ->
        flunk("Correction winner exited before its checkpoint")
    after
      timeout ->
        flunk("Correction winner checkpoint was not acknowledged")
    end
  end

  defp await_locked_correction_or_stop!(%Task{pid: pid} = winner, timeout \\ 3_000) do
    await_locked_correction!(winner, timeout)
  rescue
    error in ExUnit.AssertionError ->
      if Process.alive?(pid), do: Task.shutdown(winner, :brutal_kill)
      reraise error, __STACKTRACE__
  end

  defp race_corrections(kind, stage, winning_operation, competing_operation) do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, kind, :checkpoint],
        fn _, _, metadata, _ ->
          if metadata.stage == stage and Process.get(handler) == :winner do
            send(parent, {:locked_correction, self()})

            receive do
              :release_correction -> :ok
            after
              5_000 -> raise "Timed out while holding the correction lock"
            end
          end
        end,
        nil
      )

    try do
      winner =
        fixture_task(fn ->
          Process.put(handler, :winner)
          run_contender(parent, winning_operation)
        end)

      first = winner.pid
      assert_receive {:contender, ^first, backend_a}
      send(first, :go)

      await_locked_correction_or_stop!(winner)

      competitor = fixture_task(fn -> run_contender(parent, competing_operation) end)
      assert_receive {:contender, second, backend_b}
      refute backend_a == backend_b
      send(second, :go)
      assert blocked_by?(backend_b, backend_a, 80)
      send(first, :release_correction)
      {Task.await(winner), Task.await(competitor)}
    after
      :telemetry.detach(handler)
    end
  end

  defp blocked_by?(_waiter, _blocker, 0), do: false

  defp blocked_by?(waiter, blocker, attempts) do
    case Repo.query!("SELECT $2::integer = ANY(pg_blocking_pids($1))", [waiter, blocker]).rows do
      [[true]] ->
        true

      [[false]] ->
        Process.sleep(20)
        blocked_by?(waiter, blocker, attempts - 1)
    end
  end

  defp make_dispute_due(id, round) do
    Ash.update!(
      Ash.get!(FixtureDispute, id, authorize?: false),
      %{verify_after: DateTime.add(DateTime.utc_now(), -1), verify_round: round},
      action: :reserve_read,
      authorize?: false
    )
  end

  defp dispute_data(payment) do
    %{reference: reference} =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
        authorize?: false
      )

    %{
      reference: reference,
      transaction: payment.fixture_transaction_id,
      id: large_provider_id(payment.id),
      amount: @amount,
      currency: "ZAR",
      scope: "newyou_dispute_fixture",
      revision: 1,
      outcome: "contested"
    }
  end

  defp plan_rights(recipient) do
    assert {:ok, rights} = Entitlements.plan_rights(recipient.credentials)
    rights
  end

  defp apply_dispute_receipts(payment) do
    for receipt <- dispute_receipts(payment) do
      assert :ok = Commerce.apply_fixture_dispute_receipt(receipt.id)
    end

    dispute_for_payment(payment)
  end

  defp dispute_for_payment(payment) do
    Ash.read_one!(Ash.Query.filter(FixtureDispute, payment_id == ^payment.id), authorize?: false)
  end

  defp dispute_receipts(payment) do
    FixtureDisputeReceipt
    |> Ash.Query.filter(payment_id == ^payment.id)
    |> Ash.Query.sort(:id)
    |> Ash.read!(authorize?: false)
  end

  test "only qualified authorization of the immutable hosted source establishes owed money" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, _tag ->
        fields = refund_fields(accepted, payment, payer, recipient)

        assert {:error, :refund_unavailable} = request(payer.credentials, fields)
        assert {:error, :refund_unavailable} = request(recipient.credentials, proof(fields))

        for change <- [
              %{scope: :synthetic_correction},
              %{payment_id: uuid()},
              %{quote_id: nil},
              %{recipient_id: payer.account_id},
              %{transaction_id: large_provider_id()},
              %{amount_minor: @amount - 1},
              %{currency: "USD"},
              %{allocation: :assessment}
            ] do
          assert {:error, :refund_unavailable} =
                   request(payer.credentials, proof(Map.merge(fields, change)))
        end

        assert [{:ok, owed}, {:ok, simultaneous}] =
                 compete_on_connections(fn -> request(payer.credentials, proof(fields)) end)

        assert simultaneous.id == owed.id
        assert owed.state == :owed
        assert owed.payment_id == payment.id
        assert owed.payer_id == payer.account_id
        assert owed.transaction_id == payment.fixture_transaction_id
        assert owed.amount_minor == @amount

        assert {:ok, replay} = request(payer.credentials, proof(fields))
        assert replay.id == owed.id
        assert replay.reference == owed.reference

        admit_plan = fn -> request(payer.credentials, proof(fields)) end

        for allocation <- [:assessment, :excess] do
          deny_other = fn ->
            request(payer.credentials, proof(%{fields | allocation: allocation}))
          end

          assert [{:ok, %{id: id}}, {:error, :refund_unavailable}] =
                   compete_on_connections([admit_plan, deny_other])

          assert id == owed.id
        end

        assert [%{id: id, allocation: :plan, amount_minor: @amount}] = purchase_refunds(accepted)
        assert id == owed.id
      end)
    end)
  end

  test "independent PostgreSQL dispatch contenders commit one immutable claim before POST" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        assert function_exported?(Commerce, :dispatch_fixture_refund, 2)
        fields = refund_fields(accepted, payment, payer, recipient)
        assert {:ok, owed} = request(payer.credentials, proof(fields))

        assert {:ok, %{state: :reserved}} =
                 Commerce.reserve_fixture_refund(payer.credentials, owed.id)

        assert {:error, :refund_unavailable} =
                 Commerce.dispatch_fixture_refund(recipient.credentials, owed.id)

        assert {:ok, :rolled_back} =
                 Ash.transact(NewYou.Commerce.FixtureRefund, fn ->
                   assert {:error, :refund_unavailable} =
                            Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

                   :rolled_back
                 end)

        refute_received {^tag, "POST", "/refund", _, _}

        assert {:error, :refund_unavailable} =
                 fixture_task(fn ->
                   :ok = Sandbox.checkout(Repo)

                   try do
                     Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
                   after
                     Sandbox.checkin(Repo)
                   end
                 end)
                 |> Task.await()

        assert %{state: :reserved, claim_id: nil} = read_refund(owed.id)
        refute_received {^tag, "POST", "/refund", _, _}

        assert [{:ok, %{state: :unresolved}}, {:ok, %{state: :unresolved}}] =
                 compete_on_connections(fn ->
                   Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
                 end)

        assert_receive {^tag, "POST", "/refund", _,
                        %{
                          "reference" => reference,
                          "transaction" => transaction,
                          "amount" => @amount,
                          "currency" => "ZAR"
                        }}

        assert reference == owed.reference
        assert transaction == owed.transaction_id
        assert_received {:refund_at_post, %{state: :unresolved, claim_id: claim_id}}
        assert is_binary(claim_id)
        refute_receive {^tag, "POST", "/refund", _, _}, 30

        assert {:ok, %{claim_id: ^claim_id, reference: ^reference}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        refute_received {^tag, "POST", "/refund", _, _}
      end)
    end)
  end

  test "the same payer can have distinct equal-value purchases and independently bounded refunds" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn first, original, payer, recipient, _, _ ->
        first_fields = refund_fields(first, original, payer, recipient)
        assert {:ok, first_owed} = request(payer.credentials, proof(first_fields))

        with_paid_plan(payer, recipient, large_provider_id(), &default_refund_reply/2, fn
          second, distinct, ^payer, ^recipient, _, _ ->
            second_fields = refund_fields(second, distinct, payer, recipient)

            assert {:error, :refund_unavailable} =
                     request(payer.credentials, proof(%{second_fields | payment_id: original.id}))

            assert {:ok, second_owed} = request(payer.credentials, proof(second_fields))
            assert first_owed.amount_minor == second_owed.amount_minor
            refute first_owed.payment_id == second_owed.payment_id
            refute first_owed.reference == second_owed.reference

            assert {:ok, [first_grant]} =
                     Commerce.open_plan_payment_consequences(first.purchase_id)

            assert {:ok, [second_grant]} =
                     Commerce.open_plan_payment_consequences(second.purchase_id)

            assert {:ok, %{id: first_right}} =
                     Commerce.deliver_plan_payment_consequence(first_grant)

            assert {:ok, %{id: second_right}} =
                     Commerce.deliver_plan_payment_consequence(second_grant)

            with_signing_key(fn key ->
              data = dispute_data(original)
              foreign = %{dispute_data(distinct) | id: data.id}
              assert 202 == send_event(key, "fixture.dispute", data)
              assert 202 == send_event(key, "fixture.dispute", foreign)
              dispute = apply_dispute_receipts(original)
              assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
              delivered = dispute_for_payment(original)

              assert nil == apply_dispute_receipts(distinct)
              assert [%{state: :quarantined}] = dispute_receipts(distinct)
              assert 400 == send_event(key, "fixture.dispute", %{foreign | revision: 2})
              assert [_receipt] = dispute_receipts(distinct)
              assert delivered == dispute_for_payment(original)
              assert [%{id: ^second_right}] = plan_rights(recipient)

              assert %{state: :suspended} =
                       Ash.get!(NewYou.Entitlements.PlanRight, first_right, authorize?: false)
            end)
        end)
      end)
    end)
  end

  defp compete_on_connections(fun) when is_function(fun), do: compete_on_connections([fun, fun])

  defp compete_on_connections(funs) do
    funs |> start_independent_contenders() |> Task.await_many()
  end

  defp start_independent_contenders(funs) do
    parent = self()

    contenders = for fun <- funs, do: fixture_task(fn -> run_contender(parent, fun) end)

    assert_receive {:contender, first, backend1}
    assert_receive {:contender, second, backend2}
    assert backend1 != backend2
    send(first, :go)
    send(second, :go)

    contenders
  end

  test "provider refund identity bound to one claim quarantines a second claimant's receipt" do
    P805.with_credential_fixture(fn ->
      with_two_claims(fn first, second, recipient ->
        with_signing_key(fn key ->
          provider_id = large_provider_id()
          original = processed_receipt(key, first, provider_id)
          conflict = processed_receipt(key, second, provider_id)
          assert :ok = Commerce.apply_fixture_refund_receipt(original.id)
          assert :ok = Commerce.apply_fixture_refund_receipt(conflict.id)
          assert :ok = Commerce.apply_fixture_refund_receipt(conflict.id)
          assert_one_refund_effect(first, second, original, conflict, recipient)
        end)
      end)
    end)
  end

  test "competing SQL claims sharing a provider refund ID converge on one effect and quarantine" do
    P805.with_credential_fixture(fn ->
      with_two_claims(fn first, second, recipient ->
        with_signing_key(fn key ->
          provider_id = large_provider_id()
          receipts = Enum.map([first, second], &processed_receipt(key, &1, provider_id))

          assert [:ok, :ok] = race_provider_bindings(receipts)

          [{winner, applied}, {loser, conflict}] =
            [first, second]
            |> Enum.zip(receipts)
            |> Enum.sort_by(fn {refund, _} -> read_refund(refund.id).state end)

          assert_one_refund_effect(winner, loser, applied, conflict, recipient)
        end)
      end)
    end)
  end

  defp race_provider_bindings(receipts) do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :fixture_refund, :checkpoint],
        &__MODULE__.pause_provider_binding/4,
        self()
      )

    try do
      tasks = receipts |> Enum.map(&provider_binding/1) |> start_independent_contenders()
      assert_receive {:provider_binding_ready, first}, 3_000
      assert_receive {:provider_binding_ready, second}, 3_000
      assert first != second
      send(first, :bind)
      send(second, :bind)
      Task.await_many(tasks)
    after
      :telemetry.detach(handler)
    end
  end

  defp provider_binding(receipt) do
    fn ->
      Process.put({__MODULE__, :provider_binding}, true)
      Commerce.apply_fixture_refund_receipt(receipt.id)
    end
  end

  @doc false
  def pause_provider_binding(_, _, %{stage: :provider_identity_available}, observer) do
    if Process.get({__MODULE__, :provider_binding}) do
      send(observer, {:provider_binding_ready, self()})

      receive do
        :bind -> :ok
      after
        5_000 -> :timeout
      end
    end
  end

  def pause_provider_binding(_, _, _, _), do: :ok

  defp assert_one_refund_effect(winner, loser, applied, conflict, recipient) do
    assert %{state: :processed, processed_receipt_id: applied_id} = read_refund(winner.id)
    assert applied_id == applied.id

    assert %{state: :unresolved, provider_refund_id: nil, processed_receipt_id: nil} =
             read_refund(loser.id)

    assert [%{state: :quarantined, id: conflict_id}] = refund_receipts(loser.reference)
    assert conflict_id == conflict.id

    assert %{failure: 0, discard: 0} =
             AshOban.Test.schedule_and_run_triggers(
               {NewYou.Commerce.FixtureRefundReceipt, :process}
             )

    assert [] ==
             Repo.query!(
               "SELECT id FROM oban_jobs WHERE worker = $1 AND args->'primary_key'->>'id' = $2",
               ["NewYou.Commerce.Workers.ProcessFixtureRefundReceipt", conflict.id]
             ).rows

    assert :ok = Commerce.deliver_fixture_refund(winner.id)
    assert {:error, :grant_unavailable} = Entitlements.apply_fixture_refund(loser.id)

    assert {:ok, [winner_grant]} = Commerce.open_plan_payment_consequences(winner.purchase_id)
    assert {:ok, [loser_grant]} = Commerce.open_plan_payment_consequences(loser.purchase_id)
    assert {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(winner_grant)
    assert {:ok, %{id: legitimate}} = Commerce.deliver_plan_payment_consequence(loser_grant)

    assert {:ok, [%{id: ^legitimate, payment_id: payment}]} =
             Entitlements.plan_rights(recipient.credentials)

    assert payment == loser.payment_id
  end

  defp with_two_claims(fun) do
    with_paid_plan(fn accepted, payment, payer, recipient, _, first_tag ->
      first = dispatch_claim(accepted, payment, payer, recipient, first_tag)

      with_paid_plan(payer, recipient, large_provider_id(), &default_refund_reply/2, fn other,
                                                                                        collection,
                                                                                        _,
                                                                                        _,
                                                                                        _,
                                                                                        second_tag ->
        second = dispatch_claim(other, collection, payer, recipient, second_tag)
        fun.(first, second, recipient)
      end)
    end)
  end

  defp dispatch_claim(accepted, payment, payer, recipient, tag) do
    assert {:ok, owed} =
             request(payer.credentials, proof(refund_fields(accepted, payment, payer, recipient)))

    assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
    assert {:ok, claimed} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
    assert_receive {^tag, "POST", "/refund", _, _}
    assert_receive {:refund_at_post, _}
    claimed
  end

  defp processed_receipt(key, refund, provider_id) do
    assert 202 == send_evidence(key, %{refund_data(refund) | id: provider_id}, "processed")
    assert [receipt] = refund_receipts(refund.reference)
    receipt
  end

  defp run_contender(parent, fun) do
    Sandbox.unboxed_run(Repo, fn ->
      [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
      send(parent, {:contender, self(), backend})

      receive do
        :go -> fun.()
      end
    end)
  end

  test "process loss before and after commit never leaves another POST opportunity" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        fields = refund_fields(accepted, payment, payer, recipient)
        assert {:ok, owed} = request(payer.credentials, proof(fields))
        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)

        cut_dispatch(payer.credentials, owed.id, :claim_written)
        assert %{state: :reserved, claim_id: nil} = read_refund(owed.id)
        refute_received {^tag, "POST", "/refund", _, _}

        cut_dispatch(payer.credentials, owed.id, :claim_committed)
        assert %{state: :unresolved, claim_id: claim, reference: reference} = read_refund(owed.id)
        assert is_binary(claim)

        assert {:ok, %{state: :unresolved, claim_id: ^claim, reference: ^reference}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        refute_received {^tag, "POST", "/refund", _, _}

        make_refund_due(owed.id)
        assert :ok = NewYou.Commerce.FixtureRefunds.read_due(owed.id)
        assert_receive {^tag, "GET", "/refund/" <> ^reference, _, _}
        assert %{state: :unresolved, claim_id: ^claim} = read_refund(owed.id)
      end)
    end)
  end

  test "a replacement listener on the original port receives neither refund POST nor read" do
    P805.with_credential_fixture(fn ->
      {refund, actor, listener} =
        with_paid_plan(fn accepted, payment, payer, recipient, listener, _ ->
          fields = refund_fields(accepted, payment, payer, recipient)
          assert {:ok, owed} = request(payer.credentials, proof(fields))
          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
          {owed, payer.credentials, listener}
        end)

      HostedCheckoutReceiver.with_bound_receiver(
        &default_refund_reply/2,
        fn replacement, tag ->
          assert listener.port == replacement.port
          refute listener.certificate == replacement.certificate
          assert {:ok, %{state: :unresolved}} = Commerce.dispatch_fixture_refund(actor, refund.id)
          make_refund_due(refund.id)
          assert :ok = NewYou.Commerce.FixtureRefunds.read_due(refund.id)
          assert %{state: :unresolved, verify_round: 1} = read_refund(refund.id)
          refute_receive {^tag, _, _, _, _}, 40
        end,
        port: listener.port
      )
    end)
  end

  defp cut_dispatch(credentials, refund_id, stage) do
    cut_refund_work(stage, fn -> Commerce.dispatch_fixture_refund(credentials, refund_id) end)
  end

  defp cut_refund_work(stage, work) do
    cut_work(:fixture_refund, stage, work)
  end

  defp cut_work(fixture_kind, stage, work) do
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:new_you, :commerce, fixture_kind, :checkpoint],
        &kill_at_checkpoint/4,
        stage
      )

    try do
      {pid, monitor} =
        spawn_monitor(fn ->
          Process.put({__MODULE__, :cut_refund}, true)

          FixtureFailure.protect(:worker, fn -> Sandbox.unboxed_run(Repo, work) end)
        end)

      assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 3_000
    after
      :telemetry.detach(handler_id)
    end
  end

  defp kill_at_checkpoint(_, _, %{stage: stage}, expected) do
    if stage == expected and Process.get({__MODULE__, :cut_refund}),
      do: Process.exit(self(), :kill)
  end

  test "durable authenticated evidence is distinct from the single processed effect" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        fields = refund_fields(accepted, payment, payer, recipient)
        assert {:ok, owed} = request(payer.credentials, proof(fields))
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)

        assert {:ok, %{state: :unresolved}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        assert_receive {^tag, "POST", "/refund", _, _}
        assert_receive {:refund_at_post, _}

        key = :crypto.strong_rand_bytes(32)
        previous = Application.get_env(:new_you, :fixture_webhook_key)
        Application.put_env(:new_you, :fixture_webhook_key, key)

        try do
          data = refund_data(owed)
          assert 401 == send_evidence(key, data, "processed", authenticated?: false)

          P805.with_rejected_insert("commerce_fixture_refund_receipts", fn reached? ->
            assert 503 == send_evidence(key, data, "processed")
            assert reached?.()
            assert [] == refund_receipts(owed.reference)
          end)

          assert 202 == send_evidence(key, %{data | amount: @amount - 1}, "processed")
          assert 202 == send_evidence(key, %{data | transaction: "123"}, "processed")
          assert 202 == send_evidence(key, data, "processing")
          assert %{state: :unresolved} = read_refund(owed.id)
          process_evidence(owed.reference)
          assert %{state: :processing, processed_at: nil} = read_refund(owed.id)

          assert 202 == send_evidence(key, data, "pending")
          process_evidence(owed.reference)
          assert %{state: :processing, processed_at: nil} = read_refund(owed.id)

          assert 202 == send_evidence(key, data, "needs_attention")
          process_evidence(owed.reference)
          assert %{state: :needs_attention, processed_at: nil} = read_refund(owed.id)

          assert 202 == send_evidence(key, data, "insufficient_balance")
          process_evidence(owed.reference)

          assert %{state: :insufficient_balance, processed_at: nil, amount_minor: @amount} =
                   read_refund(owed.id)

          assert 202 == send_evidence(key, data, "processed")
          assert 202 == send_evidence(key, data, "processed")
          assert 202 == send_evidence(key, %{data | id: "555"}, "processed")
          process_evidence(owed.reference)

          assert %{state: :processed, processed_at: processed_at, processed_receipt_id: proof_id} =
                   read_refund(owed.id)

          assert %DateTime{} = processed_at
          assert is_binary(proof_id)

          assert {:ok, [%{id: ^right_id, state: :held_unconsumed}]} =
                   Entitlements.plan_rights(recipient.credentials)

          assert :ok =
                   SyntheticSuppression.suppress(
                     proof(%{scope: :completed_deletion, subject_id: recipient.account_id})
                   )

          assert :ok = Entitlements.apply_fixture_refund(owed.id)
          assert %{acknowledged_at: nil} = read_refund(owed.id)
          run_recovery(owed.id, "acknowledge")
          assert %{acknowledged_at: %DateTime{}} = read_refund(owed.id)
          assert {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(grant)
          assert {:ok, []} = Entitlements.plan_rights(recipient.credentials)

          assert %{state: :ended, payment_id: payment_id} =
                   Ash.get!(Entitlements.PlanRight, right_id, authorize?: false)

          assert payment_id == payment.id
          assert :ok = Commerce.apply_hosted_payment_evidence(payment.fixture_receipt_id)
          assert {:ok, []} = Entitlements.plan_rights(recipient.credentials)

          assert 202 == send_evidence(key, data, "failed")
          process_evidence(owed.reference)

          assert %{
                   state: :processed,
                   processed_at: ^processed_at,
                   processed_receipt_id: ^proof_id
                 } =
                   read_refund(owed.id)
        after
          if previous,
            do: Application.put_env(:new_you, :fixture_webhook_key, previous),
            else: Application.delete_env(:new_you, :fixture_webhook_key)
        end
      end)
    end)
  end

  test "alternate signed charge success after a processed refund creates no payment or right" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        with_signing_key(fn key ->
          purchase_id = accepted.purchase_id

          %{reference: reference} =
            Ash.get!(Commerce.HostedPaymentReceipt, payment.fixture_receipt_id, authorize?: false)

          charge = charge_data(reference, payment.fixture_transaction_id)
          assert 202 == send_event(key, "charge.success", charge)
          assert [first] = Enum.filter(payment_receipts(reference), &(&1.source == :webhook))
          assert :ok = Commerce.apply_hosted_payment_evidence(first.id)

          assert {:ok, [consequence]} = Commerce.open_plan_payment_consequences(purchase_id)
          assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(consequence)

          assert {:ok, owed} =
                   request(
                     payer.credentials,
                     proof(refund_fields(accepted, payment, payer, recipient))
                   )

          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)

          assert {:ok, %{state: :unresolved}} =
                   Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

          assert_receive {^tag, "POST", "/refund", _, _}
          assert_receive {:refund_at_post, _}

          assert 202 == send_evidence(key, refund_data(owed), "processed")
          process_evidence(owed.reference)
          assert :ok = Commerce.deliver_fixture_refund(owed.id)
          assert %{state: :ended} = ended_right = stored_plan_right(right_id)
          assert [%{state: :processed}] = refunds = purchase_refunds(accepted)

          consequences =
            Commerce.PaymentConsequence
            |> Ash.Query.filter(purchase_id == ^purchase_id)
            |> Ash.read!(authorize?: false)

          assert 202 ==
                   send_event(
                     key,
                     "charge.success",
                     Map.update!(charge, :id, &String.to_integer/1)
                   )

          assert [alternate] =
                   Enum.filter(
                     payment_receipts(reference),
                     &(&1.source == :webhook and &1.id != first.id)
                   )

          assert alternate.digest != first.digest
          assert :ok = Commerce.apply_hosted_payment_evidence(alternate.id)

          assert [^payment] =
                   VerifiedPayment
                   |> Ash.Query.filter(purchase_id == ^purchase_id)
                   |> Ash.read!(authorize?: false)

          assert ^consequences =
                   Commerce.PaymentConsequence
                   |> Ash.Query.filter(purchase_id == ^purchase_id)
                   |> Ash.read!(authorize?: false)

          assert stored_plan_right(right_id) == ended_right
          assert {:ok, []} = Entitlements.plan_rights(recipient.credentials)
          assert purchase_refunds(accepted) == refunds
          refute_received {^tag, "POST", "/refund", _, _}
        end)
      end)
    end)
  end

  test "fresh owning work reads only the original reference after a committed POST loses its response" do
    P805.with_credential_fixture(fn ->
      provider_id = large_provider_id()
      transaction = large_provider_id()

      refund_reply = fn
        %{method: "POST"} = conn, _ ->
          Process.sleep(750)
          Plug.Conn.send_resp(conn, 202, "")

        %{method: "GET", path_info: ["refund", reference]} = conn, _ ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: reference,
              transaction: transaction,
              id: provider_id,
              amount: @amount,
              currency: "ZAR",
              provider: "paystack",
              integration: "local_fixture",
              environment: "test",
              status: "processed"
            }
          })
      end

      with_paid_plan(transaction, refund_reply, fn accepted, payment, payer, recipient, _, tag ->
        fields = refund_fields(accepted, payment, payer, recipient)
        assert {:ok, owed} = request(payer.credentials, proof(fields))
        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)

        assert {:ok, %{state: :unresolved, reference: reference}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        assert_receive {^tag, "POST", "/refund", _, %{"reference" => ^reference}}
        assert_receive {:refund_at_post, _}

        assert {:ok, %{claim_id: claim_id}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        assert Code.ensure_loaded?(NewYou.Commerce.Workers.ReadFixtureRefund)
        read_job_args = %{"primary_key" => %{"id" => owed.id}}
        refute_enqueued(worker: NewYou.Commerce.Workers.ReadFixtureRefund, args: read_job_args)
        make_refund_due(owed.id, %{verify_round: 5})

        cut_refund_work(:read_reserved, fn ->
          NewYou.Commerce.FixtureRefunds.read_due(owed.id)
        end)

        assert %{verify_round: 6, verify_after: %DateTime{}, claim_id: ^claim_id} =
                 read_refund(owed.id)

        refute_received {^tag, "GET", "/refund/" <> ^reference, _, _}
        make_refund_due(owed.id)

        P805.with_rejected_insert("commerce_fixture_refund_receipts", fn reached? ->
          assert %{discard: 1, queues_not_drained: []} =
                   AshOban.Test.schedule_and_run_triggers(
                     {NewYou.Commerce.FixtureRefund, :read_due}
                   )

          assert reached?.()
          assert_receive {^tag, "GET", "/refund/" <> ^reference, _, _}
        end)

        assert [] == refund_receipts(reference)

        assert %{state: :unresolved, verify_round: 6, verify_after: %DateTime{}} =
                 read_refund(owed.id)

        make_refund_due(owed.id)
        run_recovery(owed.id)

        assert_receive {^tag, "GET", "/refund/" <> ^reference, _, _}

        assert %{
                 state: :processed,
                 provider_refund_id: ^provider_id,
                 processed_receipt_id: applied,
                 claim_id: ^claim_id,
                 reference: ^reference,
                 verify_after: nil
               } =
                 read_refund(owed.id)

        with_signing_key(fn key ->
          assert 202 == send_evidence(key, %{refund_data(owed) | id: provider_id}, "processed")
          process_evidence(reference)
          assert %{processed_receipt_id: ^applied} = read_refund(owed.id)

          assert Enum.map(refund_receipts(reference), &{&1.source, &1.state}) ==
                   [{:read, :applied}, {:webhook, :stale}]
        end)

        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, []} = Entitlements.plan_rights(recipient.credentials)
        refute_received {^tag, "POST", "/refund", _, _}
      end)
    end)
  end

  test "independent webhook and pinned-read workers converge on one processed effect" do
    P805.with_credential_fixture(fn ->
      parent = self()
      transaction = large_provider_id()

      replies = fn
        %{method: "GET", path_info: ["refund", reference]} = conn, _ ->
          send(parent, {:read_waiting, self()})

          receive do
            :reply ->
              data =
                refund_data(%{reference: reference, transaction_id: transaction})
                |> Map.put(:status, "processed")

              HostedCheckoutReceiver.json(conn, 200, %{status: true, data: data})
          after
            500 -> Plug.Conn.send_resp(conn, 500, "")
          end

        conn, data ->
          default_refund_reply(conn, data)
      end

      with_paid_plan(transaction, replies, fn accepted, payment, payer, recipient, _, tag ->
        fields = refund_fields(accepted, payment, payer, recipient)
        assert {:ok, owed} = request(payer.credentials, proof(fields))
        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
        assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
        assert_receive {^tag, "POST", "/refund", _, _}
        assert_receive {:refund_at_post, _}

        receipt =
          with_signing_key(fn key ->
            assert 202 == send_evidence(key, refund_data(owed), "processed")
            assert [receipt] = refund_receipts(owed.reference)
            receipt
          end)

        make_refund_due(owed.id)

        read =
          fixture_task(fn ->
            run_contender(parent, fn -> NewYou.Commerce.FixtureRefunds.read_due(owed.id) end)
          end)

        webhook =
          fixture_task(fn ->
            run_contender(parent, fn -> Commerce.apply_fixture_refund_receipt(receipt.id) end)
          end)

        read_pid = read.pid
        webhook_pid = webhook.pid
        assert_receive {:contender, ^read_pid, read_backend}
        assert_receive {:contender, ^webhook_pid, webhook_backend}
        assert read_backend != webhook_backend
        send(read_pid, :go)
        assert_receive {:read_waiting, listener}
        send(webhook_pid, :go)
        send(listener, :reply)
        assert [:ok, :ok] = Task.await_many([read, webhook])

        assert %{state: :processed, processed_receipt_id: applied} = read_refund(owed.id)
        rows = refund_receipts(owed.reference)
        assert Enum.frequencies_by(rows, & &1.state) == %{applied: 1, stale: 1}
        assert Enum.map(rows, & &1.source) == [:webhook, :read]
        assert Enum.find(rows, &(&1.id == applied)).state == :applied
      end)
    end)
  end

  test "a separately qualified excess collection creates one exact payer claim and leaves the paid right" do
    P805.with_credential_fixture(fn ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        assert {:ok, [consequence]} =
                 Commerce.open_plan_payment_consequences(accepted.purchase_id)

        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(consequence)

        original =
          Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
            authorize?: false
          )

        with_signing_key(fn key ->
          excess_id = large_provider_id()

          data = %{
            reference: original.reference,
            id: excess_id,
            amount: @amount,
            currency: "ZAR",
            provider: "paystack",
            integration: "local_fixture",
            environment: "test",
            status: "success"
          }

          assert 202 == send_event(key, "charge.excess", data)
          assert 202 == send_event(key, "charge.excess", data)

          receipts =
            NewYou.Commerce.HostedPaymentReceipt
            |> Ash.Query.filter(reference == ^original.reference and transaction_id == ^excess_id)
            |> Ash.read!(authorize?: false)

          assert [receipt] = receipts
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

          assert [owed] =
                   NewYou.Commerce.FixtureRefund
                   |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                   |> Ash.read!(authorize?: false)

          assert owed.payer_id == payer.account_id
          assert owed.transaction_id == excess_id
          assert owed.amount_minor == @amount
          assert owed.allocation == :excess
          refute owed.payment_id == payment.id

          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
          assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
          assert_receive {^tag, "POST", "/refund", _, %{"transaction" => ^excess_id}}
          assert_receive {:refund_at_post, _}

          assert 202 ==
                   send_evidence(key, %{refund_data(owed) | transaction: excess_id}, "processed")

          process_evidence(owed.reference)
          assert %{state: :processed, allocation: :excess} = read_refund(owed.id)
          assert {:error, :grant_unavailable} = Entitlements.apply_fixture_refund(owed.id)

          assert {:ok, [%{id: ^right_id, state: :held_unconsumed}]} =
                   Entitlements.plan_rights(recipient.credentials)

          assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

          excess_payment = Ash.get!(VerifiedPayment, owed.payment_id, authorize?: false)
          data = %{dispute_data(excess_payment) | outcome: "lost"}
          assert 202 == send_event(key, "fixture.dispute", data)

          assert %{state: :lost, allocation: :excess} =
                   dispute = apply_dispute_receipts(excess_payment)

          assert {:ok, :unresolved} = FixtureDisputes.correction_overlap(dispute.id)
          assert :ok = Commerce.deliver_fixture_dispute(dispute.id)
          assert [%{id: ^right_id}] = plan_rights(recipient)
        end)
      end)
    end)
  end

  test "staff recognises the verified excess and reconciles existing owner evidence without dispatch" do
    NewYou.Proof.P813HoldFixture.with_fixture(fn fixture ->
      with_paid_plan(fn accepted, primary, payer, recipient, _listener, tag ->
        case_id = accepted.purchase_id
        assert {:ok, [consequence]} = Commerce.open_plan_payment_consequences(case_id)
        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(consequence)

        authority =
          staff_authority(fixture, accepted, payer, [
            :finance_reconcile,
            :finance_close,
            :finance_inspect
          ])

        support = commercial_support_grant(fixture, authority.issuer, accepted, payer)
        views = {authority.maker, authority.grants.finance_inspect.id, support.id}

        with_signing_key(fn key ->
          original =
            Ash.get!(Commerce.HostedPaymentReceipt, primary.fixture_receipt_id, authorize?: false)

          request = %{
            purchase_id: case_id,
            payment_id: primary.id,
            allocation: :excess,
            amount_minor: @amount,
            reason: :verified_excess
          }

          denied = {:error, :commercial_correction_unavailable}

          assert 202 ==
                   send_event(
                     key,
                     "charge.excess",
                     charge_data(original.reference, primary.fixture_transaction_id)
                   )

          assert :ok = Commerce.apply_hosted_payment_evidence(original.id)
          assert [] == purchase_refunds(accepted)

          assert denied ==
                   Commerce.propose_fixture_commercial_correction(
                     authority.maker,
                     authority.propose.id,
                     request
                   )

          transaction = large_provider_id()
          excess_event = charge_data(original.reference, transaction)
          assert 202 == send_event(key, "charge.excess", excess_event)
          assert 202 == send_event(key, "charge.excess", excess_event)

          assert [receipt] =
                   Enum.filter(
                     payment_receipts(original.reference),
                     &(&1.transaction_id == transaction)
                   )

          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

          assert [owed] = purchase_refunds(accepted)

          assert %{
                   payer_id: payer_id,
                   amount_minor: @amount,
                   currency: "ZAR",
                   state: :owed,
                   dispatchable?: true,
                   allocation: :excess,
                   transaction_id: ^transaction
                 } = owed

          assert payer_id == payer.account_id
          refute owed.payment_id == primary.id
          assert_case_views(accepted, primary, payer, recipient, views, {:owed, @amount, nil})

          decision = approve_staff_request(authority, %{request | payment_id: owed.payment_id})

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     authority.checker,
                     authority.apply.id,
                     decision
                   )

          assert {:ok, %{refund_id: refund_id}} =
                   Commerce.apply_fixture_commercial_correction(
                     authority.maker,
                     authority.apply.id,
                     decision
                   )

          assert refund_id == owed.id

          assert denied ==
                   Commerce.apply_fixture_commercial_correction(
                     authority.maker,
                     authority.apply.id,
                     decision
                   )

          assert [^owed] = purchase_refunds(accepted)

          assert denied ==
                   Commerce.finish_fixture_commercial_correction(
                     authority.maker,
                     authority.grants.finance_close.id,
                     decision,
                     :close
                   )

          assert {:ok, %{refund_state: :owed}} =
                   Commerce.finish_fixture_commercial_correction(
                     authority.maker,
                     authority.grants.finance_reconcile.id,
                     decision,
                     :reconcile
                   )

          refute_receive {^tag, "POST", "/refund", _, _}
          refute_receive {^tag, "GET", "/refund/" <> _, _, _}

          assert {:ok, %{state: :revoked}} =
                   NewYou.Identity.revoke_fixture_commercial_grant(
                     authority.issuer.credentials,
                     authority.approval.id,
                     authority.apply.id
                   )

          authority = %{
            authority
            | maker: NewYou.Identity.CommercialGrantFixture.step_up!(fixture.actor)
          }

          views = {authority.maker, authority.grants.finance_inspect.id, support.id}

          # Only the existing payer-authorised fixture path may dispatch.
          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, refund_id)
          assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, refund_id)
          assert_receive {^tag, "POST", "/refund", _, %{"transaction" => ^transaction}}

          assert 202 == send_evidence(key, refund_data(owed), "processed")
          assert [pending] = refund_receipts(owed.reference)
          assert pending.state == :pending

          latest = %{
            id: decision,
            state: :applied,
            allocation: :excess,
            amount_minor: @amount,
            closed_at: nil
          }

          assert_case_views(
            accepted,
            primary,
            payer,
            recipient,
            views,
            {:unresolved, @amount, latest}
          )

          worker = Commerce.Workers.ProcessFixtureRefundReceipt
          args = %{"primary_key" => %{"id" => pending.id}}
          for job <- all_enqueued(worker: worker, args: args), do: Oban.delete_job(job.id)
          refute_enqueued(worker: worker, args: args)

          P805.with_rejected_insert("evidence_obligations", fn reached? ->
            assert denied ==
                     Commerce.finish_fixture_commercial_correction(
                       authority.maker,
                       authority.grants.finance_reconcile.id,
                       decision,
                       :reconcile
                     )

            assert reached?.()
          end)

          refute_enqueued(worker: worker, args: args)

          assert %{state: :pending} =
                   Ash.get!(Commerce.FixtureRefundReceipt, pending.id, authorize?: false)

          assert {:ok, %{refund_state: state}} =
                   Commerce.finish_fixture_commercial_correction(
                     authority.maker,
                     authority.grants.finance_reconcile.id,
                     decision,
                     :reconcile
                   )

          assert state != :processed
          assert_enqueued(worker: worker, args: args)
          evidence = commercial_decision_evidence(decision)

          assert [applied] =
                   Enum.filter(
                     evidence,
                     &(&1.evidence_type == :fixture_commercial_correction_applied)
                   )

          assert applied.source_operation_id == decision
          assert applied.grant_id == authority.apply.id
          assert applied.commercial_context["checker_grant_id"] == authority.check.id

          assert applied.commercial_context["binding"] ==
                   Base.encode16(staff_decision(decision).binding, case: :lower)

          reconciliations =
            Enum.filter(
              evidence,
              &(&1.evidence_type == :fixture_commercial_correction_reconciled)
            )

          assert length(reconciliations) == 2
          assert length(Enum.uniq_by(reconciliations, & &1.source_operation_id)) == 2

          assert Enum.all?(reconciliations, fn row ->
                   row.case_id == case_id and row.actor_id == applied.actor_id and
                     row.grant_id == authority.grants.finance_reconcile.id and
                     row.commercial_context["refund_id"] == refund_id and
                     row.commercial_context["payment_id"] == owed.payment_id and
                     row.commercial_context["reason"] == "verified_excess"
                 end)

          denials = Enum.filter(evidence, &(&1.outcome == :denied))

          assert Enum.sort(Enum.map(denials, & &1.commercial_context["operation"])) ==
                   ["apply", "apply", "close", "reconcile"]

          assert Enum.all?(denials, &is_nil(&1.grant_id))

          assert :ok = Commerce.apply_fixture_refund_receipt(pending.id)
          assert :ok = Commerce.apply_fixture_refund_receipt(pending.id)

          assert [
                   %{
                     id: ^refund_id,
                     state: :processed,
                     processed_receipt_id: receipt_id,
                     acknowledged_at: nil
                   }
                 ] = purchase_refunds(accepted)

          assert receipt_id == pending.id

          # The scheduler can succeed with no eligible target delivery.
          assert %{status: {:exit, 1}, cleanup: :confirmed, marker: nil} =
                   refund_recovery_diagnostic(refund_id, "acknowledge")

          assert %{acknowledged_at: nil} = read_refund(refund_id)
          assert_case_views(accepted, primary, payer, recipient, views, {:processed, 0, latest})

          assert {:ok, %{refund_state: :processed, closed_at: %DateTime{} = closed_at}} =
                   Commerce.finish_fixture_commercial_correction(
                     authority.maker,
                     authority.grants.finance_close.id,
                     decision,
                     :close
                   )

          assert {:error, :grant_unavailable} = Entitlements.apply_fixture_refund(refund_id)
          assert [%{id: ^right_id, state: :held_unconsumed}] = plan_rights(recipient)

          assert {:ok, %{payment_id: primary_id, state: :owed}} =
                   Commerce.authorize_fixture_refund(
                     payer.credentials,
                     proof(refund_fields(accepted, primary, payer, recipient))
                   )

          assert primary_id == primary.id

          assert_case_views(
            accepted,
            primary,
            payer,
            recipient,
            views,
            {:owed, @amount, %{latest | closed_at: closed_at}}
          )

          another_recipient = verified_party()

          with_paid_plan(
            payer,
            another_recipient,
            large_provider_id(),
            &default_refund_reply/2,
            fn other, other_payment, _, other_recipient, _, _ ->
              assert {:ok, [effect]} = Commerce.open_plan_payment_consequences(other.purchase_id)
              assert {:ok, %{id: other_right}} = Commerce.deliver_plan_payment_consequence(effect)
              refute other_right == right_id
              refute other_payment.id == owed.payment_id

              assert denied ==
                       Commerce.propose_fixture_commercial_correction(
                         authority.maker,
                         authority.propose.id,
                         %{request | payment_id: other_payment.id}
                       )

              assert :ok =
                       NewYou.Privacy.allow_fixture_commercial_case(
                         payer.account_id,
                         other.purchase_id
                       )

              assert {:ok, %{correction_status: :none}} =
                       Commerce.read_fixture_commercial_case(
                         payer.credentials,
                         other.purchase_id,
                         :payer
                       )

              assert [] == purchase_refunds(other)
              assert [%{id: ^other_right, state: :held_unconsumed}] = plan_rights(other_recipient)
            end
          )
        end)
      end)
    end)
  end

  test "known-reference misses, timeouts and rate limits cap backoff with money still owed" do
    P805.with_credential_fixture(fn ->
      calls = :counters.new(1, [:atomics])

      reply = fn
        %{method: "GET"} = conn, _ ->
          :counters.add(calls, 1, 1)

          case :counters.get(calls, 1) do
            1 ->
              Plug.Conn.send_resp(conn, 404, "")

            2 ->
              conn
              |> Plug.Conn.put_resp_header("retry-after", "180")
              |> Plug.Conn.send_resp(429, "")

            3 ->
              Process.sleep(750)
              Plug.Conn.send_resp(conn, 200, "{}")

            _ ->
              Plug.Conn.send_resp(conn, 500, "")
          end

        conn, data ->
          default_refund_reply(conn, data)
      end

      with_paid_plan(reply, fn accepted, payment, payer, recipient, _, tag ->
        assert {:ok, owed} =
                 request(
                   payer.credentials,
                   proof(refund_fields(accepted, payment, payer, recipient))
                 )

        assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)

        assert {:ok, %{state: :unresolved, reference: reference}} =
                 Commerce.dispatch_fixture_refund(payer.credentials, owed.id)

        assert_receive {^tag, "POST", "/refund", _, _}
        assert_receive {:refund_at_post, _}

        for round <- 1..6 do
          make_refund_due(owed.id)
          assert :ok = NewYou.Commerce.FixtureRefunds.read_due(owed.id)
          assert_receive {^tag, "GET", "/refund/" <> ^reference, _, _}

          assert %{state: :unresolved, verify_round: ^round, verify_after: due} =
                   read_refund(owed.id)

          if round == 2 do
            assert DateTime.diff(due, DateTime.utc_now()) in 175..180
            assert :ok = NewYou.Commerce.FixtureRefunds.read_due(owed.id)
            refute_received {^tag, "GET", _, _, _}
          end
        end

        assert %{state: :unresolved, verify_round: 6, verify_after: due, amount_minor: @amount} =
                 read_refund(owed.id)

        assert %DateTime{} = due
        assert DateTime.diff(due, DateTime.utc_now()) in 895..900
        assert :ok = NewYou.Commerce.FixtureRefunds.read_due(owed.id)
        assert :counters.get(calls, 1) == 6
        refute_received {^tag, _, _, _, _}

        outcomes =
          NewYou.Commerce.FixtureRefundReceipt
          |> Ash.Query.filter(requested_reference == ^reference)
          |> Ash.read!(authorize?: false)
          |> Enum.map(& &1.outcome)

        assert Enum.sort(outcomes) ==
                 Enum.sort([:not_found, :rate_limited, :timeout, :unavailable])

        # A claim retained under the previous final-round rule has no due time.
        Ash.update!(read_refund(owed.id), %{verify_after: nil},
          action: :defer_read,
          authorize?: false
        )

        assert %{failure: 0, discard: 0} =
                 AshOban.Test.schedule_and_run_triggers(
                   {NewYou.Commerce.FixtureRefund, :read_due}
                 )

        assert_receive {^tag, "GET", "/refund/" <> ^reference, _, _}

        assert %{state: :unresolved, verify_round: 6, verify_after: %DateTime{}} =
                 read_refund(owed.id)

        assert :counters.get(calls, 1) == 7
        refute_received {^tag, "POST", "/refund", _, _}
      end)
    end)
  end

  test "signed excess seen before the primary remains recoverable through its existing worker" do
    P805.with_credential_fixture(fn ->
      with_unpaid_plan(fn accepted, payer, recipient, reference, transaction, tag ->
        with_signing_key(fn key ->
          excess = charge_data(reference, large_provider_id())
          assert 202 == send_event(key, "charge.excess", excess)
          assert 202 == send_event(key, "charge.excess", excess)
          assert [receipt] = payment_receipts(reference)
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

          assert [%{state: :pending, classification: :awaiting_primary}] =
                   payment_receipts(reference)

          assert [] == purchase_refunds(accepted)
          assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

          assert 202 == send_event(key, "charge.success", charge_data(reference, transaction))
          assert primary = Enum.find(payment_receipts(reference), &(&1.id != receipt.id))
          assert :ok = Commerce.apply_hosted_payment_evidence(primary.id)

          refute_enqueued(
            worker: NewYou.Commerce.Workers.ProcessFixtureReceipt,
            args: %{"primary_key" => %{"id" => receipt.id}}
          )

          assert %{failure: 0, discard: 0} =
                   AshOban.Test.schedule_and_run_triggers(
                     {NewYou.Commerce.HostedPaymentReceipt, :process_fixture_receipt}
                   )

          assert [scheduled_owed] = purchase_refunds(accepted)
          assert 202 == send_event(key, "charge.excess", excess)
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

          assert [
                   %{
                     payer_id: payer_id,
                     transaction_id: transaction,
                     amount_minor: @amount,
                     allocation: :excess,
                     id: obligation_id
                   }
                 ] = purchase_refunds(accepted)

          assert obligation_id == scheduled_owed.id
          assert payer_id == payer.account_id
          assert transaction == excess.id
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert {:ok, %{id: right}} = Commerce.deliver_plan_payment_consequence(grant)
          assert {:ok, [%{id: ^right}]} = Entitlements.plan_rights(recipient.credentials)
          refute_received {^tag, _, _, _, _}
        end)
      end)
    end)
  end

  test "concurrent primary and excess receipts preserve one benefit and reject genuine conflicts" do
    P805.with_credential_fixture(fn ->
      with_unpaid_plan(fn accepted, payer, recipient, reference, transaction, tag ->
        with_signing_key(fn key ->
          primary = charge_data(reference, transaction)
          excess = charge_data(reference, large_provider_id())
          assert 202 == send_event(key, "charge.success", primary)
          assert 202 == send_event(key, "charge.excess", excess)
          receipts = payment_receipts(reference)
          assert success = Enum.find(receipts, &(&1.outcome == :succeeded))
          assert extra = Enum.find(receipts, &(&1.outcome == :excess))

          assert [:ok, :ok] =
                   compete_on_connections([receipt_work(success), receipt_work(extra)])

          assert 202 == send_event(key, "charge.excess", primary)
          assert 202 == send_event(key, "charge.excess", %{excess | amount: @amount - 1})

          assert 202 ==
                   send_event(key, "charge.excess", %{excess | id: String.to_integer(excess.id)})

          assert %{failure: 0, discard: 0} =
                   AshOban.Test.schedule_and_run_triggers(
                     {NewYou.Commerce.HostedPaymentReceipt, :process_fixture_receipt}
                   )

          assert Enum.frequencies_by(payment_receipts(reference), & &1.classification) == %{
                   applied: 1,
                   excess_recorded: 1,
                   replayed: 1,
                   payment_conflict: 1,
                   source_mismatch: 1
                 }

          assert [%{payer_id: payer_id, amount_minor: @amount, allocation: :excess}] =
                   purchase_refunds(accepted)

          assert payer_id == payer.account_id
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert {:ok, %{id: right}} = Commerce.deliver_plan_payment_consequence(grant)
          assert {:ok, [%{id: ^right}]} = Entitlements.plan_rights(recipient.credentials)
          refute_received {^tag, _, _, _, _}
        end)
      end)
    end)
  end

  defp receipt_work(receipt), do: fn -> Commerce.apply_hosted_payment_evidence(receipt.id) end

  defp charge_data(reference, transaction) do
    %{
      reference: reference,
      id: transaction,
      amount: @amount,
      currency: "ZAR",
      status: "success",
      provider: "paystack",
      integration: "local_fixture",
      environment: "test"
    }
  end

  defp payment_receipts(reference) do
    NewYou.Commerce.HostedPaymentReceipt
    |> Ash.Query.filter(reference == ^reference)
    |> Ash.read!(authorize?: false)
  end

  defp purchase_refunds(accepted) do
    NewYou.Commerce.FixtureRefund
    |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
    |> Ash.read!(authorize?: false)
  end

  test "cleanup removes owned negative receipts and jobs while an unrelated sentinel survives" do
    with_signing_key(fn key ->
      {sentinel, sentinel_job} =
        Sandbox.unboxed_run(Repo, fn ->
          observation = put_unknown_receipt(key, false)
          {observation, receipt_job(observation.id)}
        end)

      try do
        {owned, owned_job} =
          P805.with_credential_fixture(fn ->
            observation = put_unknown_receipt(key, true)
            assert :ok = Commerce.apply_fixture_refund_receipt(observation.id)

            assert %{state: :quarantined} =
                     Ash.get!(NewYou.Commerce.FixtureRefundReceipt, observation.id,
                       authorize?: false
                     )

            {observation, receipt_job(observation.id)}
          end)

        Sandbox.unboxed_run(Repo, fn ->
          assert {:ok, nil} =
                   Ash.get(NewYou.Commerce.FixtureRefundReceipt, owned.id,
                     authorize?: false,
                     error?: false
                   )

          refute Repo.get(Oban.Job, owned_job.id)
          assert Ash.get!(NewYou.Commerce.FixtureRefundReceipt, sentinel.id, authorize?: false)
          assert Repo.get(Oban.Job, sentinel_job.id)
        end)
      after
        P805.with_credential_fixture(fn -> P805.track_webhook_receipt_digest(sentinel.digest) end)
      end
    end)
  end

  test "refund correction and retry-after queries keep restricted values out of telemetry" do
    P805.with_credential_fixture(fn ->
      reply = fn
        %{method: "GET"} = conn, _ ->
          conn
          |> Plug.Conn.put_resp_header("retry-after", "180")
          |> Plug.Conn.send_resp(429, "")

        conn, data ->
          default_refund_reply(conn, data)
      end

      with_paid_plan(reply, fn accepted, payment, payer, recipient, _, tag ->
        refund = dispatch_claim(accepted, payment, payer, recipient, tag)

        original =
          Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
            authorize?: false
          )

        canaries = [
          refund.reference,
          original.reference,
          refund.transaction_id,
          refund_data(refund).id,
          payer.account_id,
          recipient.account_id
        ]

        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, %{id: right}} = Commerce.deliver_plan_payment_consequence(grant)

        direct_failure =
          observe_restricted_metadata(
            canaries,
            fn ->
              assert {:error, :grant_unavailable} = Entitlements.apply_fixture_refund(refund.id)
            end,
            :direct_failure
          )

        make_refund_due(refund.id)

        rate_limit_failure =
          P805.with_rejected_insert("commerce_fixture_refund_receipts", fn reached? ->
            leaked? =
              observe_restricted_metadata(
                canaries,
                fn ->
                  assert {:error, :refund_unavailable} =
                           NewYou.Commerce.FixtureRefunds.read_due(refund.id)
                end,
                :rate_limit_failure
              )

            assert reached?.()
            leaked?
          end)

        assert_receive {^tag, "GET", "/refund/" <> _, _, _}
        assert_receive {:refund_event, :rate_limit_failure, {:checkpoint, :read_reserved}}
        assert DateTime.diff(read_refund(refund.id).verify_after, DateTime.utc_now()) in 175..180
        assert [] == refund_receipts(refund.reference)

        with_signing_key(fn key ->
          receipt = processed_receipt(key, refund, refund_data(refund).id)
          assert :ok = Commerce.apply_fixture_refund_receipt(receipt.id)
        end)

        direct_effect =
          observe_restricted_metadata(
            canaries,
            fn ->
              assert :ok = Entitlements.apply_fixture_refund(refund.id)
            end,
            :direct_effect
          )

        assert %{state: :ended} = Ash.get!(Entitlements.PlanRight, right, authorize?: false)

        scheduled_delivery =
          observe_restricted_metadata(
            canaries,
            fn ->
              assert %{failure: 0, discard: 0, success: success} =
                       AshOban.Test.schedule_and_run_triggers(
                         {NewYou.Commerce.FixtureRefund, :deliver}
                       )

              assert success > 0
            end,
            :scheduled_delivery
          )

        assert %{acknowledged_at: %DateTime{}} = read_refund(refund.id)

        assert %{
                 direct_failure: :clean,
                 rate_limit_failure: :clean,
                 direct_effect: :clean,
                 scheduled_delivery: :clean
               } ==
                 %{
                   direct_failure: direct_failure,
                   rate_limit_failure: rate_limit_failure,
                   direct_effect: direct_effect,
                   scheduled_delivery: scheduled_delivery
                 }
      end)
    end)
  end

  defp observe_restricted_metadata(values, operation, phase) do
    handler = {__MODULE__, make_ref()}

    needles =
      Enum.flat_map(values, fn value ->
        case Ecto.UUID.dump(value) do
          {:ok, dumped} -> [value, dumped]
          :error -> [value]
        end
      end)

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:new_you, :repo, :query],
          [:new_you, :commerce, :fixture_refund, :checkpoint]
        ],
        &__MODULE__.capture_refund_metadata/4,
        {self(), phase, needles}
      )

    try do
      Repo.query!("SELECT 1")
      assert_receive {:refund_event, ^phase, :query}
      operation.()

      receive do
        {:refund_event, ^phase, {:restricted, source, keys, command}} -> {source, keys, command}
      after
        0 -> :clean
      end
    after
      :telemetry.detach(handler)
    end
  end

  @doc false
  def capture_refund_metadata(event, _measurements, metadata, {observer, phase, needles}) do
    case {:binary.match(:erlang.term_to_binary(metadata), needles), event} do
      {:nomatch, [:new_you, :repo, :query]} ->
        send(observer, {:refund_event, phase, :query})

      {:nomatch, _} ->
        send(observer, {:refund_event, phase, {:checkpoint, metadata.stage}})

      {{_, _}, _} ->
        keys =
          for {key, value} <- metadata,
              :binary.match(:erlang.term_to_binary(value), needles) != :nomatch,
              do: key

        command = metadata |> Map.get(:query, "") |> String.split(" ", parts: 2) |> hd()
        verb = if command in ["SELECT", "INSERT", "UPDATE", "DELETE"], do: command, else: "other"
        send(observer, {:refund_event, phase, {:restricted, metadata[:source], keys, verb}})
    end
  end

  defp put_unknown_receipt(key, track?) do
    reference = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    data = refund_data(%{reference: reference, transaction_id: large_provider_id()})
    assert 202 == send_evidence(key, data, "processed", track?: track?)

    NewYou.Commerce.FixtureRefundReceipt
    |> Ash.Query.filter(reference == ^reference)
    |> Ash.read_one!(authorize?: false)
  end

  defp receipt_job(id) do
    NewYou.Commerce.Workers.ProcessFixtureRefundReceipt.new(%{"primary_key" => %{"id" => id}})
    |> Oban.insert!()
  end

  defp with_signing_key(fun) do
    key = :crypto.strong_rand_bytes(32)
    previous = Application.get_env(:new_you, :fixture_webhook_key)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      fun.(key)
    after
      if previous,
        do: Application.put_env(:new_you, :fixture_webhook_key, previous),
        else: Application.delete_env(:new_you, :fixture_webhook_key)
    end
  end

  defp run_recovery(id, phase \\ "read") do
    assert %{status: :ok, cleanup: :confirmed, marker: :well221_completed} =
             refund_recovery_diagnostic(id, phase)
  end

  defp refund_recovery_diagnostic(id, phase) do
    {executable, arguments} =
      FreshMix.command(["run", "--no-compile", "test/proof/well221_refund_restart.exs"])

    payload = Jason.encode!(%{refund_id: id, phase: phase})
    P815Port.run(executable, arguments, payload, 60_000)
  end

  defp make_refund_due(id, attrs \\ %{}) do
    Ash.update!(
      read_refund(id),
      Map.put(attrs, :verify_after, DateTime.add(DateTime.utc_now(), -1)),
      action: :defer_read,
      authorize?: false
    )
  end

  defp refund_data(refund) do
    %{
      reference: refund.reference,
      transaction: refund.transaction_id,
      id: large_provider_id(refund.reference),
      amount: @amount,
      currency: "ZAR",
      provider: "paystack",
      integration: "local_fixture",
      environment: "test"
    }
  end

  defp send_evidence(key, data, status, options \\ []) do
    send_event(key, "refund." <> status, Map.put(data, :status, status), options)
  end

  defp send_event(key, event, data, options \\ []) do
    raw = Jason.encode!(%{event: event, data: data})
    digest = :crypto.hash(:sha256, raw)
    if Keyword.get(options, :track?, true), do: P805.track_webhook_receipt_digest(digest)

    signature =
      if Keyword.get(options, :authenticated?, true),
        do: Base.encode16(:crypto.mac(:hmac, :sha512, key, raw), case: :lower),
        else: String.duplicate("0", 128)

    raw = if Keyword.get(options, :modified?, false), do: raw <> " ", else: raw

    conn =
      Plug.Test.conn(:post, "/__test/commerce/fixture-webhook", raw)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("x-newyou-fixture-signature", signature)

    NewYouWeb.Endpoint.call(conn, []).status
  end

  defp process_evidence(reference) do
    reference
    |> refund_receipts()
    |> Enum.each(fn receipt -> assert :ok = Commerce.apply_fixture_refund_receipt(receipt.id) end)
  end

  defp refund_receipts(reference) do
    NewYou.Commerce.FixtureRefundReceipt
    |> Ash.Query.filter(reference == ^reference)
    |> Ash.Query.sort(:id)
    |> Ash.read!(authorize?: false)
  end

  defp read_refund(id), do: Ash.get!(NewYou.Commerce.FixtureRefund, id, authorize?: false)

  defp refund_fields(accepted, payment, payer, recipient) do
    %{
      scope: :hosted_refund_authorization,
      purchase_id: accepted.purchase_id,
      quote_id: accepted.terms.quote_id,
      payment_id: payment.id,
      transaction_id: payment.fixture_transaction_id,
      payer_id: payer.account_id,
      recipient_id: recipient.account_id,
      amount_minor: @amount,
      currency: "ZAR",
      allocation: :plan
    }
  end

  # Use the actual commerce qualification and pin, with separate payer and recipient.
  defp with_paid_plan(refund_reply \\ &default_refund_reply/2, fun) do
    with_paid_plan(large_provider_id(), refund_reply, fun)
  end

  defp with_paid_plan(transaction, refund_reply, fun) do
    with_paid_plan(verified_party(), verified_party(), transaction, refund_reply, fun)
  end

  defp with_paid_plan(payer, recipient, transaction, refund_reply, fun) do
    with_checkout(payer, recipient, transaction, refund_reply, fn accepted,
                                                                  reference,
                                                                  listener,
                                                                  tag ->
      assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
      assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, _}

      assert [payment] =
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
               |> Ash.read!(authorize?: false)

      assert payment.fixture_transaction_id == transaction
      fun.(accepted, payment, payer, recipient, listener, tag)
    end)
  end

  defp fixture_task(callback) do
    Task.async(fn -> FixtureFailure.protect(:worker, callback) end)
  end

  defp race_staff_invalidation(resource, invalidate, apply) do
    parent = self()

    revoker = fixture_task(fn -> hold_invalidation(parent, resource, invalidate) end)

    assert_receive :invalidation_written, 3_000

    applier =
      fixture_task(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:invalidation_race_backend, backend})
          apply.()
        end)
      end)

    assert_receive {:invalidation_race_backend, backend}, 3_000
    assert_applier_blocked(backend)
    send(revoker.pid, :commit_invalidation)
    assert {:ok, :ok} = Task.await(revoker)
    Task.await(applier)
  end

  defp hold_invalidation(parent, resource, invalidate) do
    Sandbox.unboxed_run(Repo, fn ->
      Ash.transact(resource, fn ->
        invalidate.()
        send(parent, :invalidation_written)

        receive do
          :commit_invalidation -> :ok
        end
      end)
    end)
  end

  defp assert_applier_blocked(backend) do
    deadline = System.monotonic_time(:millisecond) + 3_000

    blocking = fn blocking ->
      result = Repo.query!("SELECT cardinality(pg_blocking_pids($1))", [backend])

      case result.rows do
        [[count]] when count > 0 ->
          :ok

        [[0]] ->
          assert System.monotonic_time(:millisecond) < deadline
          Process.sleep(10)
          blocking.(blocking)
      end
    end

    blocking.(blocking)
  end

  defp race_staff_apply(apply) do
    parent = self()

    tasks = Enum.map(1..2, fn _ -> fixture_task(fn -> wait_to_apply(parent, apply) end) end)

    backends =
      for task <- tasks do
        pid = task.pid
        assert_receive {:apply_ready, ^pid, backend}, 3_000
        backend
      end

    assert length(Enum.uniq(backends)) == 2
    Enum.each(tasks, &send(&1.pid, :apply))
    Task.await_many(tasks, 10_000)
  end

  defp wait_to_apply(parent, apply) do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
      send(parent, {:apply_ready, self(), backend})

      receive do
        :apply -> apply.()
      end
    end)
  end

  defp with_staff_plan(scopes \\ [], fun) do
    NewYou.Proof.P813HoldFixture.with_fixture(fn fixture ->
      with_paid_plan(fn accepted, payment, payer, recipient, _listener, tag ->
        assert {:ok, [effect]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(effect)

        authority = staff_authority(fixture, accepted, payer, scopes)

        request = %{
          purchase_id: accepted.purchase_id,
          payment_id: payment.id,
          allocation: :plan,
          amount_minor: accepted.terms.amount_minor,
          reason: :unused_component
        }

        fun.(accepted, payment, payer, recipient, tag, authority, request)
      end)
    end)
  end

  defp close_staff_request(authority, decision),
    do:
      Commerce.finish_fixture_commercial_correction(
        authority.maker,
        authority.grants.finance_close.id,
        decision,
        :close
      )

  defp settle_plan_staff_refund(id) do
    refund = read_refund(id)

    assert {:ok, receipt} =
             Commerce.receive_fixture_commercial_settlement(
               proof(%{
                 scope: :s3_commercial_settlement,
                 refund_id: id,
                 purchase_id: refund.purchase_id,
                 payment_id: refund.payment_id,
                 amount_minor: refund.amount_minor,
                 currency: refund.currency,
                 allocation: :plan,
                 outcome: :processed
               })
             )

    assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
    Commerce.deliver_fixture_refund(id)
  end

  defp apply_staff_request(authority, decision),
    do:
      Commerce.apply_fixture_commercial_correction(authority.maker, authority.apply.id, decision)

  defp commercial_decision_evidence(decision) do
    NewYou.Audit.EvidenceObligation
    |> Ash.Query.filter(
      commercial_context[:decision_id] == ^decision or
        commercial_context[:attempted_decision_id] == ^decision
    )
    |> Ash.read!(authorize?: false)
  end

  defp staff_decision(id),
    do: Ash.get!(Commerce.FixtureCommercialDecision, id, authorize?: false)

  defp commercial_support_grant(fixture, issuer, accepted, payer) do
    alias NewYou.Identity.CommercialGrantFixture, as: Grants

    approval =
      Grants.approve(
        accepted.purchase_id,
        payer.account_id,
        issuer,
        fixture.approver,
        :approve_support_commercial_grant
      )

    Grants.issue!(issuer, approval, fixture.actor, :support_commercial_read)
  end

  defp assert_case_views(
         accepted,
         primary,
         payer,
         recipient,
         {staff, finance, support},
         {status, outstanding, latest}
       ) do
    case_id = accepted.purchase_id
    rights = %{plan: :held_unconsumed}

    common = %{
      case_reference: case_id,
      product: :plan,
      components: [:plan],
      commercial_status: :verified,
      correction_status: status
    }

    assert {:ok, support_view} =
             Commerce.read_fixture_commercial_case(staff, case_id, {:support, support})

    assert support_view == Map.put(common, :right_status, rights)

    contract = %{
      currency: "ZAR",
      amount_minor: @amount,
      allocation_version: accepted.terms.allocation_version,
      accepted_allocation: accepted.terms.components
    }

    payer_view = Map.merge(common, contract)

    assert {:ok, ^payer_view} =
             Commerce.read_fixture_commercial_case(payer.credentials, case_id, :payer)

    finance_view =
      Map.merge(payer_view, %{
        right_status: rights,
        payer_id: payer.account_id,
        recipient_id: recipient.account_id,
        payment_id: primary.id,
        outstanding_amount_minor: outstanding,
        latest_decision: latest
      })

    assert {:ok, ^finance_view} =
             Commerce.read_fixture_commercial_case(staff, case_id, {:finance, finance})

    recipient_view = %{case_reference: case_id, components: [:plan], right_status: rights}

    assert {:ok, ^recipient_view} =
             Commerce.read_fixture_commercial_case(recipient.credentials, case_id, :recipient)
  end

  defp approved_staff_plan_correction(fixture, accepted, payer, payment) do
    case_id = accepted.purchase_id
    assert {:ok, [consequence]} = Commerce.open_plan_payment_consequences(case_id)
    assert {:ok, _} = Commerce.deliver_plan_payment_consequence(consequence)
    authority = staff_authority(fixture, accepted, payer)

    decision =
      approve_staff_request(authority, %{
        purchase_id: case_id,
        payment_id: payment.id,
        allocation: :plan,
        amount_minor: accepted.terms.amount_minor,
        reason: :unused_component
      })

    fn ->
      Commerce.apply_fixture_commercial_correction(authority.maker, authority.apply.id, decision)
    end
  end

  defp staff_authority(fixture, accepted, payer, scopes \\ []) do
    alias NewYou.Identity.CommercialGrantFixture, as: Grants

    case_id = accepted.purchase_id
    issuer = NewYou.Proof.P813HoldFixture.factor_member()

    approval =
      Grants.approve(
        case_id,
        payer.account_id,
        issuer,
        fixture.approver,
        :approve_finance_commercial_grant
      )

    Grants.step_up!(issuer)
    propose = Grants.issue!(issuer, approval, fixture.actor, :finance_correct_propose)
    check = Grants.issue!(issuer, approval, fixture.reviewer, :finance_correct_approve)
    apply = Grants.issue!(issuer, approval, fixture.actor, :finance_correct_apply)
    optional = Map.new(scopes, &{&1, Grants.issue!(issuer, approval, fixture.actor, &1)})
    maker = Grants.step_up!(fixture.actor)
    checker = Grants.step_up!(fixture.reviewer)
    assert :ok = NewYou.Privacy.allow_fixture_commercial_case(payer.account_id, case_id)

    %{
      grants: optional,
      issuer: issuer,
      approval: approval,
      propose: propose,
      check: check,
      apply: apply,
      maker: maker,
      checker: checker
    }
  end

  defp approve_staff_request(authority, request) do
    assert {:ok, %{id: decision}} =
             Commerce.propose_fixture_commercial_correction(
               authority.maker,
               authority.propose.id,
               request
             )

    assert {:ok, %{state: :approved}} =
             Commerce.review_fixture_commercial_correction(
               authority.checker,
               authority.check.id,
               decision,
               :approve
             )

    decision
  end

  defp exercise_staff_dispute_race(:dispute_first, apply, accepted, payment, key) do
    receipt = receive_commercial_dispute(key, payment)

    assert {:error, :commercial_correction_unavailable} =
             race_staff_invalidation(
               Commerce.Purchase,
               fn -> assert :ok = Commerce.apply_fixture_dispute_receipt(receipt) end,
               apply
             )

    assert %{state: :contested} = dispute_for_payment(payment)
    assert [] == purchase_refunds(accepted)
  end

  defp exercise_staff_dispute_race(:staff_first, apply, accepted, payment, key) do
    parent = self()
    data = dispute_data(payment)

    :ok =
      P805.track_webhook_receipt_digest(
        :crypto.hash(:sha256, Jason.encode!(%{event: "fixture.dispute", data: data}))
      )

    hook = {:staff_apply_race, make_ref()}

    :ok =
      :telemetry.attach(
        hook,
        [:new_you, :commerce, :fixture_commercial_decision, :checkpoint],
        &hold_staff_obligation/4,
        parent
      )

    applier = fixture_task(fn -> Sandbox.unboxed_run(Repo, apply) end)

    try do
      pid = applier.pid
      assert_receive {:staff_obligation_written, ^pid}, 3_000
      dispute = fixture_task(fn -> classify_competing_dispute(parent, key, payment, data) end)
      assert_receive {:invalidation_race_backend, backend}, 3_000

      refute Task.yield(dispute, 300),
             "dispute completed before the staff transaction released its lock"

      assert_applier_blocked(backend)
      send(applier.pid, :commit_staff_apply)
      assert {:ok, %{state: :applied, refund_id: refund_id}} = Task.await(applier)
      assert :ok = Task.await(dispute)
      assert [%{id: ^refund_id, state: :owed, claim_id: nil}] = purchase_refunds(accepted)
      assert %{state: :contested, id: dispute_id} = dispute_for_payment(payment)
      assert {:ok, :refund_owed} = FixtureDisputes.correction_overlap(dispute_id)
    after
      send(applier.pid, :commit_staff_apply)
      :telemetry.detach(hook)
    end
  end

  defp receive_commercial_dispute(key, payment) do
    assert 202 == send_event(key, "fixture.dispute", dispute_data(payment))
    assert [%{id: receipt, state: :pending}] = dispute_receipts(payment)
    receipt
  end

  defp hold_staff_obligation(_, _, %{stage: :obligation_written}, parent) do
    send(parent, {:staff_obligation_written, self()})

    receive do
      :commit_staff_apply -> :ok
    end
  end

  defp hold_staff_obligation(_, _, _, _), do: :ok

  defp classify_competing_dispute(parent, key, payment, data) do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
      send(parent, {:invalidation_race_backend, backend})
      assert 202 == send_event(key, "fixture.dispute", data, track?: false)
      assert [%{id: receipt, state: :pending}] = dispute_receipts(payment)
      Commerce.apply_fixture_dispute_receipt(receipt)
    end)
  end

  defp prepare_commercial_refund_recovery(component, refund_id, right_id) do
    for [id, _, _, _] <- refund_delivery_jobs(refund_id), do: Oban.delete_job(id)
    assert [] == refund_delivery_jobs(refund_id)
    assert %{state: :processed, acknowledged_at: nil} = read_refund(refund_id)

    case component do
      :plan ->
        # Commerce committed; the exact right has not been ended and no work exists.
        assert %{state: :held_unconsumed} = stored_plan_right(right_id)

      :assessment ->
        # The owner ended the right before process loss prevented acknowledgement.
        assert :ok = Entitlements.apply_fixture_refund(refund_id)
        assert %{state: :ended} = stored_plan_right(right_id)
        assert %{acknowledged_at: nil} = read_refund(refund_id)
        seed_exhausted_refund_delivery(refund_id)
    end
  end

  defp seed_exhausted_refund_delivery(refund_id) do
    job =
      Commerce.Workers.DeliverFixtureRefund.new(
        %{"primary_key" => %{"id" => refund_id}},
        max_attempts: 1
      )
      |> Oban.insert!()

    # Seed only the persisted terminal scheduler state of this test-owned job.
    Repo.update!(Ecto.Changeset.change(job, state: "discarded", attempt: 1))
    assert [[job.id, "discarded", 1, 1]] == refund_delivery_jobs(refund_id)
  end

  defp stored_component_rights(purchase, payment) do
    Entitlements.PlanRight
    |> Ash.Query.filter(purchase_id == ^purchase and payment_id == ^payment)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.component, &1})
  end

  defp refund_delivery_jobs(refund_id) do
    Repo.query!(
      """
      SELECT id, state, attempt, max_attempts FROM oban_jobs
      WHERE worker = $1 AND args->'primary_key'->>'id' = $2
      ORDER BY id
      """,
      [inspect(Commerce.Workers.DeliverFixtureRefund), refund_id]
    ).rows
  end

  defp with_paid_commercial_bundle(fun) do
    payer = verified_party()
    recipient = verified_party()
    establish_clear_eligibility(recipient)
    transaction = large_provider_id()

    with_checkout(
      payer,
      recipient,
      transaction,
      &default_refund_reply/2,
      fn accepted, reference, _listener, tag ->
        assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
        assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, _}

        assert [payment] =
                 VerifiedPayment
                 |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                 |> Ash.read!(authorize?: false)

        assert {:ok, consequence} =
                 Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

        fun.(accepted, payment, payer, recipient, consequence, tag)
      end,
      fn -> publish!(:bundle) end,
      :bundle
    )
  end

  defp with_unpaid_plan(fun) do
    payer = verified_party()
    recipient = verified_party()

    transaction = large_provider_id()

    with_checkout(payer, recipient, transaction, &default_refund_reply/2, fn accepted,
                                                                             reference,
                                                                             _listener,
                                                                             tag ->
      fun.(accepted, payer, recipient, reference, transaction, tag)
    end)
  end

  defp with_checkout(
         payer,
         recipient,
         transaction,
         refund_reply,
         fun,
         publish \\ fn -> publish!(:plan, %{amount_minor: @amount, plan_list_minor: @amount}) end,
         product \\ :plan
       ) do
    publish.()
    authority = parties(payer, recipient)
    quote = quote!(authority, product)
    assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    parent = self()

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
          HostedCheckoutReceiver.success(conn, fields)

        %{method: "POST", path_info: ["refund"]} = conn,
        %{"reference" => refund_reference} = data ->
          visible =
            Sandbox.unboxed_run(Repo, fn ->
              NewYou.Commerce.FixtureRefund
              |> Ash.Query.filter(reference == ^refund_reference)
              |> Ash.read_one!(authorize?: false)
            end)

          send(parent, {:refund_at_post, visible})
          refund_reply.(conn, data)

        %{method: "GET", path_info: ["refund", _]} = conn, data ->
          refund_reply.(conn, data)

        %{method: "GET", path_info: ["__test", "dispute", _]} = conn, data ->
          refund_reply.(conn, data)

        %{method: "GET", path_info: ["transaction", "verify", ^reference]} = conn, _ ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: reference,
              id: transaction,
              amount: accepted.terms.amount_minor,
              currency: "ZAR",
              status: "success",
              provider: "paystack",
              integration: "local_fixture",
              environment: "test"
            }
          })
      end,
      fn listener, tag ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert_receive {^tag, "POST", "/transaction/initialize", _, _}
        fun.(accepted, reference, listener, tag)
      end
    )
  end

  defp default_refund_reply(conn, _), do: Plug.Conn.send_resp(conn, 409, "")

  defp request(credentials, authorization) do
    Commerce.authorize_fixture_refund(credentials, authorization)
  end
end
