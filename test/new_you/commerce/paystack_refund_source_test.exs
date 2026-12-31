defmodule NewYou.Commerce.PaystackRefundSourceTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2, put_private: 3]

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Repo}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants
  alias NewYou.Commerce.{FixtureCommercialDecision, PaymentConsequence}
  alias NewYou.Commerce.{FixtureCommercialDecisions, FixtureRefund}
  alias NewYou.Commerce.{FixtureRefundReceipt, FixtureRefunds}
  alias NewYou.Entitlements.PlanRight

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
    PaystackRefundUnresolvedObservation,
    PaystackRefundRound,
    PaystackRefundSource,
    PaystackDisputeCase,
    PaystackDisputeEvidence,
    PaystackDisputeException,
    PaystackDisputeFence,
    PaystackDisputeReceipt,
    Purchase,
    VerifiedPayment
  }

  alias NewYou.Proof.CommercialCurrencyMarker
  alias NewYou.Proof.{FreshMix, P813HoldFixture, P815Port, PrivilegedAccessSeam}

  import NewYou.Commerce.OfferFixtures
  require Ash.Query

  @endpoint NewYouWeb.Endpoint
  @commercial_case_salt "fp002 commercial case operator state"
  @commercial_case_en "/dev/operator/commercial-case/en"
  @commercial_case_af "/dev/operator/commercial-case/af"
  @commercial_case_clock {FixtureCommercialDecisions, :clock}

  test "list discovery schedules recovery of an exact claimed pending payment" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      {accepted, reference} = provider_plan_checkout(payer, recipient, initialize?: true)
      attempt = Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)
      assert is_binary(attempt.claim_id)
      assert is_nil(attempt.verify_after)
      now = DateTime.utc_now()

      row =
        paystack_verify(reference, large_provider_id())
        |> Map.put("created_at", DateTime.to_iso8601(DateTime.add(now, -30)))

      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, forged_window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      forged = Map.merge(row, %{"amount" => 39_901, "requested_amount" => 39_901})

      assert :ok =
               scan.read_provider_page(forged_window.id, now, fn _, _, _, _ ->
                 {:ok, [forged], :terminal}
               end)

      forged_observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^forged_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(forged_observation.id, DateTime.add(now, 1))
      assert is_nil(Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false).verify_after)

      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                 {:ok, [row, Map.put(row, "status", "unknown-provider-status")], :terminal}
               end)

      observations =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^window.id)
        |> Ash.read!(authorize?: false)

      observation = Enum.find(observations, &Map.has_key?(&1.payload, "outcome"))
      unknown = Enum.find(observations, &(not Map.has_key?(&1.payload, "outcome")))

      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1))
      assert :ok = scan.qualify(unknown.id, DateTime.add(now, 1))

      assert %{state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      assert %DateTime{} =
               Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false).verify_after

      reply = fn conn, _ -> HostedCheckoutReceiver.json(conn, 200, %{status: true, data: row}) end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        Application.put_env(:new_you, :paystack_list_loopback, listener)
        Process.put({HostedDispatch, :provider_list_attempt}, accepted.attempt_id)

        try do
          result =
            AshOban.Test.schedule_and_run_triggers(
              {HostedDispatch, :verify_provider_list_reference}
            )

          assert %{success: count, failure: 0, discard: 0, queues_not_drained: []} = result
          assert count >= 1
        after
          Application.delete_env(:new_you, :paystack_list_loopback)
          Process.delete({HostedDispatch, :provider_list_attempt})
        end

        assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, %{}}
      end)

      assert [%VerifiedPayment{id: payment_id}] =
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
               |> Ash.read!(authorize?: false)

      assert {:ok, [consequence_id]} =
               Commerce.open_plan_payment_consequences(accepted.purchase_id)

      assert {:ok, %NewYou.Entitlements.PlanRight{payment_id: ^payment_id}} =
               Commerce.deliver_plan_payment_consequence(consequence_id)

      assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
      assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)
      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      assert :ok = scan.qualify(unknown.id, DateTime.add(now, 1_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, unknown.id, authorize?: false)
    end)
  end

  for {http_status, transaction_status, reason} <- [
        {200, "failed", :payment_failed},
        {200, "abandoned", :checkout_abandoned},
        {503, nil, :verification_unavailable},
        {429, nil, :verification_unavailable}
      ] do
    test "provider List Verify retains #{reason} for HTTP #{http_status}" do
      with_dispute_fixture_key(fn ->
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        {accepted, reference} = provider_plan_checkout(payer, recipient, initialize?: true)
        attempt = Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)
        due = DateTime.utc_now()

        assert {:ok, _} =
                 Ash.update(attempt, %{verify_after: due},
                   action: :schedule_list_recovery,
                   authorize?: false
                 )

        row =
          paystack_verify(reference, large_provider_id())
          |> Map.put("status", unquote(transaction_status))

        reply = fn conn, _ ->
          HostedCheckoutReceiver.json(conn, unquote(http_status), %{status: true, data: row})
        end

        if unquote(http_status) == 429 do
          on_exit(fn ->
            Sandbox.unboxed_run(Repo, fn ->
              Repo.query!(
                "UPDATE commerce_paystack_verify_gates SET unavailable_until = now() WHERE scope = 'voelgoedwinkel_test_verify' AND token IS NULL"
              )
            end)
          end)
        end

        HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
          assert :ok =
                   HostedPaymentEvidence.verify_provider_list_due(attempt.attempt_id, listener)

          assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, %{}}
        end)

        current = Ash.get!(HostedDispatch, attempt.attempt_id, authorize?: false)
        assert current.latest_verify_reason == unquote(reason)

        assert {:error, %Ash.Error.Invalid{}} =
                 Ash.update(current, %{reservation_due: due, latest_verify_reason: :verifying},
                   action: :retain_verify_reason,
                   authorize?: false
                 )

        assert Ash.get!(HostedDispatch, attempt.attempt_id, authorize?: false).latest_verify_reason ==
                 unquote(reason)
      end)
    end
  end

  test "a mixed page retains an unknown payment while valid neighbors converge" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      {first, first_ref} = provider_plan_checkout(payer, recipient, initialize?: true)
      {last, last_ref} = provider_plan_checkout(payer, recipient, initialize?: true)
      now = DateTime.utc_now()
      created = DateTime.to_iso8601(DateTime.add(now, -30))

      first_row =
        paystack_verify(first_ref, large_provider_id()) |> Map.put("created_at", created)

      last_row = paystack_verify(last_ref, large_provider_id()) |> Map.put("created_at", created)
      unknown = Map.put(first_row, "status", "future-status")
      pending = Map.put(first_row, "status", "pending")
      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                 {:ok, [first_row, unknown, pending, last_row], :terminal}
               end)

      rows =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^window.id)
        |> Ash.read!(authorize?: false)

      assert length(rows) == 4

      unknown_observation = Enum.find(rows, &(not Map.has_key?(&1.payload, "outcome")))

      pending_observation = Enum.find(rows, &(&1.payload["outcome"] == "pending"))

      {program, args} =
        FreshMix.command(["run", "--no-compile", "test/proof/well235_reconciliation_restart.exs"])

      input =
        Jason.encode!(%{
          observation_id: unknown_observation.id,
          effect: "none",
          source_id: "unused"
        })

      assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
               P815Port.run(program, args, input, 60_000)

      assert %{state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, unknown_observation.id,
                 authorize?: false
               )

      for observation <- rows,
          do: assert(:ok = scan.qualify(observation.id, DateTime.add(now, 1)))

      for observation <- [unknown_observation, pending_observation], offset <- 1..6 do
        assert :ok = scan.qualify(observation.id, DateTime.add(now, offset * 1_000))
      end

      assert %{attempts: 6, due_at: nil, state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, unknown_observation.id,
                 authorize?: false
               )

      assert {:ok, %{unresolved: 4, complete?: false}} = scan.status(window.id)

      reply = fn conn, _ ->
        row = if List.last(conn.path_info) == first_ref, do: first_row, else: last_row
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: row})
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        previous = Application.fetch_env(:new_you, :paystack_list_loopback)
        Application.put_env(:new_you, :paystack_list_loopback, listener)

        try do
          for {attempt_id, reference} <- [
                {first.attempt_id, first_ref},
                {last.attempt_id, last_ref}
              ] do
            Process.put({HostedDispatch, :provider_list_attempt}, attempt_id)

            assert %{failure: 0, discard: 0, queues_not_drained: []} =
                     AshOban.Test.schedule_and_run_triggers(
                       {HostedDispatch, :verify_provider_list_reference}
                     )

            assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, %{}}
          end
        after
          case previous do
            {:ok, value} -> Application.put_env(:new_you, :paystack_list_loopback, value)
            :error -> Application.delete_env(:new_you, :paystack_list_loopback)
          end

          Process.delete({HostedDispatch, :provider_list_attempt})
        end
      end)

      for observation <- rows,
          do: assert(:ok = scan.qualify(observation.id, DateTime.add(now, 1_000)))

      for offset <- [1_001, 1_002] do
        assert :ok =
                 scan.read_provider_page(window.id, DateTime.add(now, offset), fn _, _, _, _ ->
                   {:ok, [first_row, last_row], :terminal}
                 end)
      end

      assert {:ok, %{terminal?: true, complete?: false, unresolved: 4}} = scan.status(window.id)

      for purchase <- [first.purchase_id, last.purchase_id] do
        assert {:ok, [id]} = Commerce.open_plan_payment_consequences(purchase)
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(id)
        assert {:ok, []} = Commerce.open_plan_payment_consequences(purchase)
      end

      assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
               P815Port.run(program, args, input, 60_000)

      assert [:ok, :ok] =
               contend(fn -> scan.qualify(unknown_observation.id, DateTime.add(now, 6_000)) end)

      assert %{state: :resolved, due_at: nil, attempts: 6, digest: digest, payload: payload} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, unknown_observation.id,
                 authorize?: false
               )

      assert digest == unknown_observation.digest
      assert payload == unknown_observation.payload

      for observation <- rows -- [pending_observation],
          do: assert(:ok = scan.qualify(observation.id, DateTime.add(now, 6_000)))

      pending_input =
        Jason.encode!(%{
          observation_id: pending_observation.id,
          effect: "none",
          source_id: "unused"
        })

      assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
               P815Port.run(program, args, pending_input, 60_000)

      assert %{
               state: :resolved,
               due_at: nil,
               attempts: 6,
               digest: pending_digest,
               payload: pending_payload,
               window_id: pending_window
             } =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, pending_observation.id,
                 authorize?: false
               )

      assert pending_digest == pending_observation.digest
      assert pending_payload == pending_observation.payload
      assert pending_window == window.id
      evidence = NewYou.Commerce.PaystackListEvidence

      for {field, wrong} <- [
            {"provider_object_id", "999"},
            {"reference", last_ref},
            {"amount_minor", 39_901}
          ] do
        wrong_payload = Map.put(pending_payload, field, wrong)
        assert {:ok, reason} = evidence.apply(window, %{payload: wrong_payload})
        assert reason in [:owner_unresolved, :contradictory_evidence]
      end

      assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(window.id)

      assert {:ok, rights} = NewYou.Entitlements.plan_rights(recipient.credentials)
      assert length(rights) == 2

      assert MapSet.new(Enum.map(rights, & &1.purchase_id)) ==
               MapSet.new([first.purchase_id, last.purchase_id])
    end)
  end

  test "List recovery verifies a bound secondary collection without granting another right" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      grant_original_plan(source)
      assert {:ok, binding} = Commerce.bind_paystack_excess_reference(source.payment_id)
      transaction = large_provider_id()
      now = DateTime.utc_now()

      row =
        paystack_verify(binding.reference, transaction)
        |> Map.put("created_at", DateTime.to_iso8601(DateTime.add(now, -1)))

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
          HostedCheckoutReceiver.json(conn, 200, %{status: true, data: row})
      end

      scan = NewYou.Commerce.FixtureReconciliation

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        initialize_secondary_fixture(binding, listener, tag)

        assert {:ok, window} =
                 NewYou.Commerce.ProviderListFixture.open(
                   :payment,
                   DateTime.add(now, -60),
                   now,
                   now
                 )

        assert :ok =
                 scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                   {:ok, [row], :terminal}
                 end)

        observation =
          NewYou.Commerce.ReconciliationObservation
          |> Ash.Query.filter(window_id == ^window.id)
          |> Ash.read_one!(authorize?: false)

        scope = "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_VERIFY"
        previous_scope = System.get_env(scope)
        previous_listener = Application.fetch_env(:new_you, :paystack_list_loopback)
        System.put_env(scope, binding.id <> ":" <> observation.id)
        Application.put_env(:new_you, :paystack_list_loopback, listener)

        try do
          input =
            Ash.ActionInput.for_action(
              NewYou.Commerce.ReconciliationObservation,
              :qualify,
              %{primary_key: %{"id" => observation.id}},
              authorize?: false
            )

          assert :ok = Ash.run_action(input, authorize?: false)
          path = "/transaction/verify/" <> binding.reference
          assert_receive {^tag, "GET", ^path, _, _}
        after
          if previous_scope,
            do: System.put_env(scope, previous_scope),
            else: System.delete_env(scope)

          case previous_listener do
            {:ok, value} -> Application.put_env(:new_you, :paystack_list_loopback, value)
            :error -> Application.delete_env(:new_you, :paystack_list_loopback)
          end
        end

        assert :ok = scan.qualify(observation.id, DateTime.add(now, 1_000))

        assert %{state: :resolved} =
                 Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                   authorize?: false
                 )
      end)

      assert_source_right(source, :held_unconsumed)
      assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

      payment =
        VerifiedPayment
        |> Ash.Query.filter(provider_transaction_id == ^transaction)
        |> Ash.read_one!(authorize?: false)

      assert payment.collection_kind == :excess

      assert %{amount_minor: amount, allocation: :excess, state: :owed} =
               FixtureRefund
               |> Ash.Query.filter(payment_id == ^payment.id)
               |> Ash.read_one!(authorize?: false)

      assert amount == source.amount_minor
    end)
  end

  test "a dispute discovered before payment waits and converges after guarded payment evidence" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      {accepted, reference} = provider_plan_checkout(payer, recipient, initialize?: true)
      transaction = large_provider_id()
      now = DateTime.utc_now()
      created = DateTime.to_iso8601(DateTime.add(now, -30))

      dispute = %{
        "id" => "7311",
        "domain" => "test",
        "status" => "pending",
        "resolution" => nil,
        "refund_amount" => 39_900,
        "currency" => "ZAR",
        "createdAt" => created,
        "dueAt" => DateTime.to_iso8601(DateTime.add(now, 3_600)),
        "transaction" => %{
          "id" => transaction,
          "domain" => "test",
          "reference" => reference,
          "amount" => 39_900,
          "currency" => "ZAR"
        }
      }

      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, dispute_window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :dispute,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(dispute_window.id, now, fn _, _, _, _ ->
                 {:ok, [dispute], :terminal}
               end)

      observed =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^dispute_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(observed.id, DateTime.add(now, 1))

      assert %{state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observed.id, authorize?: false)

      assert [] =
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
               |> Ash.read!(authorize?: false)

      row = paystack_verify(reference, transaction) |> Map.put("created_at", created)

      assert {:ok, payment_window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(payment_window.id, now, fn _, _, _, _ ->
                 {:ok, [row], :terminal}
               end)

      payment_observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^payment_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(payment_observation.id, DateTime.add(now, 1))
      reply = fn conn, _ -> HostedCheckoutReceiver.json(conn, 200, %{status: true, data: row}) end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        previous = Application.fetch_env(:new_you, :paystack_list_loopback)
        Application.put_env(:new_you, :paystack_list_loopback, listener)
        Process.put({HostedDispatch, :provider_list_attempt}, accepted.attempt_id)

        try do
          assert %{failure: 0, discard: 0, queues_not_drained: []} =
                   AshOban.Test.schedule_and_run_triggers(
                     {HostedDispatch, :verify_provider_list_reference}
                   )

          assert_receive {^tag, "GET", "/transaction/verify/" <> ^reference, _, %{}}
        after
          case previous do
            {:ok, value} -> Application.put_env(:new_you, :paystack_list_loopback, value)
            :error -> Application.delete_env(:new_you, :paystack_list_loopback)
          end

          Process.delete({HostedDispatch, :provider_list_attempt})
        end
      end)

      assert [%VerifiedPayment{id: payment_id}] =
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
               |> Ash.read!(authorize?: false)

      assert {:ok, [consequence_id]} =
               Commerce.open_plan_payment_consequences(accepted.purchase_id)

      assert {:ok, _} = Commerce.deliver_plan_payment_consequence(consequence_id)

      source = %{
        payment_id: payment_id,
        recipient_id: recipient.account_id,
        transaction_id: transaction,
        currency: "ZAR"
      }

      assert_source_right(source, :held_unconsumed)
      assert :ok = scan.qualify(observed.id, DateTime.add(now, 1_000))
      case_record = dispute_case(payment_id, "7311")
      assert case_record.state == :unresolved
      assert %DateTime{} = case_record.read_after

      reply = fn conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: dispute})
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        assert :ok =
                 NewYou.Commerce.PaystackDisputeReconciliation.read_due(case_record.id, listener)

        assert_receive {^tag, "GET", "/__test/dispute/7311", _, %{}}
      end)

      assert dispute_case(payment_id, "7311").due_at == dispute["dueAt"]

      assert :ok = scan.qualify(observed.id, DateTime.add(now, 2_000))

      assert %{state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observed.id, authorize?: false)

      assert :ok = Commerce.deliver_paystack_dispute(case_record.id)
      assert :ok = scan.qualify(observed.id, DateTime.add(now, 3_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observed.id, authorize?: false)

      assert_source_right(source, :suspended)

      assert {:ok, overlap} =
               NewYou.Commerce.ProviderListFixture.open(
                 :dispute,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(overlap.id, DateTime.add(now, 1), fn _, _, _, _ ->
                 {:ok, [dispute], :terminal}
               end)

      repeated =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^overlap.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(repeated.id, DateTime.add(now, 1_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, repeated.id, authorize?: false)

      assert dispute_case(payment_id, "7311").id == case_record.id
      assert_source_right(source, :suspended)
    end)
  end

  test "list evidence resolves only against the same independently qualified payment" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      payment = Ash.get!(VerifiedPayment, source.payment_id, authorize?: false)
      receipt = Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)
      assert receipt.amount_minor == 39_900
      now = DateTime.utc_now()

      row =
        paystack_verify(receipt.reference, source.transaction_id)
        |> Map.put("created_at", DateTime.to_iso8601(DateTime.add(now, -30)))

      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                 {:ok, [row], :terminal}
               end)

      observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^window.id)
        |> Ash.read_one!(authorize?: false)

      assert %{"outcome" => "succeeded", "amount_minor" => 39_900} = observation.payload
      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      assert {:ok, %{complete?: false, unresolved: 0}} = scan.status(window.id)

      assert :ok =
               scan.read_provider_page(window.id, DateTime.add(now, 2), fn _, _, _, _ ->
                 {:ok, [row], :terminal}
               end)

      assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(window.id)

      assert {:ok, mismatch_window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      mismatched = Map.merge(row, %{"amount" => 39_901, "requested_amount" => 39_901})

      assert :ok =
               scan.read_provider_page(mismatch_window.id, now, fn _, _, _, _ ->
                 {:ok, [mismatched], :terminal}
               end)

      mismatch =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^mismatch_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(mismatch.id, DateTime.add(now, 1))

      assert %{state: :unresolved, reason: :contradictory_evidence} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, mismatch.id, authorize?: false)

      for contradictory <- [
            Map.put(row, "status", "failed"),
            Map.put(row, "response_code", "05")
          ] do
        assert {:ok, normalized} =
                 NewYou.Commerce.PaystackListEvidence.normalize(mismatch_window, contradictory)

        evidence = %{payload: Jason.decode!(Jason.encode!(normalized))}

        assert {:ok, :contradictory_evidence} =
                 NewYou.Commerce.PaystackListEvidence.apply(mismatch_window, evidence)
      end

      assert Ash.get!(VerifiedPayment, payment.id, authorize?: false) == payment

      assert {:ok, outside_window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      outside = Map.put(row, "created_at", DateTime.to_iso8601(DateTime.add(now, -61)))

      assert :ok =
               scan.read_provider_page(outside_window.id, now, fn _, _, _, _ ->
                 {:ok, [outside], :terminal}
               end)

      outside_observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^outside_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(outside_observation.id, DateTime.add(now, 1))

      assert %{state: :unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, outside_observation.id,
                 authorize?: false
               )
    end)
  end

  test "dispute list evidence waits for matching signed owner evidence" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      now = DateTime.utc_now()

      event =
        paystack_dispute_event(source, "731", "pending", nil)
        |> put_in(["data", "createdAt"], DateTime.to_iso8601(DateTime.add(now, -30)))

      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :dispute,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      assert :ok =
               scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                 {:ok, [event["data"]], :terminal}
               end)

      observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1))

      assert %{state: :unresolved, reason: :owner_unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      raw = Jason.encode!(event)

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                 sign_paystack_fixture(raw)
               ])

      assert :ok = Commerce.deliver_paystack_dispute(dispute_case(source.payment_id, "731").id)
      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )
    end)
  end

  test "adjacent inclusive payment windows deliver one right per qualified identity" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      now = DateTime.utc_now()
      boundary = DateTime.add(now, -30)
      scan = NewYou.Commerce.FixtureReconciliation

      {sources, rows} =
        Enum.map(0..2, fn offset ->
          source = qualified_plan_source(payer, recipient)
          payment = Ash.get!(VerifiedPayment, source.payment_id, authorize?: false)
          receipt = Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)
          timestamp = DateTime.to_iso8601(DateTime.add(boundary, min(offset, 1)))

          row =
            paystack_verify(receipt.reference, source.transaction_id)
            |> Map.merge(%{"createdAt" => timestamp, "created_at" => timestamp})

          {source, row}
        end)
        |> Enum.unzip()

      consequences =
        Enum.map(sources, fn source ->
          assert {:ok, consequence} = establish_original_plan_consequence(source)
          consequence
        end)

      first =
        capture_inclusive_window(:payment, DateTime.add(boundary, -30), boundary, now, [hd(rows)])

      assert {:ok, %{terminal?: true, complete?: true, unresolved: 0}} = scan.status(first.id)
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      adjacent = capture_inclusive_window(:payment, boundary, now, now, Enum.reverse(rows))
      observations = inclusive_observations(adjacent.id)
      assert length(observations) == 3

      for observation <- observations do
        assert observation.payload["in_window"]
        assert :ok = scan.qualify(observation.id, DateTime.add(now, 2))
      end

      assert {:ok, %{terminal?: true, complete?: false, unresolved: 3}} = scan.status(adjacent.id)
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      for consequence <- consequences do
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(consequence.id)
      end

      for observation <- observations, offset <- [1_000, 2_000] do
        assert :ok = scan.qualify(observation.id, DateTime.add(now, offset))
      end

      assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(adjacent.id)
      assert {:ok, rights} = NewYou.Entitlements.plan_rights(recipient.credentials)
      assert length(rights) == 3
      assert MapSet.new(rights, & &1.payment_id) == MapSet.new(sources, & &1.payment_id)
    end)
  end

  test "refund list evidence resolves only after owner reconciliation settles the same refund" do
    with_dispute_fixture_key(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      intent = authorize_paystack_refund(fixture, payer, source)

      refund_id = large_provider_id()

      {original_window, original_observation, original_now} =
        with_partial_refund_receiver(
          [intent],
          fn listener, _tag ->
            assert {:ok, _} =
                     PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

            pending = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

            assert {:ok, _} =
                     Ash.update(pending, %{}, action: :complete_reconciliation, authorize?: false)

            now = DateTime.utc_now()
            boundary = DateTime.add(now, -1)
            scan = NewYou.Commerce.FixtureReconciliation

            assert {:ok, recovery_window} =
                     NewYou.Commerce.ProviderListFixture.open(
                       :refund,
                       boundary,
                       now,
                       now
                     )

            row = %{
              "id" => refund_id,
              "transaction" => source.transaction_id,
              "reference" => intent.reference,
              "domain" => "test",
              "amount" => intent.amount_minor,
              "currency" => "ZAR",
              "status" => "pending",
              "createdAt" => DateTime.to_iso8601(boundary)
            }

            before =
              capture_inclusive_window(:refund, DateTime.add(now, -60), boundary, now, [row])

            assert {:ok, %{terminal?: true, complete?: true, unresolved: 0}} =
                     scan.status(before.id)

            assert [%{state: :resolved, payload: %{"upper_boundary_overlap" => true}}] =
                     inclusive_observations(before.id)

            assert is_nil(
                     Ash.get!(PaystackRefundIntent, intent.id, authorize?: false).reconcile_after
                   )

            assert :ok =
                     scan.read_provider_page(recovery_window.id, now, fn _, _, _, _ ->
                       {:ok, [row], :terminal}
                     end)

            observed =
              NewYou.Commerce.ReconciliationObservation
              |> Ash.Query.filter(window_id == ^recovery_window.id)
              |> Ash.read_one!(authorize?: false)

            assert observed.payload["in_window"]
            assert observed.payload["provider_object_id"] == to_string(refund_id)

            assert :ok = scan.qualify(observed.id, DateTime.add(now, 1))

            assert %DateTime{} =
                     Ash.get!(PaystackRefundIntent, intent.id, authorize?: false).reconcile_after

            assert :ok =
                     scan.read_provider_page(recovery_window.id, DateTime.add(now, 2), fn _,
                                                                                          _,
                                                                                          _,
                                                                                          _ ->
                       {:ok, [row], :terminal}
                     end)

            assert :ok = PaystackRefundDispatch.read_due(intent.id)
            {recovery_window, observed, now}
          end,
          "processed",
          %{intent.reference => refund_id}
        )

      [receipt] = refund_receipts(intent.id, :reconciliation)
      now = DateTime.utc_now()

      row = %{
        "id" => receipt.provider_refund_id,
        "transaction" => source.transaction_id,
        "reference" => intent.reference,
        "domain" => "test",
        "amount" => intent.amount_minor,
        "currency" => "ZAR",
        "status" => "processed",
        "created_at" => DateTime.to_iso8601(DateTime.add(now, -30))
      }

      scan = NewYou.Commerce.FixtureReconciliation

      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(:refund, DateTime.add(now, -60), now, now)

      assert :ok =
               scan.read_provider_page(window.id, now, fn _, _, _, _ ->
                 {:ok, [row], :terminal}
               end)

      observation =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1))

      assert %{state: :unresolved, reason: :owner_unresolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      refund =
        FixtureRefund
        |> Ash.Query.filter(reference == ^intent.reference)
        |> Ash.read_one!(authorize?: false)

      assert {:ok, %{complete?: false, unresolved: 1}} = scan.status(original_window.id)
      assert :ok = Commerce.deliver_fixture_refund(refund.id)
      assert :ok = scan.qualify(original_observation.id, DateTime.add(original_now, 1_000))
      assert :ok = scan.qualify(original_observation.id, DateTime.add(original_now, 2_000))

      assert %{state: :resolved, payload: original_payload, digest: original_digest} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, original_observation.id,
                 authorize?: false
               )

      assert original_payload == original_observation.payload
      assert original_digest == original_observation.digest
      assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(original_window.id)
      assert [^receipt] = refund_receipts(intent.id, :reconciliation)

      assert %{acknowledged_at: %DateTime{}} =
               Ash.get!(FixtureRefund, refund.id, authorize?: false)

      assert :ok = scan.qualify(observation.id, DateTime.add(now, 1_000))

      assert %{state: :resolved} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
                 authorize?: false
               )

      assert {:ok, other_window} =
               NewYou.Commerce.ProviderListFixture.open(:refund, DateTime.add(now, -60), now, now)

      assert :ok =
               scan.read_provider_page(other_window.id, now, fn _, _, _, _ ->
                 {:ok, [Map.put(row, "id", "999")], :terminal}
               end)

      other =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^other_window.id)
        |> Ash.read_one!(authorize?: false)

      assert :ok = scan.qualify(other.id, DateTime.add(now, 1))

      assert %{state: :unresolved, reason: :contradictory_evidence} =
               Ash.get!(NewYou.Commerce.ReconciliationObservation, other.id, authorize?: false)
    end)
  end

  test "unknown refund List and Fetch observations converge on the original acknowledged refund" do
    with_dispute_fixture_key(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      intent = authorize_paystack_refund(fixture, payer, source)
      refund_id = large_provider_id()
      fetch_status = start_supervised!({Agent, fn -> "future_status" end}, id: :fetch_status)
      scan = NewYou.Commerce.FixtureReconciliation

      with_partial_refund_receiver(
        [intent],
        fn listener, tag ->
          assert {:ok, _} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          claimed = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)
          assert is_binary(claimed.claim_id)

          assert_receive {^tag, "POST", "/refund", _,
                          %{
                            "transaction" => transaction_id,
                            "reference" => reference,
                            "amount" => amount,
                            "currency" => "ZAR"
                          }}

          assert {transaction_id, reference, amount} ==
                   {source.transaction_id, intent.reference, intent.amount_minor}

          assert {:ok, _} =
                   Ash.update(claimed, %{}, action: :complete_reconciliation, authorize?: false)

          obligation =
            FixtureRefund
            |> Ash.Query.filter(reference == ^reference)
            |> Ash.read_one!(authorize?: false)

          assert %{state: :owed, payer_id: payer_id, amount_minor: ^amount} = obligation
          assert payer_id == payer.account_id
          now = DateTime.utc_now()

          row = %{
            "id" => refund_id,
            "transaction" => source.transaction_id,
            "reference" => reference,
            "domain" => "test",
            "amount" => amount,
            "currency" => "ZAR",
            "status" => "future_status",
            "createdAt" => DateTime.to_iso8601(DateTime.add(now, -30))
          }

          window = capture_inclusive_window(:refund, DateTime.add(now, -60), now, now, [row])
          [original] = inclusive_observations(window.id)
          assert original.payload["provider_object_id"] == refund_id
          assert original.payload["in_window"]
          refute Map.has_key?(original.payload, "status")
          refute_received {^tag, _, _, _, _}

          assert_unresolved = fn ->
            assert {:ok, %{terminal?: true, complete?: false, unresolved: 1}} =
                     scan.status(window.id)

            assert [observation] = inclusive_observations(window.id)
            assert observation.state == :unresolved

            assert Map.take(observation, [:id, :payload, :digest]) ==
                     Map.take(original, [:id, :payload, :digest])

            assert read_obligation(obligation.id) == obligation
            assert_source_right(source, :held_unconsumed)
            current = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)
            binding = [:id, :reference, :claim_id, :request_digest, :payment_id, :amount_minor]
            assert Map.take(current, binding) == Map.take(claimed, binding)
            assert refund_receipts(intent.id, :reconciliation) == []
            refute_received {^tag, _, _, _, _}
          end

          assert :ok = scan.qualify(original.id, DateTime.add(now, 2))
          assert_unresolved.()
          assert :ok = PaystackRefundDispatch.read_due(intent.id)
          fetch_path = "/refund/" <> refund_id
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", ^fetch_path, _, _}
          assert_unresolved.()

          Agent.update(fetch_status, fn _ -> "processed" end)

          assert %{reconcile_after: %DateTime{} = due} =
                   Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

          assert :ok = read_at(intent.id, due)
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", ^fetch_path, _, _}

          assert [%{provider_refund_id: ^refund_id, status: :processed, id: receipt_id}] =
                   refund_receipts(intent.id, :reconciliation)

          assert %{
                   state: :processed,
                   paystack_processed_receipt_id: ^receipt_id,
                   acknowledged_at: nil
                 } =
                   read_obligation(obligation.id)

          assert :ok = scan.qualify(original.id, DateTime.add(now, 1_000))
          assert {:ok, %{complete?: false, unresolved: 1}} = scan.status(window.id)
          assert_source_right(source, :held_unconsumed)

          assert :ok = Commerce.deliver_fixture_refund(obligation.id)
          assert %{acknowledged_at: %DateTime{}} = read_obligation(obligation.id)
          assert_source_right(source, :ended)

          other_window =
            capture_inclusive_window(:refund, DateTime.add(now, -60), now, now, [
              Map.put(row, "id", large_provider_id())
            ])

          [other] = inclusive_observations(other_window.id)
          assert :ok = scan.qualify(other.id, DateTime.add(now, 2))
          assert {:ok, %{complete?: false, unresolved: 1}} = scan.status(other_window.id)

          assert :ok = scan.qualify(original.id, DateTime.add(now, 2_000))
          assert :ok = scan.qualify(original.id, DateTime.add(now, 3_000))
          assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(window.id)
          assert [resolved] = inclusive_observations(window.id)
          assert resolved.state == :resolved

          assert Map.take(resolved, [:id, :payload, :digest]) ==
                   Map.take(original, [:id, :payload, :digest])

          assert {:ok, _} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          assert [%{id: ^receipt_id}] = refund_receipts(intent.id, :reconciliation)
          refute_received {^tag, _, _, _, _}
        end,
        "pending",
        %{intent.reference => refund_id},
        fn -> :ok end,
        &Map.put(&1, "status", Agent.get(fetch_status, fn status -> status end))
      )
    end)
  end

  for terminal <- [:restored, :lost] do
    test "terminal List evidence requires current acknowledged #{terminal} owner truth" do
      with_dispute_fixture_key(fn ->
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)

        dispute_id = "9132"
        contested = paystack_dispute_event(source, dispute_id, "pending", nil)
        raw = Jason.encode!(contested)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        case_record = dispute_case(source.payment_id, dispute_id)
        assert :ok = Commerce.deliver_paystack_dispute(case_record.id)

        now = DateTime.utc_now()
        from = DateTime.add(now, -60)
        terminal = paystack_dispute_event(source, dispute_id, "resolved", "declined")["data"]
        terminal = Map.put(terminal, "createdAt", DateTime.to_iso8601(from))
        shape = %{source: :paystack_list, feed: :dispute, from_at: from, until_at: now}
        evidence = NewYou.Commerce.PaystackListEvidence

        observation = fn row ->
          assert {:ok, payload} = evidence.normalize(shape, row)
          %{payload: Jason.decode!(Jason.encode!(payload))}
        end

        scan = NewYou.Commerce.FixtureReconciliation
        assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:dispute, from, now, now)
        contested_row = Map.put(contested["data"], "createdAt", DateTime.to_iso8601(from))

        for offset <- [0, 1] do
          assert :ok =
                   scan.read_provider_page(window.id, DateTime.add(now, offset), fn _, _, _, _ ->
                     {:ok, [contested_row], :terminal}
                   end)
        end

        original =
          NewYou.Commerce.ReconciliationObservation
          |> Ash.Query.filter(window_id == ^window.id)
          |> Ash.read_one!(authorize?: false)

        assert {:ok, :owner_unresolved} = evidence.apply(shape, observation.(terminal))

        current =
          qualify_dispute_while_observation_waits(case_record, original, now, unquote(terminal))

        assert {:ok, :owner_unresolved} = evidence.apply(shape, observation.(terminal))

        assert %{state: :unresolved} =
                 Ash.get!(NewYou.Commerce.ReconciliationObservation, original.id,
                   authorize?: false
                 )

        assert {:ok, %{complete?: false, unresolved: 1}} = scan.status(window.id)
        assert :ok = Commerce.deliver_paystack_dispute(current.id)
        assert {:ok, :resolved} = evidence.apply(shape, observation.(terminal))
        assert {:ok, :resolved} = evidence.apply(shape, observation.(terminal))

        assert {:ok, :owner_unresolved} =
                 evidence.apply(
                   shape,
                   observation.(Map.put(terminal, "resolution", "merchant-accepted"))
                 )

        for {field, wrong} <- [
              {"provider_object_id", "999"},
              {"transaction_id", "999"},
              {"reference", String.duplicate("f", 32)},
              {"transaction_amount_minor", source.amount_minor + 1}
            ] do
          wrong_payload = Map.put(original.payload, field, wrong)

          assert {:ok, reason} =
                   evidence.apply(Map.put(shape, :recheck_only, true), %{payload: wrong_payload})

          assert reason in [:awaiting_source, :owner_unresolved]
        end

        assert :ok = scan.qualify(original.id, DateTime.add(now, 100))
        assert :ok = scan.qualify(original.id, DateTime.add(now, 200))

        assert %{state: :resolved, payload: payload, digest: digest} =
                 Ash.get!(NewYou.Commerce.ReconciliationObservation, original.id,
                   authorize?: false
                 )

        assert original.payload == payload
        assert original.digest == digest
        assert {:ok, %{complete?: true, unresolved: 0}} = scan.status(window.id)
      end)
    end
  end

  test "settlement commits before contradictory signed evidence" do
    exercise_refund_order(:settlement_first)
  end

  test "contradictory signed evidence commits before settlement" do
    exercise_refund_order(:receipt_first)
  end

  test "a pending dispute fences settlement and retains the processed provider observation" do
    exercise_refund_order(:dispute_first)
  end

  test "synthetic terminal qualification rejects missing bound evidence" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        publish!(:plan)
        source = qualified_plan_source(verified_party(), verified_party())
        event = paystack_dispute_event(source, "78195", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "78195")
        assert dispute.state == :contested

        assert {:error, _} =
                 Ash.update(dispute, %{outcome: :restored},
                   action: :qualify_test_outcome,
                   authorize?: false
                 )

        assert {:error, _} =
                 Ash.update(
                   dispute,
                   %{
                     outcome: :restored,
                     evidence_receipt_id: dispute.last_receipt_id,
                     component_scope: :plan
                   },
                   action: :qualify_test_outcome,
                   authorize?: false
                 )

        other_source = qualified_plan_source(verified_party(), verified_party())
        other_event = paystack_dispute_event(other_source, "78196", "pending", nil)
        other_raw = Jason.encode!(other_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(other_raw, [
                   sign_paystack_fixture(other_raw)
                 ])

        other_dispute = dispute_case(other_source.payment_id, "78196")

        assert {:error, _} =
                 Ash.update(
                   dispute,
                   %{
                     outcome: :restored,
                     evidence_receipt_id: other_dispute.last_receipt_id,
                     component_scope: :payment
                   },
                   action: :qualify_test_outcome,
                   authorize?: false
                 )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  for status <- ["pending", "open", "unknown", "resolved"] do
    test "provider #{status} status alone cannot qualify a terminal outcome" do
      with_terminal_test_dispute(unquote(status), false, fn dispute, _source ->
        before =
          Map.take(dispute, [
            :state,
            :qualified_effect,
            :effect_version,
            :reconcile_version
          ])

        assert {:error, _} = qualify_paystack_dispute_without_marker(dispute, :lost)

        after_attempt = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert Map.take(after_attempt, [
                 :state,
                 :qualified_effect,
                 :effect_version,
                 :reconcile_version
               ]) == before
      end)
    end
  end

  for {status, retained_status} <- [
        {"pending", "pending"},
        {"awaiting-merchant-feedback", "awaiting-merchant-feedback"},
        {"awaiting-bank-feedback", "awaiting-bank-feedback"},
        {"open", "unknown"},
        {"unknown", "unknown"},
        {"archived", "archived"}
      ] do
    test "a matching terminal marker cannot qualify provider status #{status}" do
      with_terminal_test_dispute(unquote(status), false, fn dispute, _source ->
        assert_terminal_fixture_rejected_without_changes(dispute, %{
          provider_status: unquote(retained_status)
        })
      end)
    end
  end

  test "a matching terminal marker cannot qualify an unknown resolution" do
    with_terminal_test_dispute(
      "resolved",
      false,
      fn dispute, _source ->
        assert_terminal_fixture_rejected_without_changes(dispute, %{
          provider_status: "resolved",
          resolution: "unknown"
        })
      end,
      "unknown"
    )
  end

  test "partial dispute evidence cannot qualify a terminal outcome" do
    with_terminal_test_dispute("resolved", true, fn dispute, _source ->
      receipt = Ash.get!(PaystackDisputeReceipt, dispute.last_receipt_id, authorize?: false)
      assert receipt.provider_status == "resolved"
      assert receipt.resolution == "declined"
      assert receipt.refund_amount_minor < receipt.transaction_amount_minor

      proof = terminal_test_proof(dispute, receipt, :lost, :payment)

      assert {:error, _} =
               Ash.update(
                 dispute,
                 %{
                   outcome: :lost,
                   evidence_receipt_id: receipt.id,
                   component_scope: :payment,
                   terminal_evidence: proof
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )
    end)
  end

  test "a terminal outcome cannot qualify without a bound receipt" do
    P813HoldFixture.with_fixture(fn _fixture ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)

      assert {:ok, id} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(
                 source.payment_id,
                 "78199"
               )

      dispute = Ash.get!(PaystackDisputeCase, id, authorize?: false)
      receipt_id = Ecto.UUID.generate()

      proof =
        NewYou.Proof.PlanPaymentObservation.produce(%{
          scope: :paystack_dispute_terminal_qualification,
          qualification: :controlled_terminal_fixture,
          outcome: :lost,
          payment_id: dispute.payment_id,
          dispute_id: dispute.dispute_id,
          receipt_id: receipt_id,
          source: :webhook,
          provider_status: "resolved",
          resolution: "declined",
          component_scope: :payment,
          effect_version: dispute.effect_version,
          reconcile_version: dispute.reconcile_version
        })

      assert {:error, _} =
               Ash.update(
                 dispute,
                 %{
                   outcome: :lost,
                   evidence_receipt_id: receipt_id,
                   component_scope: :payment,
                   terminal_evidence: %{fields: proof.fields, signature: proof.signature}
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )
    end)
  end

  test "a controlled terminal fixture qualifies a receipt-bound outcome" do
    with_terminal_test_dispute("resolved", false, fn dispute, _source ->
      receipt = Ash.get!(PaystackDisputeReceipt, dispute.last_receipt_id, authorize?: false)
      proof = terminal_test_proof(dispute, receipt, :lost, :payment)

      assert {:ok, %{state: :lost, qualified_effect: :end}} =
               Ash.update(
                 dispute,
                 %{
                   outcome: :lost,
                   evidence_receipt_id: receipt.id,
                   component_scope: :payment,
                   terminal_evidence: proof
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )

      lost = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

      assert {:error, _} =
               Ash.update(
                 lost,
                 %{
                   outcome: :lost,
                   evidence_receipt_id: receipt.id,
                   component_scope: :payment,
                   terminal_evidence: proof
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )
    end)
  end

  test "a controlled terminal marker must match payment, dispute, source, and component scope" do
    with_terminal_test_dispute("resolved", false, fn dispute, _source ->
      receipt = Ash.get!(PaystackDisputeReceipt, dispute.last_receipt_id, authorize?: false)
      original = terminal_test_proof(dispute, receipt, :lost, :payment)

      mismatches = [
        {:payment_id, Ecto.UUID.generate()},
        {:dispute_id, "78198"},
        {:source, :read},
        {:provider_status, "pending"},
        {:resolution, "approved"},
        {:component_scope, :plan}
      ]

      for {field, value} <- mismatches do
        altered =
          NewYou.Proof.PlanPaymentObservation.produce(Map.put(original.fields, field, value))

        assert {:error, _} =
                 Ash.update(
                   dispute,
                   %{
                     outcome: :lost,
                     evidence_receipt_id: receipt.id,
                     component_scope: :payment,
                     terminal_evidence: %{fields: altered.fields, signature: altered.signature}
                   },
                   action: :qualify_test_outcome,
                   authorize?: false
                 )
      end
    end)
  end

  test "an exact known dispute can be admitted before its first webhook" do
    P813HoldFixture.with_fixture(fn _fixture ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)

      assert {:ok, id} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(source.payment_id, "778")

      assert %{payment_id: payment_id, state: :unresolved, read_after: %DateTime{}} =
               Ash.get!(PaystackDisputeCase, id, authorize?: false)

      assert payment_id == source.payment_id

      assert {:ok, ^id} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(source.payment_id, "778")

      other = qualified_plan_source(payer, verified_party())

      assert {:error, _} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(other.payment_id, "778")

      assert {:error, _} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(
                 source.payment_id,
                 "../778"
               )

      event = paystack_dispute_event(source, "778", "pending", nil)

      HostedCheckoutReceiver.with_bound_receiver(
        fn conn, _ ->
          assert conn.method == "GET"
          assert conn.request_path == "/__test/dispute/778"
          HostedCheckoutReceiver.json(conn, 200, %{status: true, data: event["data"]})
        end,
        fn listener, _tag ->
          assert :ok = NewYou.Commerce.PaystackDisputeReconciliation.read_due(id, listener)
        end
      )

      assert %{state: :contested, qualified_effect: :suspend} =
               Ash.get!(PaystackDisputeCase, id, authorize?: false)
    end)
  end

  test "AshOban recovers a known dispute read after restart when no read job exists" do
    P813HoldFixture.with_fixture(fn _fixture ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      event = paystack_dispute_event(source, "7791", "pending", nil)

      {:ok, id} =
        NewYou.Commerce.PaystackDisputeReconciliation.admit_known(source.payment_id, "7791")

      assert [] =
               Oban.Testing.all_enqueued(NewYou.Repo,
                 worker: NewYou.Commerce.Workers.ReadPaystackDisputeCase,
                 args: %{primary_key: %{id: id}}
               )

      owner = self()

      HostedCheckoutReceiver.with_bound_receiver(
        fn conn, _ ->
          send(owner, :known_dispute_read)
          assert conn.method == "GET"
          assert conn.request_path == "/__test/dispute/7791"
          HostedCheckoutReceiver.json(conn, 200, %{status: true, data: event["data"]})
        end,
        fn listener, _tag ->
          {program, args} =
            FreshMix.command([
              "run",
              "--no-compile",
              "test/proof/well195_paystack_dispute_restart.exs"
            ])

          input =
            Jason.encode!(%{
              case_id: id,
              mode: "read_recovery",
              port: listener.port,
              certificate: Base.encode64(listener.certificate)
            })

          restart_result = P815Port.run(program, args, input, 60_000)

          assert Map.take(restart_result, [:status, :cleanup, :marker]) == %{
                   status: :ok,
                   cleanup: :confirmed,
                   marker: :well195_completed
                 },
                 inspect(
                   Map.take(restart_result, [
                     :status,
                     :cleanup,
                     :marker,
                     :exit_status,
                     :failure_class
                   ])
                 )

          assert_receive :known_dispute_read, 2_000
        end
      )

      assert %{state: :contested, read_round: 1, read_after: %DateTime{}, read_token: nil} =
               Ash.get!(PaystackDisputeCase, id, authorize?: false)

      receipts =
        PaystackDisputeReceipt
        |> Ash.Query.filter(payment_id == ^source.payment_id)
        |> Ash.read!(authorize?: false)

      assert [%{source: :read, state: :qualified}] = receipts
    end)
  end

  test "reservation commit process loss recovers through the generated worker" do
    parent = self()

    P813HoldFixture.with_fixture(fn _fixture ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      grant_original_plan(source)
      event = paystack_dispute_event(source, "7793", "pending", nil)

      {:ok, id} =
        NewYou.Commerce.PaystackDisputeReconciliation.admit_known(source.payment_id, "7793")

      HostedCheckoutReceiver.with_bound_receiver(
        fn conn, _ ->
          send(parent, {:reservation_recovery_read, conn.method, conn.request_path})
          HostedCheckoutReceiver.json(conn, 200, %{status: true, data: event["data"]})
        end,
        fn listener, _tag ->
          {program, args} =
            FreshMix.command([
              "run",
              "--no-compile",
              "test/proof/well195_paystack_dispute_restart.exs"
            ])

          cut_input =
            Jason.encode!(%{
              case_id: id,
              mode: "reservation_worker_cut",
              port: listener.port,
              certificate: Base.encode64(listener.certificate)
            })

          cut_result = P815Port.run(program, args, cut_input, 60_000)

          assert Map.take(cut_result, [:status, :cleanup, :marker]) == %{
                   status: :ok,
                   cleanup: :confirmed,
                   marker: :well195_completed
                 }

          current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
          assert current.read_round == 1
          assert is_binary(current.read_token)
          assert is_nil(current.last_receipt_id)
          refute_receive {:reservation_recovery_read, _, _}, 100

          cut_receipts =
            PaystackDisputeReceipt
            |> Ash.Query.filter(payment_id == ^source.payment_id)
            |> Ash.read!(authorize?: false)

          assert cut_receipts == []
          send(parent, {:reservation_worker_cut, cut_result, current.read_token, cut_receipts})

          input =
            Jason.encode!(%{
              case_id: id,
              mode: "reservation_recovery",
              port: listener.port,
              certificate: Base.encode64(listener.certificate)
            })

          restart_result = P815Port.run(program, args, input, 60_000)
          send(parent, {:reservation_recovery_result, restart_result})
        end
      )

      current = Ash.get!(PaystackDisputeCase, id, authorize?: false)

      receipts =
        PaystackDisputeReceipt
        |> Ash.Query.filter(payment_id == ^source.payment_id and source == :read)
        |> Ash.read!(authorize?: false)

      assert_source_right(source, :suspended)
      send(parent, {:reservation_recovery_snapshot, current, receipts})
    end)

    assert_receive {:reservation_worker_cut, cut_result, first_token, []}

    assert Map.take(cut_result, [:status, :cleanup, :marker]) == %{
             status: :ok,
             cleanup: :confirmed,
             marker: :well195_completed
           }

    assert_receive {:reservation_recovery_result, restart_result}

    assert Map.take(restart_result, [:status, :cleanup, :marker]) == %{
             status: :ok,
             cleanup: :confirmed,
             marker: :well195_completed
           },
           inspect(
             Map.take(restart_result, [
               :status,
               :cleanup,
               :marker,
               :exit_status,
               :failure_class,
               :output
             ])
           )

    assert_receive {:reservation_recovery_read, "GET", "/__test/dispute/7793"}, 2_000
    assert_receive {:reservation_recovery_snapshot, current, receipts}
    refute_receive {:reservation_recovery_read, _, _}, 100

    assert current.read_round == 2
    assert current.state == :contested
    assert current.effect_version == 1
    assert current.acknowledged_version == 1
    assert current.acknowledged_version == current.effect_version
    assert [%{source: :read, state: :qualified, read_token: read_token}] = receipts
    refute read_token == first_token
    assert first_token in current.read_tokens
    assert read_token in current.read_tokens
  end

  test "AshOban stops dispute reads after six rounds, including after restart" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7792", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7792")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        qualify_paystack_dispute(dispute.id, :lost)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :ended)

        dispute = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        Ash.update!(dispute, %{}, action: :flag_terminal_disagreement, authorize?: false)

        assert [] =
                 Oban.Testing.all_enqueued(NewYou.Repo,
                   worker: NewYou.Commerce.Workers.ReadPaystackDisputeCase,
                   args: %{primary_key: %{id: dispute.id}}
                 )

        partial_data = event["data"]
        owner = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _ ->
            send(owner, :exhaustion_read)
            assert conn.method == "GET"
            assert conn.request_path == "/__test/dispute/7792"
            HostedCheckoutReceiver.json(conn, 200, %{status: true, data: partial_data})
          end,
          fn listener, _tag ->
            {program, args} =
              FreshMix.command([
                "run",
                "--no-compile",
                "test/proof/well195_paystack_dispute_restart.exs"
              ])

            input =
              Jason.encode!(%{
                case_id: dispute.id,
                mode: "read_exhaustion",
                port: listener.port,
                certificate: Base.encode64(listener.certificate)
              })

            restart_result = P815Port.run(program, args, input, 60_000)

            assert %{status: :ok, cleanup: :confirmed, marker: :well195_completed} =
                     restart_result

            for _round <- 1..6 do
              assert_receive :exhaustion_read, 2_000
            end

            refute_receive :exhaustion_read, 100
          end
        )

        assert %{state: :lost, read_round: 6, read_after: nil, read_token: nil} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert_source_right(source, :ended)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "an unresolved known dispute withholds an original plan grant" do
    P813HoldFixture.with_fixture(fn _fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)
      assert {:ok, consequence} = establish_original_plan_consequence(source)

      assert {:ok, _} =
               NewYou.Commerce.PaystackDisputeReconciliation.admit_known(source.payment_id, "779")

      assert {:error, :delivery_unavailable} =
               Commerce.deliver_plan_payment_consequence(consequence.id)

      assert {:ok, [id]} = Commerce.open_plan_payment_consequences(source.purchase_id)
      assert id == consequence.id
    end)
  end

  test "completed deletion prevents restoring a suspended Paystack right" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "780", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "780")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert :ok =
                 NewYou.Privacy.SyntheticSuppression.suppress(
                   NewYou.Proof.PlanPaymentObservation.produce(%{
                     scope: :completed_deletion,
                     subject_id: recipient.account_id
                   })
                 )

        qualify_paystack_dispute(dispute.id, :restored)

        assert {:error, :dispute_reconciliation_unavailable} =
                 Commerce.deliver_paystack_dispute(dispute.id)

        assert_source_right(source, :suspended)

        assert %{effect_version: effect, acknowledged_version: acknowledged} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert acknowledged < effect
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "payer and recipient suppression prevent restore mutation and acknowledgement" do
    parent = self()

    for suppressed_party <- [:payer, :recipient] do
      previous_key = Application.get_env(:new_you, :fixture_webhook_key)
      key = :crypto.strong_rand_bytes(32)
      Application.put_env(:new_you, :fixture_webhook_key, key)

      try do
        P813HoldFixture.with_fixture(fn _fixture ->
          Application.put_env(:new_you, :fixture_webhook_key, key)
          payer = verified_party()
          recipient = verified_party()
          assert :ok = establish_clear_eligibility(recipient)
          publish!(:plan)
          source = qualified_plan_source(payer, recipient)
          grant_original_plan(source)

          raw =
            source |> paystack_dispute_event("78105", "pending", nil) |> Jason.encode!()

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])

          dispute = dispute_case(source.payment_id, "78105")
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert_source_right(source, :suspended)

          subject = if suppressed_party == :payer, do: payer, else: recipient

          assert :ok =
                   NewYou.Privacy.SyntheticSuppression.suppress(
                     NewYou.Proof.PlanPaymentObservation.produce(%{
                       scope: :completed_deletion,
                       subject_id: subject.account_id
                     })
                   )

          guard_result =
            Ash.transact(Purchase, fn ->
              Commerce.paystack_dispute_restore_clear_locked?(source.payment_id)
            end)

          qualify_paystack_dispute(dispute.id, :restored)
          delivery_result = Commerce.deliver_paystack_dispute(dispute.id)
          current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

          rights =
            NewYou.Entitlements.PlanRight
            |> Ash.Query.filter(payment_id == ^source.payment_id)
            |> Ash.read!(authorize?: false)

          send(
            parent,
            {:privacy_restore_result, suppressed_party, guard_result, delivery_result, current,
             rights}
          )
        end)

        assert_receive {:privacy_restore_result, ^suppressed_party, guard_result, delivery_result,
                        current, rights}

        assert match?({:error, _}, guard_result)
        assert delivery_result == {:error, :dispute_reconciliation_unavailable}
        assert current.acknowledged_version < current.effect_version
        assert [%{state: :suspended}] = rights
      after
        if is_nil(previous_key),
          do: Application.delete_env(:new_you, :fixture_webhook_key),
          else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
      end
    end
  end

  test "payer privacy withholds delayed first Plan delivery after qualified restoration" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      for {suppressed_party, acknowledge_restoration?} <-
            [{:payer, false}, {:recipient, false}, {:payer, true}] do
        P813HoldFixture.with_fixture(fn _fixture ->
          Application.put_env(:new_you, :fixture_webhook_key, key)
          payer = verified_party()
          recipient = verified_party()
          assert :ok = establish_clear_eligibility(recipient)
          publish!(:plan)
          source = qualified_plan_source(payer, recipient)
          assert {:ok, consequence} = establish_original_plan_consequence(source)

          raw = source |> paystack_dispute_event("781051", "pending", nil) |> Jason.encode!()

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])

          dispute = dispute_case(source.payment_id, "781051")
          qualify_paystack_dispute(dispute.id, :restored)

          if acknowledge_restoration? do
            assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          end

          subject = if suppressed_party == :payer, do: payer, else: recipient

          assert :ok =
                   NewYou.Privacy.SyntheticSuppression.suppress(
                     NewYou.Proof.PlanPaymentObservation.produce(%{
                       scope: :completed_deletion,
                       subject_id: subject.account_id
                     })
                   )

          assert {:error, :delivery_unavailable} =
                   Commerce.deliver_plan_payment_consequence(consequence.id)

          assert [] =
                   NewYou.Entitlements.PlanRight
                   |> Ash.Query.filter(payment_id == ^source.payment_id)
                   |> Ash.read!(authorize?: false)

          assert %{fulfilled_at: nil} =
                   Ash.get!(Commerce.PaymentConsequence, consequence.id, authorize?: false)

          assert {:error, :delivery_unavailable} =
                   Commerce.deliver_plan_payment_consequence(consequence.id)
        end)
      end
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "restored access observes current payer and recipient privacy" do
    for suppressed_party <- [:payer, :recipient] do
      previous_key = Application.get_env(:new_you, :fixture_webhook_key)
      key = :crypto.strong_rand_bytes(32)
      Application.put_env(:new_you, :fixture_webhook_key, key)

      try do
        P813HoldFixture.with_fixture(fn _fixture ->
          Application.put_env(:new_you, :fixture_webhook_key, key)
          payer = verified_party()
          recipient = verified_party()
          assert :ok = establish_clear_eligibility(recipient)
          publish!(:plan)
          source = qualified_plan_source(payer, recipient)
          grant_original_plan(source)
          raw = source |> paystack_dispute_event("786", "pending", nil) |> Jason.encode!()

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])

          dispute = dispute_case(source.payment_id, "786")
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          qualify_paystack_dispute(dispute.id, :restored)
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

          if suppressed_party == :payer do
            parent = self()

            holder =
              Task.async(fn ->
                Sandbox.unboxed_run(Repo, fn ->
                  Ash.transact(NewYou.Privacy.SyntheticDeletionScope, fn ->
                    NewYou.Privacy.SyntheticDeletionScope
                    |> Ash.Query.filter(subject_id == ^payer.account_id)
                    |> Ash.Query.lock(:for_update)
                    |> Ash.read_one!(authorize?: false)

                    send(parent, :privacy_lock_held)

                    receive do
                      :release_privacy -> :ok
                    after
                      5_000 -> raise "privacy lock was not released"
                    end
                  end)
                end)
              end)

            assert_receive :privacy_lock_held, 2_000

            try do
              reader =
                Task.async(fn ->
                  Sandbox.unboxed_run(Repo, fn ->
                    NewYou.Entitlements.plan_rights(recipient.credentials)
                  end)
                end)

              assert {:ok, [_]} = Task.await(reader, 2_000)
            after
              send(holder.pid, :release_privacy)
              Task.await(holder, 2_000)
            end
          end

          subject = if suppressed_party == :payer, do: payer, else: recipient

          assert :ok =
                   NewYou.Privacy.SyntheticSuppression.suppress(
                     NewYou.Proof.PlanPaymentObservation.produce(%{
                       scope: :completed_deletion,
                       subject_id: subject.account_id
                     })
                   )

          refute match?({:ok, [_ | _]}, NewYou.Entitlements.plan_rights(recipient.credentials))

          partial =
            source
            |> paystack_dispute_event("786", "pending", nil)
            |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

          partial_raw = Jason.encode!(partial)

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                     partial_raw,
                     [sign_paystack_fixture(partial_raw)]
                   )

          refute match?({:ok, [_ | _]}, NewYou.Entitlements.plan_rights(recipient.credentials))
        end)
      after
        if is_nil(previous_key),
          do: Application.delete_env(:new_you, :fixture_webhook_key),
          else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
      end
    end
  end

  test "a crash after committing the right retries the unacknowledged consequence" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        raw = source |> paystack_dispute_event("781", "pending", nil) |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "781")

        {pid, monitor} =
          spawn_monitor(fn ->
            receive do
              :start ->
                Sandbox.unboxed_run(Repo, fn -> Commerce.deliver_paystack_dispute(dispute.id) end)
            end
          end)

        handler = {__MODULE__, make_ref()}

        :ok =
          :telemetry.attach(
            handler,
            [:new_you, :commerce, :paystack_dispute, :right_committed],
            fn _, _, _, target -> if self() == target, do: Process.exit(self(), :kill) end,
            pid
          )

        try do
          send(pid, :start)
          assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 3_000
        after
          :telemetry.detach(handler)
        end

        assert_source_right(source, :suspended)
        current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert current.acknowledged_version < current.effect_version

        assert [] =
                 Oban.Testing.all_enqueued(NewYou.Repo,
                   worker: NewYou.Commerce.Workers.DeliverPaystackDisputeCase,
                   args: %{primary_key: %{id: dispute.id}}
                 )

        {program, args} =
          FreshMix.command([
            "run",
            "--no-compile",
            "test/proof/well195_paystack_dispute_restart.exs"
          ])

        input = Jason.encode!(%{case_id: dispute.id, mode: "effect_only"})

        assert %{status: :ok, cleanup: :confirmed, marker: :well195_completed} =
                 P815Port.run(program, args, input, 60_000)

        assert_source_right(source, :suspended)
        current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert current.acknowledged_version == current.effect_version

        qualify_paystack_dispute(dispute.id, :restored)

        parent = self()

        holder =
          Task.async(fn ->
            Sandbox.unboxed_run(Repo, fn ->
              Ash.transact(Purchase, fn ->
                Purchase
                |> Ash.Query.filter(id == ^source.purchase_id)
                |> Ash.Query.lock(:for_update)
                |> Ash.read_one!(authorize?: false)

                send(parent, :purchase_lock_held)

                receive do
                  :release_purchase -> :ok
                after
                  5_000 -> raise "purchase lock was not released"
                end
              end)
            end)
          end)

        assert_receive :purchase_lock_held, 2_000

        try do
          reader =
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                NewYou.Entitlements.fixture_purchase_rights(
                  recipient.credentials,
                  source.purchase_id
                )
              end)
            end)

          assert {:ok, %{plan: :suspended}} = Task.await(reader, 2_000)
        after
          send(holder.pid, :release_purchase)
          Task.await(holder, 2_000)
        end

        assert {:ok, %{plan: :suspended}} =
                 NewYou.Entitlements.fixture_purchase_rights(
                   recipient.credentials,
                   source.purchase_id
                 )

        assert_source_right(source, :suspended)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_component_right(source, :plan, :held_unconsumed)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a crash after dispute receipt commit retains evidence before acknowledgement" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        raw = source |> paystack_dispute_event("787", "pending", nil) |> Jason.encode!()

        interrupt_after_commit(raw, key)

        dispute = dispute_case(source.payment_id, "787")

        assert %{state: :contested, effect_version: effect, acknowledged_version: acknowledged} =
                 dispute

        assert acknowledged < effect
        assert 200 == dispute_post(raw, key)

        receipt_count =
          PaystackDisputeReceipt
          |> Ash.Query.filter(payment_id == ^source.payment_id)
          |> Ash.count!(authorize?: false)

        assert 1 == receipt_count

        assert [
                 %{
                   id: receipt_id,
                   payment_id: payment_id,
                   dispute_id: "787",
                   source: :webhook
                 }
               ] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id)
                 |> Ash.read!(authorize?: false)

        assert payment_id == source.payment_id
        assert dispute.last_receipt_id == receipt_id

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "an independent security hold prevents restoring a suspended Paystack right" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = %{account_id: fixture.target.id, credentials: fixture.target.credentials}
        assert :ok = NewYou.Privacy.SyntheticSuppression.register(recipient.credentials)
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        raw = source |> paystack_dispute_event("782", "pending", nil) |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "782")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert {:ok, :ok} = P813HoldFixture.step_up(fixture.actor, :place_security_hold)

        assert {:ok, %{status: :held}} =
                 NewYou.Identity.place_security_hold(P813HoldFixture.request(fixture, :place, 0))

        qualify_paystack_dispute(dispute.id, :restored)
        assert {:error, _} = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)
        current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert current.acknowledged_version < current.effect_version
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "equal purchases remain separate when one is disputed and the other refunded" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        first_recipient = verified_party()
        second_recipient = verified_party()
        assert :ok = establish_clear_eligibility(first_recipient)
        assert :ok = establish_clear_eligibility(second_recipient)
        publish!(:plan)
        first = qualified_plan_source(payer, first_recipient)
        second = qualified_plan_source(payer, second_recipient)
        assert first.amount_minor == second.amount_minor
        refute first.payment_id == second.payment_id
        grant_original_plan(first)
        intent = authorize_paystack_refund(fixture, payer, second)

        [refund] =
          NewYou.Commerce.FixtureRefund
          |> Ash.Query.filter(payment_id == ^second.payment_id and allocation == :plan)
          |> Ash.read!(authorize?: false)

        raw = first |> paystack_dispute_event("784", "pending", nil) |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(first.payment_id, "784")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)

        with_partial_refund_receiver([intent], fn listener, tag ->
          assert {:ok, _} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          assert_receive {^tag, "POST", "/refund", _, _}
          assert {:ok, %{status: :processed}} = recover(intent.id, listener)
          assert_receive {^tag, "GET", "/refund", _, _}
        end)

        assert :ok = Commerce.deliver_fixture_refund(refund.id)
        assert_source_right(first, :suspended)
        assert_source_right(second, :ended)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "deadline attention requires current Finance, Privacy and Audit authority" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        foreign = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)

        event =
          source
          |> paystack_dispute_event("785", "pending", nil)
          |> put_in(["data", "dueAt"], "2020-01-01T00:00:00Z")
          |> put_in(["data", "private_note"], "not-for-disclosure")

        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "785")
        {operation, finance, privacy, audit} = disclosure_scope(payer, recipient, dispute.id)
        projection = NewYou.Commerce.FixtureDisputeProjection

        assert {:error, :evidence_unavailable} =
                 projection.read_paystack(
                   foreign.credentials,
                   dispute.id,
                   finance,
                   privacy,
                   audit
                 )

        assert {:ok, result} =
                 projection.read_paystack(payer.credentials, dispute.id, finance, privacy, audit)

        assert [%{received_at: %DateTime{} = received_at}] = result.history

        assert result == %{
                 status: :contested,
                 provider_status: "pending",
                 response: :manual_paystack_dashboard,
                 history: [
                   %{
                     event: "charge.dispute.create",
                     provider_status: "pending",
                     received_at: received_at
                   }
                 ],
                 purchase_id: source.purchase_id,
                 payment_id: source.payment_id,
                 dispute_id: "785",
                 due_at: "2020-01-01T00:00:00Z",
                 deadline_status: :overdue
               }

        assert [%{actor_id: actor, field_set: "paystack_dispute_attention_v1"}] =
                 NewYou.Audit.FixtureDisputeDisclosure
                 |> Ash.Query.filter(operation_id == ^operation)
                 |> Ash.read!(authorize?: false)

        assert actor == payer.account_id

        assert {:ok, :withdrawn} =
                 NewYou.Privacy.FixtureDisputePurpose.withdraw(
                   recipient.account_id,
                   operation,
                   dispute.id
                 )

        assert {:error, :evidence_unavailable} =
                 projection.read_paystack(payer.credentials, dispute.id, finance, privacy, audit)

        assert 1 ==
                 NewYou.Audit.FixtureDisputeDisclosure
                 |> Ash.Query.filter(operation_id == ^operation)
                 |> Ash.count!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  defp disclosure_scope(payer, recipient, source_id) do
    operation = operation()

    assert {:ok, :allowed} =
             NewYou.Privacy.FixtureDisputePurpose.grant(
               recipient.account_id,
               operation,
               source_id
             )

    assert {:ok, privacy} =
             NewYou.Privacy.FixtureDisputePurpose.issue_proof(
               recipient.account_id,
               operation,
               source_id
             )

    bootstrap = verified_party()

    grants =
      for {role, approver_role, approval_scope} <- [
            {:finance, :finance_disclosure_approver, :approve_finance_dispute_disclosure},
            {:audit_reader, :audit_access_approver, :approve_audit_dispute_evidence}
          ] do
        approver = verified_party()

        assert {:ok, _} =
                 Ash.create(
                   NewYou.Identity.IdentityGrant,
                   %{
                     subject_account_id: approver.account_id,
                     target_account_id: recipient.account_id,
                     approver_account_id: bootstrap.account_id,
                     role: approver_role,
                     scope: approval_scope,
                     reason_code: :security_review,
                     starts_at: DateTime.add(DateTime.utc_now(), -60),
                     expires_at: DateTime.add(DateTime.utc_now(), 3600)
                   },
                   action: :provision_fixture_dispute_approver,
                   authorize?: false
                 )

        assert {:ok, grant} =
                 NewYou.Identity.issue_fixture_dispute_grant(approver.credentials, %{
                   role: role,
                   subject_account_id: payer.account_id,
                   target_account_id: recipient.account_id,
                   dispute_id: source_id,
                   source_operation_id: operation,
                   expires_at: DateTime.add(DateTime.utc_now(), 3600)
                 })

        grant.id
      end

    [finance, audit] = grants
    {operation, finance, privacy, audit}
  end

  test "signed TEST ingress acknowledges only committed matched or restricted dispute evidence" do
    with_dispute_fixture_key(fn ->
      key = Application.fetch_env!(:new_you, :fixture_webhook_key)
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, recipient)

      event =
        paystack_dispute_event(source, "972", "pending", nil)
        |> put_in(["data", "integration"], 259)

      raw = Jason.encode!(event)
      assert 401 == dispute_post(raw <> " ", key, raw)
      assert 413 == dispute_post(String.duplicate("x", 8193), key)
      assert 400 == dispute_post(Jason.encode!(put_in(event, ["data", "domain"], "live")), key)
      assert 400 == dispute_post(Jason.encode!(put_in(event, ["data", "integration"], 987)), key)

      assert 400 ==
               dispute_post(
                 Jason.encode!(put_in(event, ["data", "transaction", "domain"], "live")),
                 key
               )

      assert 0 == Ash.count!(PaystackDisputeReceipt, authorize?: false)
      work = NewYou.Commerce.PaystackDisputeException
      assert 0 == Ash.count!(work, authorize?: false)

      for exception <- [
            put_in(event, ["data", "transaction", "reference"], "private-unmatched"),
            Map.put(event, "event", "charge.dispute.unexpected"),
            put_in(event, ["data", "status"], nil)
          ] do
        body = Jason.encode!(exception)
        :ok = NewYou.Proof.P805.track_webhook_receipt_digest(:crypto.hash(:sha256, body))
        assert 200 == dispute_post(body, key)
        assert 200 == dispute_post(body, key)
      end

      assert 3 == Ash.count!(work, authorize?: false)
      assert {:ok, []} = Ash.read(work, authorize?: true)
      assert 0 == Ash.count!(PaystackDisputeCase, authorize?: false)

      exception =
        work |> Ash.Query.filter(reason == :unmatched) |> Ash.read_one!(authorize?: false)

      {_, finance, privacy, audit} = disclosure_scope(payer, recipient, exception.id)
      projection = NewYou.Commerce.FixtureDisputeProjection

      assert {:error, :evidence_unavailable} =
               projection.read_paystack(
                 recipient.credentials,
                 exception.id,
                 finance,
                 privacy,
                 audit
               )

      assert {:ok, attention} =
               projection.read_paystack(payer.credentials, exception.id, finance, privacy, audit)

      assert attention == %{
               status: :unresolved,
               reason: :unmatched,
               dispute_id: "972",
               due_at: nil,
               deadline_status: :missing,
               response: :manual_paystack_dashboard,
               received_at: exception.received_at
             }

      resolved = paystack_dispute_event(source, "972", "resolved", "declined")
      reminder = paystack_dispute_event(source, "972", "awaiting-merchant-feedback", nil)

      for delivery <- [event, resolved, reminder, event] do
        body = Jason.encode!(delivery)
        assert 200 == dispute_post(body, key)
      end

      assert 3 == Ash.count!(PaystackDisputeReceipt, authorize?: false)
      assert [%{payment_id: payment}] = Ash.read!(PaystackDisputeCase, authorize?: false)
      assert payment == source.payment_id
      refute dispute_case(payment, "972").state in [:restored, :lost]
    end)
  end

  test "signed ambiguous dispute JSON is rejected before any ownership decision" do
    with_dispute_fixture_key(fn ->
      key = Application.fetch_env!(:new_you, :fixture_webhook_key)
      payer = verified_party()
      publish!(:plan)
      source = qualified_plan_source(payer, verified_party())
      grant_original_plan(source)
      event = paystack_dispute_event(source, "973", "pending", nil)
      data = event["data"] |> Map.put("integration", 259)
      transaction = data["transaction"]

      for {object, member, foreign, wrap} <- [
            {event, "event", "charge.dispute.resolve", &Function.identity/1},
            {data, "domain", "live", &~s({"event":"charge.dispute.create","data":#{&1}})},
            {data, "integration", 987, &~s({"event":"charge.dispute.create","data":#{&1}})},
            {transaction, "reference", "other",
             fn json ->
               String.replace(Jason.encode!(event), Jason.encode!(transaction), json)
             end},
            {transaction, "id", "123456789",
             fn json ->
               String.replace(Jason.encode!(event), Jason.encode!(transaction), json)
             end}
          ],
          order <- [:first, :last] do
        extra = Jason.encode!(member) <> ":" <> Jason.encode!(foreign)
        encoded = Jason.encode!(object)
        inner = binary_part(encoded, 1, byte_size(encoded) - 2)
        members = if order == :first, do: [extra, inner], else: [inner, extra]
        body = wrap.("{" <> Enum.join(members, ",") <> "}")
        :ok = NewYou.Proof.P805.track_webhook_receipt_digest(:crypto.hash(:sha256, body))
        assert 400 == dispute_post(body, key)
      end

      assert 0 == Ash.count!(PaystackDisputeException, authorize?: false)
      assert 0 == Ash.count!(PaystackDisputeReceipt, authorize?: false)
      assert 0 == Ash.count!(PaystackDisputeCase, authorize?: false)
      assert_source_right(source, :held_unconsumed)
      assert 200 == dispute_post(Jason.encode!(event), key)
      assert :contested == dispute_case(source.payment_id, "973").state
    end)
  end

  test "independent signed deliveries retain one unbound exception and recover before ACK" do
    with_dispute_fixture_key(fn ->
      key = Application.fetch_env!(:new_you, :fixture_webhook_key)

      raw =
        Jason.encode!(%{
          "event" => "charge.dispute.remind",
          "data" => %{"domain" => "test", "note" => operation()}
        })

      digest = :crypto.hash(:sha256, raw)
      :ok = NewYou.Proof.P805.track_webhook_receipt_digest(digest)
      assert [200, 200] == contend(fn -> dispute_post(raw, key) end)

      assert [%{digest: ^digest, dispute_id: nil} = original] =
               Ash.read!(PaystackDisputeException, authorize?: false)

      interrupted =
        Jason.encode!(%{
          "event" => "charge.dispute.create",
          "data" => %{"domain" => "test", "note" => operation()}
        })

      interrupted_digest = :crypto.hash(:sha256, interrupted)
      :ok = NewYou.Proof.P805.track_webhook_receipt_digest(interrupted_digest)
      interrupt_after_commit(interrupted, key)
      query = Ash.Query.filter(PaystackDisputeException, digest == ^interrupted_digest)
      assert [committed] = Ash.read!(query, authorize?: false)
      assert 200 == dispute_post(interrupted, key)
      assert [^committed] = Ash.read!(query, authorize?: false)

      assert [^original] =
               Ash.Query.filter(PaystackDisputeException, digest == ^digest)
               |> Ash.read!(authorize?: false)

      assert 0 == Ash.count!(PaystackDisputeReceipt, authorize?: false)
      assert 0 == Ash.count!(PaystackDisputeCase, authorize?: false)
    end)
  end

  test "competing first dispute bindings preserve only the winning payment and effect" do
    with_dispute_fixture_key(fn ->
      key = Application.fetch_env!(:new_you, :fixture_webhook_key)
      payer = verified_party()
      publish!(:plan)

      sources =
        for _ <- 1..2 do
          source = qualified_plan_source(payer, verified_party())
          grant_original_plan(source)
          source
        end

      bodies =
        for source <- sources do
          body = Jason.encode!(paystack_dispute_event(source, "974", "pending", nil))
          :ok = NewYou.Proof.P805.track_webhook_receipt_digest(:crypto.hash(:sha256, body))
          body
        end

      [first, second] = bodies

      results =
        contend_pair(fn -> dispute_post(first, key) end, fn -> dispute_post(second, key) end)

      assert [%{payment_id: winner, state: :contested} = dispute] =
               Ash.read!(PaystackDisputeCase, authorize?: false)

      {won, lost} =
        Enum.split_with(Enum.zip([sources, bodies, results]), fn {source, _, _} ->
          source.payment_id == winner
        end)

      assert [{winning, accepted, 200}] = won
      assert [{losing, rejected, status}] = lost
      assert status in [200, 503]
      if status == 503, do: assert(200 == dispute_post(rejected, key))

      assert [%{payment_id: ^winner, digest: accepted_digest}] =
               Ash.read!(PaystackDisputeReceipt, authorize?: false)

      assert accepted_digest == :crypto.hash(:sha256, accepted)

      assert [%{reason: :unmatched, digest: rejected_digest}] =
               Ash.read!(PaystackDisputeException, authorize?: false)

      assert rejected_digest == :crypto.hash(:sha256, rejected)
      assert :ok == Commerce.deliver_paystack_dispute(dispute.id)
      assert_source_right(winning, :suspended)
      assert_source_right(losing, :held_unconsumed)
    end)
  end

  test "scoped Finance discovers an opaque exception and opens missing-ID work separately" do
    with_dispute_fixture_key(fn ->
      key = Application.fetch_env!(:new_you, :fixture_webhook_key)

      raw =
        Jason.encode!(%{
          "event" => "charge.dispute.create",
          "data" => %{"domain" => "test", "note" => operation()}
        })

      :ok = NewYou.Proof.P805.track_webhook_receipt_digest(:crypto.hash(:sha256, raw))
      assert 200 == dispute_post(raw, key)
      actor = verified_party()
      target = verified_party()
      projection = NewYou.Commerce.FixtureDisputeProjection
      index = projection.exception_index_id()
      {op, finance, privacy, audit} = disclosure_scope(actor, target, index)

      assert {:error, :evidence_unavailable} =
               projection.discover_exceptions(target.credentials, finance, privacy, audit)

      assert {:ok, [id]} =
               projection.discover_exceptions(actor.credentials, finance, privacy, audit)

      assert {:ok, ^id} = Ecto.UUID.cast(id)

      assert {:ok, []} =
               projection.discover_exceptions(actor.credentials, finance, privacy, audit, id)

      assert [%{dispute_id: ^index, field_set: "paystack_exception_ids_v1"}] =
               NewYou.Audit.FixtureDisputeDisclosure
               |> Ash.Query.filter(operation_id == ^op)
               |> Ash.read!(authorize?: false)

      assert {:error, :evidence_unavailable} =
               projection.read_paystack(actor.credentials, id, finance, privacy, audit)

      assert {:ok, :withdrawn} =
               NewYou.Privacy.FixtureDisputePurpose.withdraw(target.account_id, op, index)

      assert {:error, :evidence_unavailable} =
               projection.discover_exceptions(actor.credentials, finance, privacy, audit)

      {_, f, p, a} = disclosure_scope(actor, target, id)

      assert {:error, :evidence_unavailable} =
               projection.discover_exceptions(actor.credentials, f, p, a)

      assert {:ok,
              %{
                dispute_id: nil,
                status: :unresolved,
                response: :manual_paystack_dashboard,
                deadline_status: :missing
              }} = projection.read_paystack(actor.credentials, id, f, p, a)
    end)
  end

  defp interrupt_after_commit(raw, key) do
    {pid, monitor} =
      spawn_monitor(fn ->
        receive do
          :start ->
            Sandbox.unboxed_run(Repo, fn ->
              dispute_post(raw, key)
            end)
        end
      end)

    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :paystack_dispute, :webhook_committed],
        fn _, _, _, target -> if self() == target, do: Process.exit(self(), :kill) end,
        pid
      )

    try do
      send(pid, :start)
      assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 3_000
    after
      :telemetry.detach(handler)
    end
  end

  defp dispute_post(body, key, signed \\ nil) do
    time = Integer.to_string(System.system_time(:second))

    digest =
      :crypto.mac(:hmac, :sha512, key, [time, ".", signed || body]) |> Base.encode16(case: :lower)

    conn =
      build_conn()
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("paystack-signature", "t=#{time},v1=synthetic:#{digest}")
      |> post("/api/webhooks/paystack", body)

    conn.status
  end

  test "authenticated Paystack dispute evidence is durable, replay safe, and fences refunds" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)

        event = paystack_dispute_event(source, "731", "pending", nil)
        raw = Jason.encode!(event)
        signature = sign_paystack_fixture(raw)

        assert {:error, :unauthenticated} =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw <> " ", [signature])

        assert [] = Ash.read!(PaystackDisputeReceipt, authorize?: false)

        for invalid <- [
              put_in(event, ["data", "transaction", "reference"], "foreign-reference"),
              update_in(event, ["data", "transaction", "amount"], &(&1 + 1)),
              put_in(event, ["data", "transaction", "id"], "99999999999999999999"),
              put_in(event, ["data", "domain"], "live")
            ] do
          invalid_raw = Jason.encode!(invalid)

          assert {:error, _} =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                     invalid_raw,
                     [sign_paystack_fixture(invalid_raw)]
                   )
        end

        assert [] = Ash.read!(PaystackDisputeReceipt, authorize?: false)

        assert :ok = HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])

        assert [:ok, :ok] =
                 contend(fn ->
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])
                 end)

        [receipt] =
          PaystackDisputeReceipt
          |> Ash.Query.filter(payment_id == ^source.payment_id)
          |> Ash.read!(authorize?: false)

        [dispute] =
          PaystackDisputeCase
          |> Ash.Query.filter(payment_id == ^source.payment_id)
          |> Ash.read!(authorize?: false)

        assert receipt.source == :webhook
        assert receipt.state == :qualified
        assert receipt.applied_version == 1
        assert receipt.transaction_id == source.transaction_id
        assert receipt.transaction_amount_minor == source.amount_minor
        assert receipt.dispute_id == "731"
        assert dispute.state == :contested
        assert dispute.reconcile_version == 1
        assert dispute.effect_version == 1

        assert :ok = HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])

        assert %{reconcile_version: 1, effect_version: 1} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   assert {:ok, _source, _purchase} =
                            PaystackRefundSource.bound_locked(source.payment_id, :plan)

                   case = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(case, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   assert {:ok, _source, _purchase} =
                            PaystackRefundSource.bound_locked(source.payment_id, :plan)

                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        contradictory = paystack_dispute_event(source, "731", "resolved", "declined")
        contradictory_raw = Jason.encode!(contradictory)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_raw,
                   [sign_paystack_fixture(contradictory_raw)]
                 )

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: contradictory["data"]}),
                   %{"status" => true, "data" => contradictory["data"]}
                 )

        assert %{
                 state: :conflict,
                 provider_status: "pending",
                 resolution: nil,
                 reconcile_version: 2,
                 effect_version: 1
               } =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert 3 ==
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id)
                 |> Ash.count!(authorize?: false)

        assert 1 ==
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and source == :read)
                 |> Ash.count!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "Paystack disputes reconcile through TEST loopback and deliver source-specific consequences" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:bundle)
        source = qualified_plan_source(payer, recipient, :bundle)
        grant_original_plan(source)
        {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)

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
        independent = qualified_plan_source(payer, verified_party())
        grant_original_plan(independent)

        open_event = paystack_dispute_event(source, "741", "pending", nil)
        open_raw = Jason.encode!(open_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   open_raw,
                   [sign_paystack_fixture(open_raw)]
                 )

        dispute = dispute_case(source.payment_id, "741")
        assert dispute.state == :contested
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_component_right(source, :plan, :suspended)
        assert_component_right(source, :assessment, :suspended)
        assert_source_right(independent, :held_unconsumed)
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        restored_data =
          open_event["data"] |> Map.put("status", "resolved") |> Map.put("resolution", "declined")

        owner = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _ ->
            send(owner, {:paystack_dispute_get, conn.method, conn.request_path})
            assert conn.method == "GET"
            assert conn.request_path == "/__test/dispute/741"
            HostedCheckoutReceiver.json(conn, 200, %{status: true, data: restored_data})
          end,
          fn listener, _tag ->
            {program, args} =
              FreshMix.command([
                "run",
                "--no-compile",
                "test/proof/well195_paystack_dispute_restart.exs"
              ])

            input =
              Jason.encode!(%{
                case_id: dispute.id,
                port: listener.port,
                certificate: Base.encode64(listener.certificate)
              })

            restart_result = P815Port.run(program, args, input, 60_000)

            assert %{status: :ok, cleanup: :confirmed, marker: :well195_completed} =
                     restart_result

            assert_receive {:paystack_dispute_get, "GET", "/__test/dispute/741"}
          end
        )

        restored = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert restored.state == :restored
        assert restored.reconcile_version == 3
        assert restored.acknowledged_version == 2
        assert_component_right(source, :plan, :held_unconsumed)
        assert_component_right(source, :assessment, :held_unconsumed)
        assert_source_right(independent, :held_unconsumed)
        assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

        foreign_event = paystack_dispute_event(independent, "741", "resolved", "declined")
        foreign_raw = Jason.encode!(foreign_event)

        assert {:error, _} =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   foreign_raw,
                   [sign_paystack_fixture(foreign_raw)]
                 )

        :ok = NewYou.Proof.P805.track_webhook_receipt_digest(:crypto.hash(:sha256, foreign_raw))
        assert 200 == dispute_post(foreign_raw, key)

        assert [%{reason: :unmatched, dispute_id: "741"}] =
                 Ash.read!(NewYou.Commerce.PaystackDisputeException, authorize?: false)

        assert [] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^independent.payment_id)
                 |> Ash.read!(authorize?: false)

        stale_restored_event =
          open_event
          |> Map.put("event", "charge.dispute.remind")
          |> put_in(["data", "status"], "awaiting-merchant-feedback")

        stale_restored_raw = Jason.encode!(stale_restored_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   stale_restored_raw,
                   [sign_paystack_fixture(stale_restored_raw)]
                 )

        restored_after_stale = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert restored_after_stale.state == :restored
        assert restored_after_stale.qualified_effect == :restore
        assert restored_after_stale.effect_version == restored.effect_version + 1
        assert %DateTime{} = restored_after_stale.read_after
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)
        assert_component_right(source, :plan, :held_unconsumed)

        matching_before = Jason.encode!(%{event: "charge.dispute.remind", data: restored_data})

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   matching_before,
                   [sign_paystack_fixture(matching_before)]
                 )

        assert %{read_after: %DateTime{}} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert {:ok, {:ok, retry_read}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   stale_restored_raw,
                   [sign_paystack_fixture(stale_restored_raw)]
                 )

        assert %{read_token: token} = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert token == retry_read.read_token

        matching_during = Jason.encode!(%{event: "charge.dispute.create", data: restored_data})

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   matching_during,
                   [sign_paystack_fixture(matching_during)]
                 )

        assert %{read_token: ^token} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   token,
                   Jason.encode!(%{status: true, data: restored_data}),
                   %{"status" => true, "data" => restored_data}
                 )

        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

        ambiguous_event =
          open_event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))
          |> put_in(["data", "currency"], "USD")

        ambiguous_raw = Jason.encode!(ambiguous_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   ambiguous_raw,
                   [sign_paystack_fixture(ambiguous_raw)]
                 )

        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)
        assert_component_right(source, :plan, :held_unconsumed)
        assert_component_right(source, :assessment, :held_unconsumed)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)

        transaction_amount = payment_amount(source.payment_id)

        lost_data =
          open_event["data"]
          |> Map.put("id", "742")
          |> Map.put("status", "resolved")
          |> Map.put("resolution", "merchant-accepted")
          |> Map.put("refund_amount", transaction_amount)
          |> Map.put("currency", "ZAR")

        lost_event = %{open_event | "event" => "charge.dispute.resolve", "data" => lost_data}
        lost_raw = Jason.encode!(lost_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   lost_raw,
                   [sign_paystack_fixture(lost_raw)]
                 )

        lost = dispute_case(source.payment_id, "742")
        assert lost.state == :unresolved
        qualify_paystack_dispute(lost.id, :lost)
        assert :ok = Commerce.deliver_paystack_dispute(lost.id)
        assert_component_right(source, :plan, :ended)
        assert_component_right(source, :assessment, :ended)
        assert_source_right(independent, :held_unconsumed)
        qualified_lost = Ash.get!(PaystackDisputeCase, lost.id, authorize?: false)

        stale_lost_event =
          lost_event
          |> Map.put("event", "charge.dispute.remind")
          |> put_in(["data", "status"], "pending")

        stale_lost_raw = Jason.encode!(stale_lost_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   stale_lost_raw,
                   [sign_paystack_fixture(stale_lost_raw)]
                 )

        lost_after_stale = Ash.get!(PaystackDisputeCase, lost.id, authorize?: false)
        assert lost_after_stale.state == :lost
        assert lost_after_stale.qualified_effect == :end
        assert lost_after_stale.effect_version == qualified_lost.effect_version + 1
        assert %DateTime{} = lost_after_stale.read_after

        assert :ok = Commerce.deliver_paystack_dispute(lost.id)
        assert_component_right(source, :plan, :ended)
        assert_component_right(source, :assessment, :ended)

        assert {:error, _} =
                 Ash.update(lost_after_stale, %{outcome: :restored},
                   action: :qualify_test_outcome,
                   authorize?: false
                 )

        [original_consequence] =
          Commerce.PaymentConsequence
          |> Ash.Query.filter(purchase_id == ^source.purchase_id and delivery_kind == :plan)
          |> Ash.read!(authorize?: false)

        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(original_consequence.id)
        assert_component_right(source, :plan, :ended)
        assert_component_right(source, :assessment, :ended)

        late_recipient = verified_party()
        assert :ok = establish_clear_eligibility(late_recipient)
        publish!(:bundle)
        late_source = qualified_plan_source(payer, late_recipient, :bundle)
        assert {:ok, late_consequence} = establish_original_plan_consequence(late_source)
        late_event = paystack_dispute_event(late_source, "743", "pending", nil)
        late_raw = Jason.encode!(late_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   late_raw,
                   [sign_paystack_fixture(late_raw)]
                 )

        late_dispute = dispute_case(late_source.payment_id, "743")
        assert :ok = Commerce.deliver_paystack_dispute(late_dispute.id)

        assert {:error, :delivery_unavailable} =
                 Commerce.deliver_plan_payment_consequence(late_consequence.id)

        assert {:ok, [open_consequence]} =
                 Commerce.open_plan_payment_consequences(late_source.purchase_id)

        assert open_consequence == late_consequence.id

        qualify_paystack_dispute(late_dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(late_dispute.id)

        assert {:ok, %NewYou.Entitlements.PlanRight{payment_id: payment_id}} =
                 Commerce.deliver_plan_payment_consequence(late_consequence.id)

        assert payment_id == late_source.payment_id
        assert {:ok, []} = Commerce.open_plan_payment_consequences(late_source.purchase_id)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "Paystack dispute replay, contradiction and stale read preserve the authenticated current case" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)

        event_a = paystack_dispute_event(source, "751", "pending", nil)
        event_a = put_in(event_a, ["data", "dueAt"], "2026-12-01T00:00:00Z")
        raw_a = Jason.encode!(event_a)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw_a, [
                   sign_paystack_fixture(raw_a)
                 ])

        dispute = dispute_case(source.payment_id, "751")

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        event_b =
          event_a
          |> Map.put("event", "charge.dispute.remind")
          |> put_in(["data", "dueAt"], "2026-12-02T00:00:00Z")

        raw_b = Jason.encode!(event_b)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw_b, [
                   sign_paystack_fixture(raw_b)
                 ])

        current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert current.due_at == "2026-12-02T00:00:00Z"
        assert current.read_token == reserved.read_token
        assert current.reconcile_version == 2
        assert current.effect_version == 1

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw_a, [
                   sign_paystack_fixture(raw_a)
                 ])

        replayed = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert replayed.last_receipt_id == current.last_receipt_id
        assert replayed.read_token == reserved.read_token
        assert replayed.reconcile_version == 2

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        event_conflict =
          event_a
          |> Map.put("event", "charge.dispute.resolve")
          |> update_in(
            ["data"],
            &(&1 |> Map.put("status", "resolved") |> Map.put("resolution", "declined"))
          )

        raw_conflict = Jason.encode!(event_conflict)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   raw_conflict,
                   [sign_paystack_fixture(raw_conflict)]
                 )

        assert %{state: :conflict, provider_status: "pending", resolution: nil, read_token: nil} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert {:ok, {:ok, newer}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: event_a["data"]}),
                   %{"status" => true, "data" => event_a["data"]}
                 )

        assert %{state: :conflict, read_token: token} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert token == newer.read_token

        assert 1 ==
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and source == :read)
                 |> Ash.count!(authorize?: false)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   newer.read_token,
                   Jason.encode!(%{status: true, data: event_a["data"]}),
                   %{"status" => true, "data" => event_a["data"]}
                 )

        assert [%{state: :quarantined}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(read_token == ^reserved.read_token)
                 |> Ash.read!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "contradictory terminal evidence keeps restored access suspended until explicit qualification" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7831", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7831")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)
        assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

        contradictory =
          event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

        contradictory_raw = Jason.encode!(contradictory)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_raw,
                   [sign_paystack_fixture(contradictory_raw)]
                 )

        assert %{state: :restored, qualified_effect: :restore} =
                 current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert [%{id: pending_receipt_id, state: :pending}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and state == :pending)
                 |> Ash.read!(authorize?: false)

        assert {:ok, {{:ok, :suspend}, {:ok, :suspend}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        acknowledged = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert acknowledged.effect_version == acknowledged.acknowledged_version
        now = DateTime.utc_now()
        from = DateTime.add(now, -60)
        shape = %{source: :paystack_list, feed: :dispute, from_at: from, until_at: now}

        row =
          paystack_dispute_event(source, "7831", "resolved", "declined")["data"]
          |> Map.put("createdAt", DateTime.to_iso8601(from))

        evidence = NewYou.Commerce.PaystackListEvidence
        assert {:ok, payload} = evidence.normalize(shape, row)

        assert {:ok, :owner_unresolved} =
                 evidence.apply(shape, %{payload: Jason.decode!(Jason.encode!(payload))})

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_raw,
                   [sign_paystack_fixture(contradictory_raw)]
                 )

        assert Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false).effect_version ==
                 current.effect_version

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   latest = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(latest, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: event["data"]}),
                   %{"status" => true, "data" => event["data"]}
                 )

        assert %{state: :pending} =
                 Ash.get!(PaystackDisputeReceipt, pending_receipt_id, authorize?: false)

        assert 2 ==
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and state == :pending)
                 |> Ash.count!(authorize?: false)

        assert %{state: :restored, qualified_effect: :restore} =
                 current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert current.effect_version > current.acknowledged_version

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        # Only an explicit TEST qualification bound to the source evidence can
        # resolve the disagreement; a current read cannot infer terminality.
        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)
        assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        assert_source_right(source, :held_unconsumed)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "contradictory terminal evidence cannot resurrect a lost right" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7832", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7832")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        qualify_paystack_dispute(dispute.id, :lost)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :ended)

        contradictory =
          event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

        contradictory_raw = Jason.encode!(contradictory)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_raw,
                   [sign_paystack_fixture(contradictory_raw)]
                 )

        assert %{state: :lost, qualified_effect: :end} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert [%{state: :pending}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and state == :pending)
                 |> Ash.read!(authorize?: false)

        assert {:ok, {{:ok, :end}, {:ok, :end}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :ended)
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   latest = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(latest, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: event["data"]}),
                   %{"status" => true, "data" => event["data"]}
                 )

        assert %{state: :lost, qualified_effect: :end} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :ended)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        assert_source_right(source, :ended)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  # Signed fixture ingress records a :local_fixture receipt, so this stale success
  # is foreign to the Paystack source and is denied. Same-source replay through
  # Commerce qualification is proved by the WELL-262 lost-dispute test below.
  test "stale signed charge success ingress cannot resurrect access after dispute finality" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7833", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7833")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        qualify_paystack_dispute(dispute.id, :lost)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :ended)

        payment = Ash.get!(VerifiedPayment, source.payment_id, authorize?: false)

        original_receipt =
          Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)

        stale_success = %{
          "event" => "charge.success",
          "data" => %{
            "reference" => original_receipt.reference,
            "id" => original_receipt.transaction_id,
            "amount" => original_receipt.amount_minor,
            "currency" => original_receipt.currency,
            "status" => "success",
            "provider" => "paystack",
            "integration" => "local_fixture",
            "environment" => "test"
          }
        }

        stale_raw = Jason.encode!(stale_success)
        assert :ok = HostedPaymentEvidence.ingest(stale_raw, [sign_paystack_fixture(stale_raw)])
        digest = :crypto.hash(:sha256, stale_raw)

        stale_receipt =
          Ash.read_one!(Ash.Query.filter(HostedPaymentReceipt, digest == ^digest),
            authorize?: false
          )

        assert %{integration: :local_fixture} = stale_receipt
        assert :ok = Commerce.apply_hosted_payment_evidence(stale_receipt.id)

        assert %{state: :quarantined, classification: :source_mismatch} =
                 Ash.get!(HostedPaymentReceipt, stale_receipt.id, authorize?: false)

        assert Ash.get!(VerifiedPayment, source.payment_id, authorize?: false) == payment

        assert %{state: :lost, qualified_effect: :end} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert_source_right(source, :ended)
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "the operator case view exposes qualified Paystack disputes without provider identifiers" do
    with_dispute_fixture_key(fn fixture ->
      %{source: source, payment: payment, payer: payer, recipient: recipient} =
        commerce_qualified_plan()

      open_raw = Jason.encode!(paystack_dispute_event(source, "25903", "pending", nil))

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(open_raw, [
                 sign_paystack_fixture(open_raw)
               ])

      assert %{state: :contested, effect_version: effect, acknowledged_version: acknowledged} =
               dispute_case(payment.id, "25903")

      assert effect > acknowledged
      {maker, _, _, _, _, inspect_grant} = correction_grants(fixture, source)
      view = {:finance, inspect_grant}

      assert {:ok, projection} =
               Commerce.read_fixture_commercial_case(maker, source.purchase_id, view)

      assert projection.dispute_statuses == [:contested]

      assert {:ok, operator_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert operator_projection.dispute_statuses == [:contested]
      assert operator_projection.commercial_status == :verified
      assert operator_projection.amount_minor == 39_900
      assert operator_projection.accepted_allocation.plan.amount_minor == 39_900
      assert operator_projection.primary_collection_amount_minor == 39_900
      assert operator_projection.primary_refund_status == :none
      assert operator_projection.primary_outstanding_amount_minor == 0
      assert operator_projection.additional_collection_status == :unresolved
      refute is_integer(operator_projection.additional_collection_amount_minor)

      assert operator_projection.primary_dispute_effect_acknowledgement ==
               :pending_effect_acknowledgement

      assert operator_projection.primary_qualified_dispute_access_effect == :suspend
      assert operator_projection.right_status.plan == :suspended
      assert operator_projection.stored_right_status.plan == :held_unconsumed

      assert operator_projection.initial_entitlement_consequence_acknowledgement ==
               :entitlement_consequence_acknowledged

      refute Map.has_key?(operator_projection, :provider_transaction_id)
      refute Map.has_key?(operator_projection, :provider_receipt_id)

      assert {:ok, payer_projection} =
               Commerce.read_fixture_commercial_case(
                 payer.credentials,
                 source.purchase_id,
                 :payer
               )

      assert payer_projection.dispute_statuses == [:contested]
      refute Map.has_key?(payer_projection, :primary_refund_status)
      refute Map.has_key?(payer_projection, :primary_refund_evidence_status)

      assert {:ok, recipient_access} =
               NewYou.Entitlements.fixture_purchase_access(
                 recipient.credentials,
                 source.purchase_id
               )

      assert Map.keys(recipient_access) |> Enum.sort() == [:outstanding?, :rights]
      assert recipient_access == %{rights: %{plan: :suspended}, outstanding?: false}

      for hidden <- [
            :primary_dispute_effect_acknowledgement,
            :primary_qualified_dispute_access_effect,
            :initial_entitlement_consequence_acknowledgement,
            :stored_right_status
          ] do
        refute Map.has_key?(payer_projection, hidden)
      end

      assert :ok = Commerce.deliver_paystack_dispute(dispute_case(payment.id, "25903").id)

      assert {:ok, acknowledged_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert acknowledged_projection.primary_dispute_effect_acknowledgement ==
               :effect_acknowledged

      assert acknowledged_projection.stored_right_status.plan == :suspended
      assert acknowledged_projection.right_status.plan == :suspended

      issuer = P813HoldFixture.factor_member()

      support_approval =
        Grants.approve(
          source.purchase_id,
          source.payer_id,
          issuer,
          fixture.approver,
          :approve_support_commercial_grant
        )

      Grants.step_up!(issuer)
      support_actor = P813HoldFixture.factor_member()

      support_grant =
        Grants.issue!(issuer, support_approval, support_actor, :support_commercial_read)

      support_credentials = Grants.step_up!(support_actor)

      assert {:ok, support_projection} =
               Commerce.read_fixture_operator_case(
                 support_credentials,
                 source.purchase_id,
                 {:support, support_grant.id}
               )

      assert support_projection.dispute_statuses == [:contested]
      assert support_projection.right_status.plan == :suspended
      assert support_projection.stored_right_status.plan == :suspended

      for hidden <- [
            :amount_minor,
            :accepted_allocation,
            :primary_collection_amount_minor,
            :additional_collection_amount_minor,
            :outstanding_amount_minor,
            :payment_id
          ] do
        refute Map.has_key?(support_projection, hidden)
      end

      assert {:ok, recipient_projection} =
               Commerce.read_fixture_commercial_case(
                 recipient.credentials,
                 source.purchase_id,
                 :recipient
               )

      assert Map.keys(recipient_projection) |> Enum.sort() ==
               [:case_reference, :components, :right_status]

      assert [%{outcome: :succeeded} | _] =
               NewYou.Audit.EvidenceObligation
               |> Ash.Query.filter(
                 case_id == ^source.purchase_id and
                   evidence_type == :fixture_commercial_case_disclosed
               )
               |> Ash.read!(authorize?: false)
    end)
  end

  test "operator Paystack inspection denies foreign and unqualified receipts" do
    P813HoldFixture.with_fixture(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan, %{amount_minor: 39_900, plan_list_minor: 39_900})
      maker = Grants.step_up!(fixture.actor)

      {unclaimed, unclaimed_reference} =
        provider_plan_checkout(payer, recipient, initialize?: false)

      unclaimed_receipt =
        paystack_verify_receipt(
          paystack_verify(unclaimed_reference, large_provider_id()),
          unclaimed_reference
        )

      assert :ok = Commerce.apply_hosted_payment_evidence(unclaimed_receipt.id)

      assert %{state: :quarantined, classification: :source_mismatch} =
               Ash.get!(HostedPaymentReceipt, unclaimed_receipt.id, authorize?: false)

      {foreign, foreign_reference} =
        provider_plan_checkout(payer, recipient, initialize?: true)

      foreign_receipt =
        paystack_verify_receipt(
          paystack_verify(foreign_reference, large_provider_id()),
          foreign_reference,
          %{integration: :local_fixture}
        )

      assert :ok = Commerce.apply_hosted_payment_evidence(foreign_receipt.id)

      assert %{state: :quarantined, classification: :source_mismatch} =
               Ash.get!(HostedPaymentReceipt, foreign_receipt.id, authorize?: false)

      for accepted <- [unclaimed, foreign] do
        case_id = accepted.purchase_id
        assert :ok = NewYou.Privacy.allow_fixture_commercial_case(payer.account_id, case_id)

        inspection_grant =
          operator_inspection_grant(
            fixture,
            %{purchase_id: case_id, payer_id: payer.account_id},
            fixture.actor
          )

        assert {:error, :commercial_case_unavailable} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   case_id,
                   {:finance, inspection_grant}
                 )
      end
    end)
  end

  test "operator Paystack inspection denies unsupported products and receipt integration" do
    P813HoldFixture.with_fixture(fn fixture ->
      maker = Grants.step_up!(fixture.actor)

      unsupported_products = [
        {:assessment, :assessment},
        {:bundle, :plan}
      ]

      for {product, component} <- unsupported_products do
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(product)
        source = qualified_provider_product_source(payer, recipient, product, component)

        assert :ok =
                 NewYou.Privacy.allow_fixture_commercial_case(
                   payer.account_id,
                   source.purchase_id
                 )

        grant = operator_inspection_grant(fixture, source, fixture.actor)

        assert {:error, :commercial_case_unavailable} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, grant}
                 )
      end

      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan)

      mismatched_source =
        qualified_provider_product_source(
          payer,
          recipient,
          :plan,
          :plan,
          receipt_integration: :local_fixture
        )

      payment = Ash.get!(VerifiedPayment, mismatched_source.payment_id, authorize?: false)
      receipt = Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)
      assert payment.collection_kind == :primary
      assert payment.provider_receipt_id == receipt.id
      assert receipt.provider == :paystack
      assert receipt.integration == :local_fixture
      assert receipt.environment == :test
      assert receipt.state == :qualified

      assert :ok =
               NewYou.Privacy.allow_fixture_commercial_case(
                 payer.account_id,
                 mismatched_source.purchase_id
               )

      grant = operator_inspection_grant(fixture, mismatched_source, fixture.actor)

      assert {:error, :commercial_case_unavailable} =
               Commerce.read_fixture_operator_case(
                 maker,
                 mismatched_source.purchase_id,
                 {:finance, grant}
               )

      invalid_environment_receipt =
        HostedPaymentReceipt
        |> Ash.Changeset.for_create(:receive_evidence, %{
          source: :verify,
          integration: :voelgoedwinkel,
          digest: :crypto.strong_rand_bytes(32),
          requested_reference: "unsupported-environment-reference",
          reference: "unsupported-environment-reference",
          transaction_id: large_provider_id(),
          amount_minor: 39_900,
          currency: "ZAR",
          outcome: :succeeded
        })
        |> Ash.Changeset.force_change_attribute(:environment, :production)

      assert {:error, %Ash.Error.Invalid{}} =
               Ash.create(invalid_environment_receipt, authorize?: false)
    end)
  end

  test "operator projection separates qualified dispute outcomes and durable consequence acknowledgement" do
    with_dispute_fixture_key(fn fixture ->
      %{source: source, payment: payment, recipient: recipient} =
        commerce_qualified_plan(deliver_consequence?: false)

      {maker, _, _, _, _, inspect_grant} = correction_grants(fixture, source)
      view = {:finance, inspect_grant}

      assert [%{fulfilled_at: nil} = consequence] =
               Ash.Query.filter(PaymentConsequence, payment_id == ^payment.id)
               |> Ash.read!(authorize?: false)

      assert {:ok, pending_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert pending_projection.initial_entitlement_consequence_acknowledgement ==
               :pending_entitlement_consequence_acknowledgement

      assert pending_projection.stored_right_status == %{}
      assert pending_projection.right_status == %{}
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      assert {:ok, right} = Commerce.deliver_plan_payment_consequence(consequence.id)
      assert right.payment_id == payment.id

      assert {:ok, acknowledged_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert acknowledged_projection.initial_entitlement_consequence_acknowledgement ==
               :entitlement_consequence_acknowledged

      assert acknowledged_projection.stored_right_status.plan == :held_unconsumed
      assert acknowledged_projection.right_status.plan == :held_unconsumed

      first = "25911"
      first_raw = Jason.encode!(paystack_dispute_event(source, first, "pending", nil))

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(first_raw, [
                 sign_paystack_fixture(first_raw)
               ])

      first_dispute = dispute_case(payment.id, first)
      assert first_dispute.effect_version > first_dispute.acknowledged_version

      assert {:ok, pending_dispute_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert pending_dispute_projection.dispute_statuses == [:contested]

      assert pending_dispute_projection.primary_dispute_effect_acknowledgement ==
               :pending_effect_acknowledgement

      assert :ok = Commerce.deliver_paystack_dispute(first_dispute.id)
      qualify_paystack_dispute(first_dispute.id, :restored)
      assert :ok = Commerce.deliver_paystack_dispute(first_dispute.id)

      assert {:ok, restored_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert restored_projection.dispute_statuses == [:restored]

      second = "25912"
      second_raw = Jason.encode!(paystack_dispute_event(source, second, "pending", nil))

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(second_raw, [
                 sign_paystack_fixture(second_raw)
               ])

      second_dispute = dispute_case(payment.id, second)
      assert :ok = Commerce.deliver_paystack_dispute(second_dispute.id)
      qualify_paystack_dispute(second_dispute.id, :lost)
      assert :ok = Commerce.deliver_paystack_dispute(second_dispute.id)

      assert {:ok, lost_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert :lost in lost_projection.dispute_statuses
      assert :restored in lost_projection.dispute_statuses

      third = "25913"
      third_raw = Jason.encode!(paystack_dispute_event(source, third, "pending", nil))

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(third_raw, [
                 sign_paystack_fixture(third_raw)
               ])

      contradictory = paystack_dispute_event(source, third, "resolved", "declined")
      contradictory_raw = Jason.encode!(contradictory)

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(contradictory_raw, [
                 sign_paystack_fixture(contradictory_raw)
               ])

      assert %{state: :conflict} = dispute_case(payment.id, third)

      assert {:ok, unresolved_projection} =
               Commerce.read_fixture_operator_case(maker, source.purchase_id, view)

      assert :unresolved in unresolved_projection.dispute_statuses
      assert :restored in unresolved_projection.dispute_statuses
      assert :lost in unresolved_projection.dispute_statuses
    end)
  end

  test "operator refund projection separates owed unresolved and processed obligations" do
    with_operator_entry(fn ->
      with_dispute_fixture_key(fn fixture ->
        %{source: source, payment: payment, payer: payer, recipient: recipient} =
          commerce_qualified_plan()

        grants = correction_grants(fixture, source)
        {refund_id, _maker, _inspect_grant} = approve_component_refund(source, grants)
        {_maker, _checker, _propose, _check, _apply, inspect_grant} = grants

        assert {:ok, intent} =
                 PaystackRefundDispatch.reserve_approved(
                   payer.credentials,
                   source.payment_id,
                   :plan
                 )

        assert {:ok, owed_projection} =
                 Commerce.read_fixture_operator_case(
                   elem(grants, 0),
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert owed_projection.primary_refund_status == :owed
        assert owed_projection.primary_refund_evidence_status == :owed
        assert owed_projection.primary_outstanding_amount_minor == source.amount_minor

        accepted = start_supervised!({Agent, fn -> %{} end}, id: :commercial_case_refund)
        provider_refund_id = large_provider_id()

        reply = fn
          %{method: "POST"} = conn, %{"reference" => reference} ->
            refund = %{
              "id" => provider_refund_id,
              "reference" => reference,
              "transaction" => %{"id" => intent.transaction_id},
              "amount" => intent.amount_minor,
              "currency" => "ZAR",
              "domain" => "test",
              "status" => "pending"
            }

            Agent.update(accepted, &Map.put(&1, reference, refund))
            HostedCheckoutReceiver.json(conn, 200, %{status: true})

          %{path_info: ["refund"]} = conn, _ ->
            query = URI.decode_query(conn.query_string)

            rows =
              Agent.get(accepted, fn refunds ->
                Enum.flat_map(refunds, fn {_reference, refund} ->
                  list_accepted_refund(query, refund)
                end)
              end)

            HostedCheckoutReceiver.json(conn, 200, %{
              status: true,
              data: rows,
              meta: %{page: 1, perPage: 10, total: length(rows), pageCount: 1}
            })

          %{path_info: ["refund", id]} = conn, _ ->
            refund =
              Agent.get(accepted, fn refunds ->
                Enum.find_value(refunds, fn {_reference, row} ->
                  if row["id"] == id, do: row
                end)
              end)

            HostedCheckoutReceiver.json(conn, 200, %{status: true, data: refund})
        end

        HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
          assert {:ok, %{state: :unresolved}} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          assert_receive {^tag, "POST", "/refund", _, _}

          assert {:ok, unresolved_projection} =
                   Commerce.read_fixture_operator_case(
                     elem(grants, 0),
                     source.purchase_id,
                     {:finance, inspect_grant}
                   )

          assert unresolved_projection.primary_refund_status == :owed
          assert unresolved_projection.primary_refund_evidence_status == :unresolved

          assert unresolved_projection.primary_refund_evidence_integrity_status ==
                   :inconclusive

          assert unresolved_projection.primary_outstanding_amount_minor == source.amount_minor

          record_signed_refund_webhook(intent, provider_refund_id, :pending)

          support_access = operator_support_access(fixture, source)

          assert {:ok, support_projection} =
                   Commerce.read_fixture_operator_case(
                     support_access.credentials,
                     source.purchase_id,
                     {:support, support_access.grant.id}
                   )

          assert support_projection.primary_refund_status == :owed
          assert support_projection.primary_refund_evidence_status == :unresolved
          assert support_projection.primary_refund_evidence_integrity_status == :inconclusive

          for hidden <- [
                :amount_minor,
                :accepted_allocation,
                :primary_collection_amount_minor,
                :primary_outstanding_amount_minor,
                :payment_id
              ] do
            refute Map.has_key?(support_projection, hidden)
          end

          assert {:ok, payer_projection} =
                   Commerce.read_fixture_commercial_case(
                     payer.credentials,
                     source.purchase_id,
                     :payer
                   )

          assert payer_projection.correction_status == :owed
          refute Map.has_key?(payer_projection, :primary_refund_status)
          refute Map.has_key?(payer_projection, :primary_refund_evidence_status)
          refute Map.has_key?(payer_projection, :provider_transaction_id)
          refute Map.has_key?(payer_projection, :provider_receipt_id)

          support_page =
            open_commercial_case(
              support_access.actor,
              "support",
              source.purchase_id,
              support_access.grant.id,
              15
            )

          support_body = html_response(support_page, 200)
          assert support_body =~ "Primary refund status"
          assert support_body =~ "Refund owed"
          assert support_body =~ "Primary refund reconciliation status"
          assert support_body =~ "Unresolved"
          assert support_body =~ "Primary refund evidence consistency"
          assert support_body =~ "Provider refund evidence inconclusive"

          for private_value <- [
                provider_refund_id,
                intent.reference,
                intent.transaction_id,
                "test",
                payer.account_id,
                recipient.account_id,
                fixture.actor.password,
                fixture.actor.secret
              ] do
            refute support_body =~ private_value
          end

          CommercialCurrencyMarker.assert_hidden!(support_body)
          refute support_body =~ "case-propose"
          refute support_body =~ "case-approve-"
          refute support_body =~ "case-apply-"
          refute support_body =~ "case-reconcile-"
          refute support_body =~ "case-close-"

          support_af =
            open_commercial_case(
              support_access.actor,
              "support",
              source.purchase_id,
              support_access.grant.id,
              50,
              "af"
            )

          support_af_body = html_response(support_af, 200)
          assert support_af_body =~ "Status van primêre terugbetaling"
          assert support_af_body =~ "Terugbetaling verskuldig"
          assert support_af_body =~ "Status van primêre terugbetalingsversoening"
          assert support_af_body =~ "Onopgelos"
          assert support_af_body =~ "Konsekwentheid van primêre terugbetalingsbewys"
          assert support_af_body =~ "Verskaffer-terugbetalingsbewys is onbeslis"
          refute support_af_body =~ provider_refund_id
          refute support_af_body =~ intent.reference
          refute support_af_body =~ intent.transaction_id
          refute support_af_body =~ "case-propose"
          refute support_af_body =~ "case-approve-"
          refute support_af_body =~ "case-apply-"
          refute support_af_body =~ "case-reconcile-"
          refute support_af_body =~ "case-close-"

          Agent.update(accepted, fn refunds ->
            Map.update!(refunds, intent.reference, &Map.put(&1, "status", "processed"))
          end)

          assert {:ok, %{status: :processed}} = recover(intent.id, listener)
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund/" <> _, _, _}
          refute_received {^tag, _, _, _, _}

          assert {:ok, processed_projection} =
                   Commerce.read_fixture_operator_case(
                     elem(grants, 0),
                     source.purchase_id,
                     {:finance, inspect_grant}
                   )

          assert processed_projection.primary_refund_status == :processed
          assert processed_projection.primary_refund_evidence_status == :processed
          assert is_nil(processed_projection.primary_refund_evidence_integrity_status)
          assert processed_projection.primary_outstanding_amount_minor == 0
          assert processed_projection.right_status.plan == :ended
          assert processed_projection.stored_right_status.plan == :held_unconsumed

          assert [%{id: decision_id}] =
                   Ash.Query.filter(FixtureCommercialDecision, refund_id == ^refund_id)
                   |> Ash.read!(authorize?: false)

          assert %{refund_state: :processed, consequence: :awaiting} =
                   processed_decision =
                   Enum.find(processed_projection.decisions, &(&1.id == decision_id))

          assert %{state: :processed, paystack_processed_receipt_id: receipt_id} =
                   read_obligation(refund_id)

          Agent.update(accepted, fn refunds ->
            Map.update!(refunds, intent.reference, &Map.put(&1, "status", "processing"))
          end)

          assert {:unresolved, :conflicting_signed_evidence} = recover(intent.id, listener)
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund", _, _}
          assert_receive {^tag, "GET", "/refund/" <> _, _, _}
          refute_received {^tag, _, _, _, _}

          assert {:ok, later_observation_projection} =
                   Commerce.read_fixture_operator_case(
                     elem(grants, 0),
                     source.purchase_id,
                     {:finance, inspect_grant}
                   )

          assert later_observation_projection.primary_refund_status == :processed

          assert later_observation_projection.primary_refund_evidence_integrity_status ==
                   :conflicting

          assert %{state: :processed, paystack_processed_receipt_id: ^receipt_id} =
                   read_obligation(refund_id)

          assert %{refund_state: :processed, consequence: :awaiting} =
                   later_decision =
                   Enum.find(later_observation_projection.decisions, &(&1.id == decision_id))

          assert Map.take(later_decision, [:refund_state, :consequence]) ==
                   Map.take(processed_decision, [:refund_state, :consequence])

          record_signed_refund_webhook(intent, provider_refund_id, :failed)

          assert {:ok, conflicted_projection} =
                   Commerce.read_fixture_operator_case(
                     elem(grants, 0),
                     source.purchase_id,
                     {:finance, inspect_grant}
                   )

          assert conflicted_projection.primary_refund_status == :processed
          assert conflicted_projection.primary_refund_evidence_status == :processed
          assert conflicted_projection.primary_refund_evidence_integrity_status == :conflicting

          assert %{state: :processed, paystack_processed_receipt_id: ^receipt_id} =
                   read_obligation(refund_id)

          support_conflict_access = operator_support_access(fixture, source)

          assert {:ok, support_conflicted_projection} =
                   Commerce.read_fixture_operator_case(
                     support_conflict_access.credentials,
                     source.purchase_id,
                     {:support, support_conflict_access.grant.id}
                   )

          assert support_conflicted_projection.primary_refund_evidence_integrity_status ==
                   :conflicting

          support_conflict_page =
            open_commercial_case(
              support_access.actor,
              "support",
              source.purchase_id,
              support_access.grant.id,
              180
            )

          support_conflict_body = html_response(support_conflict_page, 200)
          assert support_conflict_body =~ "Primary refund evidence consistency"
          assert support_conflict_body =~ "Conflicting provider refund evidence"

          support_conflict_page_af =
            open_commercial_case(
              support_access.actor,
              "support",
              source.purchase_id,
              support_access.grant.id,
              210,
              "af"
            )

          support_conflict_body_af = html_response(support_conflict_page_af, 200)
          assert support_conflict_body_af =~ "Konsekwentheid van primêre terugbetalingsbewys"
          assert support_conflict_body_af =~ "Botsende verskaffer-terugbetalingsbewys"

          for private_value <- [provider_refund_id, intent.reference, intent.transaction_id] do
            refute support_conflict_body =~ private_value
            refute support_conflict_body_af =~ private_value
          end

          assert {:ok, payer_conflicted_projection} =
                   Commerce.read_fixture_commercial_case(
                     payer.credentials,
                     source.purchase_id,
                     :payer
                   )

          refute Map.has_key?(
                   payer_conflicted_projection,
                   :primary_refund_evidence_integrity_status
                 )

          refute Map.has_key?(processed_projection, :provider_refund_id)
          refute Map.has_key?(processed_projection, :provider_transaction_id)

          page =
            open_commercial_case(
              fixture.actor,
              "finance",
              source.purchase_id,
              inspect_grant,
              6
            )

          page_body = html_response(page, 200)
          refute page_body =~ provider_refund_id
          refute page_body =~ intent.reference
          refute page_body =~ intent.transaction_id
          refute page_body =~ "test"
          refute page_body =~ payer.account_id
          refute page_body =~ recipient.account_id
          refute page_body =~ fixture.actor.password
          refute page_body =~ fixture.actor.secret
          assert page_body =~ "Primary refund evidence status"
          assert page_body =~ "Conflicting provider refund evidence"
          refute page_body =~ "case-propose"
          refute page_body =~ "case-approve-"
          refute page_body =~ "case-apply-"
          refute page_body =~ "case-reconcile-"
          refute page_body =~ "case-close-"

          finance_af =
            open_commercial_case(
              fixture.actor,
              "finance",
              source.purchase_id,
              inspect_grant,
              30,
              "af"
            )

          finance_af_body = html_response(finance_af, 200)
          assert finance_af_body =~ "Status van primêre terugbetalingsbewys"
          assert finance_af_body =~ "Botsende verskaffer-terugbetalingsbewys"
          refute finance_af_body =~ provider_refund_id
          refute finance_af_body =~ intent.reference
          refute finance_af_body =~ intent.transaction_id
          refute finance_af_body =~ "case-propose"
          refute finance_af_body =~ "case-approve-"
          refute finance_af_body =~ "case-apply-"
          refute finance_af_body =~ "case-reconcile-"
          refute finance_af_body =~ "case-close-"
          assert get_resp_header(finance_af, "cache-control") == ["no-store"]
          assert get_resp_header(finance_af, "referrer-policy") == ["no-referrer"]

          assert :ok = Commerce.deliver_fixture_refund(refund_id)

          assert {:ok, acknowledged_projection} =
                   Commerce.read_fixture_operator_case(
                     elem(grants, 0),
                     source.purchase_id,
                     {:finance, inspect_grant}
                   )

          assert acknowledged_projection.stored_right_status.plan == :ended
          assert acknowledged_projection.right_status.plan == :ended

          assert %{refund_state: :processed, consequence: :acknowledged} =
                   Enum.find(acknowledged_projection.decisions, &(&1.id == decision_id))

          assert Ash.get!(payment.__struct__, payment.id, authorize?: false) == payment
        end)
      end)
    end)
  end

  test "verified excess collection stays separate from replay and primary refund facts" do
    with_dispute_fixture_key(fn fixture ->
      with_operator_entry(fn ->
        %{source: source, payment: primary, payer: payer} = commerce_qualified_plan()

        {maker, _, _, _, _, inspect_grant} = correction_grants(fixture, source)

        assert {:ok, no_additional_collection} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert no_additional_collection.additional_collection_display_status == :none_recorded
        assert is_nil(no_additional_collection.additional_collection_evidence_status)
        assert is_nil(no_additional_collection.additional_refund_status)
        assert is_nil(no_additional_collection.additional_refund_evidence_status)

        no_collection_page =
          open_commercial_case(fixture.actor, "finance", source.purchase_id, inspect_grant, 30)

        no_collection_body = html_response(no_collection_page, 200)
        assert no_collection_body =~ "No additional collection recorded"
        refute no_collection_body =~ "case-additional-collection-evidence"
        refute no_collection_body =~ "case-additional-refund"

        no_collection_page_af =
          open_commercial_case(
            fixture.actor,
            "finance",
            source.purchase_id,
            inspect_grant,
            60,
            "af"
          )

        no_collection_body_af = html_response(no_collection_page_af, 200)
        assert no_collection_body_af =~ "Geen bykomende invordering is aangeteken nie"
        refute no_collection_body_af =~ "case-additional-collection-evidence"
        refute no_collection_body_af =~ "case-additional-refund"

        assert {:ok, binding} = Commerce.bind_paystack_excess_reference(primary.id)

        assert {:ok, binding} =
                 Ash.update(
                   binding,
                   %{initialize_operation_id: Ash.UUID.generate(), initialize_digest: <<0::256>>},
                   action: :claim_initialize,
                   authorize?: false
                 )

        transaction = large_provider_id()
        receipt = bound_excess_receipt(source, binding, transaction, 1)
        assert {:ok, :qualified} = Commerce.apply_paystack_excess_evidence(receipt.id)
        assert {:ok, :qualified} = Commerce.apply_paystack_excess_evidence(receipt.id)

        assert [%{id: excess_id, collection_kind: :excess, provider_transaction_id: ^transaction}] =
                 VerifiedPayment
                 |> Ash.Query.filter(
                   purchase_id == ^source.purchase_id and collection_kind == :excess
                 )
                 |> Ash.read!(authorize?: false)

        assert {:ok, projection} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert projection.primary_collection_amount_minor == source.amount_minor
        assert projection.primary_outstanding_amount_minor == 0
        assert projection.additional_collection_status == :verified
        assert projection.additional_collection_display_status == :verified_refund_unresolved
        assert projection.additional_collection_evidence_status == :verified
        assert projection.additional_collection_amount_minor == source.amount_minor
        assert projection.additional_refund_evidence_integrity_status == nil
        assert projection.additional_outstanding_amount_minor == source.amount_minor
        refute Map.has_key?(projection.accepted_allocation, :excess)

        unresolved_refund_page =
          open_commercial_case(fixture.actor, "finance", source.purchase_id, inspect_grant, 90)

        assert html_response(unresolved_refund_page, 200) =~
                 "Additional collection verified; refund unresolved"

        unresolved_refund_page_af =
          open_commercial_case(
            fixture.actor,
            "finance",
            source.purchase_id,
            inspect_grant,
            120,
            "af"
          )

        assert html_response(unresolved_refund_page_af, 200) =~
                 "Bykomende invordering is geverifieer; terugbetaling is onopgelos"

        assert {:ok, excess_intent} = Commerce.reserve_paystack_excess(excess_id)

        assert {:ok, %{status: :processed}} =
                 settle_excess(excess_intent, payer, fn -> :ok end)

        assert [%{provider_refund_id: excess_provider_refund_id, status: :processed}] =
                 refund_receipts(excess_intent.id, :reconciliation)

        record_signed_refund_webhook(excess_intent, excess_provider_refund_id, :failed)

        assert {:ok, conflicted_excess} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert conflicted_excess.additional_refund_status == :processed
        assert conflicted_excess.additional_refund_evidence_status == :processed
        assert conflicted_excess.additional_refund_evidence_integrity_status == :conflicting
        assert conflicted_excess.additional_outstanding_amount_minor == 0
        assert is_nil(conflicted_excess.primary_refund_evidence_integrity_status)

        conflict_page =
          open_commercial_case(fixture.actor, "finance", source.purchase_id, inspect_grant, 150)

        conflict_body = html_response(conflict_page, 200)
        assert conflict_body =~ "Additional refund evidence consistency"
        assert conflict_body =~ "Conflicting provider refund evidence"
        refute conflict_body =~ excess_provider_refund_id
        refute conflict_body =~ excess_intent.reference
        refute conflict_body =~ excess_intent.transaction_id

        conflict_page_af =
          open_commercial_case(
            fixture.actor,
            "finance",
            source.purchase_id,
            inspect_grant,
            180,
            "af"
          )

        conflict_body_af = html_response(conflict_page_af, 200)
        assert conflict_body_af =~ "Konsekwentheid van bykomende terugbetalingsbewys"
        assert conflict_body_af =~ "Botsende verskaffer-terugbetalingsbewys"
        refute conflict_body_af =~ excess_provider_refund_id
        refute conflict_body_af =~ excess_intent.reference
        refute conflict_body_af =~ excess_intent.transaction_id

        excess_payment = Ash.get!(VerifiedPayment, excess_id, authorize?: false)

        excess_receipt =
          Ash.get!(HostedPaymentReceipt, excess_payment.provider_receipt_id, authorize?: false)

        primary_event = Jason.encode!(paystack_dispute_event(source, "25914", "pending", nil))

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(primary_event, [
                   sign_paystack_fixture(primary_event)
                 ])

        excess_event = %{
          "event" => "charge.dispute.create",
          "data" => %{
            "id" => "25915",
            "domain" => "test",
            "status" => "pending",
            "resolution" => nil,
            "refund_amount" => excess_receipt.amount_minor,
            "currency" => excess_receipt.currency,
            "transaction" => %{
              "id" => excess_payment.provider_transaction_id,
              "domain" => "test",
              "reference" => excess_receipt.reference,
              "amount" => excess_receipt.amount_minor,
              "currency" => excess_receipt.currency
            }
          }
        }

        excess_event_raw = Jason.encode!(excess_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(excess_event_raw, [
                   sign_paystack_fixture(excess_event_raw)
                 ])

        assert %{state: :contested} = dispute_case(primary.id, "25914")
        assert %{state: :contested} = dispute_case(excess_id, "25915")

        assert {:ok, separated_disputes} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert separated_disputes.dispute_statuses == [:contested]
        assert separated_disputes.additional_dispute_statuses == [:contested]

        contradictory_excess_event =
          put_in(excess_event, ["data", "status"], "resolved")
          |> put_in(["data", "resolution"], "declined")

        contradictory_excess_raw = Jason.encode!(contradictory_excess_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_excess_raw,
                   [sign_paystack_fixture(contradictory_excess_raw)]
                 )

        assert %{state: :conflict} = dispute_case(excess_id, "25915")

        assert {:ok, separated_conflict} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert separated_conflict.dispute_statuses == [:contested]
        assert separated_conflict.additional_dispute_statuses == [:unresolved]

        conflict = bound_excess_receipt(source, binding, large_provider_id(), 2)

        assert {:ok, :collection_identity_unresolved} =
                 Commerce.paystack_excess_reconciliation(excess_id)

        assert {:ok, :quarantined} = Commerce.apply_paystack_excess_evidence(conflict.id)

        assert {:ok, :collection_identity_unresolved} =
                 Commerce.paystack_excess_reconciliation(excess_id)

        assert {:ok, unresolved_projection} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert unresolved_projection.additional_collection_amount_minor == source.amount_minor
        assert unresolved_projection.additional_collection_evidence_status == :unresolved

        projection_text = inspect(unresolved_projection)

        for hidden <- [transaction, receipt.id, receipt.reference, receipt.transaction_id] do
          refute projection_text =~ hidden
        end
      end)
    end)
  end

  test "purchase correction aggregates mixed refund rows beyond the projection limit" do
    P813HoldFixture.with_fixture(fn _fixture ->
      NewYou.Commerce.PaidFixtureBundle.with_paid_bundle(fn paid ->
        purchase = Ash.get!(Purchase, paid.accepted.purchase_id, authorize?: false)

        assert {:ok, %{status: :none, outstanding_minor: 0}} =
                 FixtureRefunds.purchase_correction(purchase.id)

        processed = bounded_projection_refund(paid, 100, false)
        receipt = bounded_projection_settlement(processed)

        assert {:ok, _processed} =
                 Ash.update(
                   processed,
                   %{processed_receipt_id: receipt.id, processed_at: DateTime.utc_now()},
                   action: :satisfy_commercial_fixture,
                   authorize?: false
                 )

        assert {:ok, %{status: :processed, outstanding_minor: 0}} =
                 FixtureRefunds.purchase_correction(purchase.id)

        first_owed = bounded_projection_refund(paid, 100, false)

        assert {:ok, %{status: :owed, outstanding_minor: 100}} =
                 FixtureRefunds.purchase_correction(purchase.id)

        for _ <- 1..24, do: bounded_projection_refund(paid, 100, false)

        assert {:ok, %{status: :owed, outstanding_minor: 2_500}} =
                 FixtureRefunds.purchase_correction(purchase.id)

        claimed = bounded_projection_refund(paid, 100, true)

        assert {:ok, reserved} = Ash.update(claimed, %{}, action: :reserve, authorize?: false)

        assert {:ok, _claimed} =
                 Ash.update(
                   reserved,
                   %{
                     claim_id: Ash.UUID.generate(),
                     verify_after: DateTime.add(DateTime.utc_now(), 30)
                   },
                   action: :claim,
                   authorize?: false
                 )

        # 27 rows are now present: one processed, 25 owed, and one claimed.
        assert {:ok, %{status: :unresolved, outstanding_minor: 2_600}} =
                 FixtureRefunds.purchase_correction(purchase.id)

        assert first_owed.state == :owed
      end)
    end)
  end

  test "Finance correlates one disputed Plan without exposing provider identifiers" do
    with_operator_entry(fn ->
      with_dispute_fixture_key(fn fixture ->
        %{source: source, payment: payment, receipt: receipt} = commerce_qualified_plan()
        grant = operator_inspection_grant(fixture, source, fixture.actor)

        assert :ok =
                 NewYou.Privacy.allow_fixture_commercial_case(source.payer_id, source.purchase_id)

        open = fn offset ->
          fixture.actor
          |> open_commercial_case("finance", source.purchase_id, grant, offset)
          |> html_response(200)
        end

        refute open.(0) =~ "case-dispute-match"

        ingest = fn id ->
          raw = Jason.encode!(paystack_dispute_event(source, id, "pending", nil))

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])
        end

        ingest.("342001000000000001")
        purchase = Ash.get!(Purchase, source.purchase_id, authorize?: false)
        assert {:ok, terms} = OfferAdmission.accepted_terms(purchase)
        dispute = dispute_case(payment.id, "342001000000000001")
        before_read = commercial_disclosure_count(source.purchase_id)
        body = open.(60)

        fingerprint = fn id, transaction ->
          :crypto.hash(:sha256, "#{id}:#{transaction}:#{receipt.reference}")
          |> Base.encode16(case: :lower)
        end

        assert body =~ fingerprint.("342001000000000001", receipt.transaction_id)
        refute body =~ fingerprint.("342001000000000002", receipt.transaction_id)
        refute body =~ fingerprint.("342001000000000001", "999")

        for value <- [
              purchase.price_version,
              terms.disclosure_id,
              DateTime.to_iso8601(purchase.accepted_at),
              DateTime.to_iso8601(payment.verified_at),
              DateTime.to_iso8601(dispute.inserted_at),
              "Plan delivery unverified",
              "Held",
              "Suspended"
            ] do
          assert body =~ value
        end

        for value <- ["342001000000000001", receipt.transaction_id, receipt.reference, payment.id] do
          refute body =~ value
        end

        assert commercial_disclosure_count(source.purchase_id) == before_read + 1

        assert [
                 %{actor_id: actor, grant_id: ^grant, commercial_context: %{"view" => "finance"}}
                 | _
               ] =
                 NewYou.Audit.EvidenceObligation
                 |> Ash.Query.filter(
                   case_id == ^source.purchase_id and
                     evidence_type == :fixture_commercial_case_disclosed
                 )
                 |> Ash.Query.sort(source_occurred_at: :desc)
                 |> Ash.read!(authorize?: false)

        assert actor == fixture.actor.id

        ingest.("342001000000000002")
        ambiguous = open.(120)
        refute ambiguous =~ "case-dispute-match"
        assert ambiguous =~ "Dispute match unresolved"
      end)
    end)
  end

  test "commercial decision snapshots preserve complete rows and counts independent of order" do
    first = %FixtureCommercialDecision{id: "fixture-decision-one", amount_minor: 100}
    second = %FixtureCommercialDecision{id: "fixture-decision-two", amount_minor: 200}
    separate = %FixtureCommercialDecision{id: "fixture-decision-three", amount_minor: 300}
    changed = %{first | amount_minor: 101}

    original = commercial_decision_multiset([first, second, first])
    same_rows? = commercial_decision_multiset([second, first, first]) == original
    changed_value? = commercial_decision_multiset([changed, second, first]) != original
    duplicate_added? = commercial_decision_multiset([first, second, first, first]) != original
    duplicate_removed? = commercial_decision_multiset([first, second]) != original
    separate_added? = commercial_decision_multiset([first, second, first, separate]) != original
    separate_removed? = commercial_decision_multiset([first, first]) != original

    assert same_rows?
    assert changed_value?
    assert duplicate_added?
    assert duplicate_removed?
    assert separate_added?
    assert separate_removed?
  end

  test "provider-backed Finance and Support routes stay read-only in English and Afrikaans" do
    with_operator_entry(fn ->
      with_dispute_fixture_key(fn fixture ->
        %{source: source, payment: payment, receipt: receipt, payer: payer, recipient: recipient} =
          commerce_qualified_plan(deliver_consequence?: false)

        pending_dispute = paystack_dispute_event(source, "25916", "pending", nil)
        pending_dispute_raw = Jason.encode!(pending_dispute)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   pending_dispute_raw,
                   [sign_paystack_fixture(pending_dispute_raw)]
                 )

        {_maker, _checker, _propose, _check, _apply, finance_grant} =
          correction_grants(fixture, source)

        finance_before = commercial_business_snapshot(source.purchase_id, payment.id)
        finance_disclosures_before = commercial_disclosure_count(source.purchase_id)

        finance_en =
          open_commercial_case(fixture.actor, "finance", source.purchase_id, finance_grant, 0)

        assert_snapshot_same(source.purchase_id, payment.id, finance_before)
        assert commercial_disclosure_count(source.purchase_id) == finance_disclosures_before + 1

        finance_en_body = html_response(finance_en, 200)
        assert finance_en_body =~ "Provider-backed case. This view is read-only."
        assert finance_en_body =~ "Finance view"
        assert finance_en_body =~ "Stored entitlement state"
        assert finance_en_body =~ "Effective access"
        assert finance_en_body =~ "Qualified primary collection"
        refute finance_en_body =~ "case-propose"
        refute finance_en_body =~ "case-approve-"
        refute finance_en_body =~ "case-apply-"
        refute finance_en_body =~ "case-reconcile-"
        refute finance_en_body =~ "case-close-"
        assert get_resp_header(finance_en, "cache-control") == ["no-store"]
        assert get_resp_header(finance_en, "referrer-policy") == ["no-referrer"]

        for private_value <- [
              payment.id,
              receipt.id,
              receipt.reference,
              receipt.transaction_id,
              "25903",
              "voelgoedwinkel",
              payer.account_id,
              recipient.account_id,
              fixture.actor.password,
              NimbleTOTP.verification_code(fixture.actor.secret, time: 1_800_000_000)
            ] do
          refute finance_en_body =~ private_value
        end

        finance_af =
          open_commercial_case(
            fixture.actor,
            "finance",
            source.purchase_id,
            finance_grant,
            60,
            "af"
          )

        finance_af_body = html_response(finance_af, 200)
        assert finance_af_body =~ "Finansiesiening"
        assert finance_af_body =~ "Planlewering ongeverifieer"
        assert finance_af_body =~ "slegs-lees"
        assert get_resp_header(finance_af, "cache-control") == ["no-store"]
        assert get_resp_header(finance_af, "referrer-policy") == ["no-referrer"]

        support_access = operator_support_access(fixture, source)
        support_issuer = support_access.issuer
        support_approval = support_access.approval
        support_actor = support_access.actor
        support_grant = support_access.grant

        support_before = commercial_business_snapshot(source.purchase_id, payment.id)
        support_disclosures_before = commercial_disclosure_count(source.purchase_id)

        support =
          open_commercial_case(
            support_actor,
            "support",
            source.purchase_id,
            support_grant.id,
            120
          )

        assert_snapshot_same(source.purchase_id, payment.id, support_before)
        assert commercial_disclosure_count(source.purchase_id) == support_disclosures_before + 1

        support_body = html_response(support, 200)
        assert support_body =~ "Support view"
        assert support_body =~ "Provider-backed case. This view is read-only."

        for hidden <- [
              "Accepted allocation",
              "case-dispute-match",
              "Accepted disclosure reference",
              "Payment verified (UTC)",
              "Qualified primary collection",
              "Additional collection evidence",
              "case-propose",
              "case-approve-",
              "case-apply-",
              "case-reconcile-",
              "case-close-",
              receipt.id,
              receipt.reference,
              receipt.transaction_id,
              payer.account_id,
              recipient.account_id,
              fixture.actor.password,
              fixture.actor.secret,
              NimbleTOTP.verification_code(fixture.actor.secret, time: 1_800_000_000)
            ] do
          refute support_body =~ hidden
        end

        support_af =
          open_commercial_case(
            support_actor,
            "support",
            source.purchase_id,
            support_grant.id,
            150,
            "af"
          )

        support_af_body = html_response(support_af, 200)
        assert support_af_body =~ "Ondersteuningsiening"
        assert support_af_body =~ "slegs-lees"
        assert get_resp_header(support_af, "cache-control") == ["no-store"]
        assert get_resp_header(support_af, "referrer-policy") == ["no-referrer"]

        wrong_scope =
          open_commercial_case(
            support_actor,
            "finance",
            source.purchase_id,
            support_grant.id,
            155
          )

        assert wrong_scope.status == 403

        for hidden <- [
              "Aanvaarde toewysing",
              "Gekwalifiseerde primêre invordering",
              "Bykomende invorderingsbewys",
              "case-propose",
              "case-approve-",
              "case-apply-",
              "case-reconcile-",
              "case-close-",
              payment.id,
              receipt.id,
              receipt.reference,
              receipt.transaction_id,
              "25903",
              "voelgoedwinkel",
              payer.account_id,
              recipient.account_id,
              fixture.actor.password,
              fixture.actor.secret,
              NimbleTOTP.verification_code(fixture.actor.secret, time: 1_800_000_000)
            ] do
          refute support_af_body =~ hidden
        end

        assert {:ok, %{state: :revoked}} =
                 NewYou.Identity.revoke_fixture_commercial_grant(
                   support_issuer.credentials,
                   support_approval.id,
                   support_grant.id
                 )

        revoked_grant =
          open_commercial_case(
            support_actor,
            "support",
            source.purchase_id,
            support_grant.id,
            165
          )

        assert revoked_grant.status == 403

        assert :ok =
                 NewYou.Privacy.withdraw_fixture_commercial_case(
                   source.payer_id,
                   source.purchase_id
                 )

        withdrawn_purpose =
          open_commercial_case(
            fixture.actor,
            "finance",
            source.purchase_id,
            finance_grant,
            240
          )

        assert withdrawn_purpose.status == 403
      end)
    end)
  end

  test "a stale pre-qualification local case page cannot mutate after Paystack qualification" do
    with_operator_entry(fn ->
      P813HoldFixture.with_fixture(fn fixture ->
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan, %{amount_minor: 39_900, plan_list_minor: 39_900})
        authority = parties(payer, recipient)

        assert {:ok, accepted} =
                 OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

        stale_source = %{
          purchase_id: accepted.purchase_id,
          payer_id: payer.account_id,
          payment_id: nil,
          amount_minor: accepted.terms.components.plan.amount_minor
        }

        {maker, _checker, propose_grant, _check, _apply, inspect_grant} =
          correction_grants(fixture, stale_source)

        stale_page =
          open_commercial_case(
            fixture.actor,
            "finance",
            accepted.purchase_id,
            inspect_grant,
            0
          )

        stale_body = html_response(stale_page, 200)
        assert stale_body =~ "This case is read-only."
        stale_state = commercial_state_from_page(stale_body)
        assert is_nil(stale_state["payment"])

        {_, reference} =
          provider_plan_checkout(payer, recipient,
            initialize?: true,
            accepted: accepted
          )

        transaction_id = large_provider_id()
        receipt = paystack_verify_receipt(paystack_verify(reference, transaction_id), reference)
        assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

        assert %{state: :qualified, classification: :applied} =
                 Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

        assert [payment] =
                 VerifiedPayment
                 |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                 |> Ash.read!(authorize?: false)

        assert is_binary(payment.provider_receipt_id)
        assert is_nil(payment.fixture_receipt_id)

        assert {:ok, qualified_projection} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   accepted.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert qualified_projection.operator_provider_backed?
        refute qualified_projection.operator_mutation_allowed?

        before = commercial_business_snapshot(accepted.purchase_id, payment.id)
        operation_id = Ash.UUID.generate()

        stale_request_state =
          stale_state
          |> Map.put("source", "local_fixture")
          |> operation_state(operation_id)

        response =
          browser_submit(fixture.actor, %{
            "intent" => "propose",
            "state" => stale_request_state,
            "grant_id" => propose_grant,
            "component" => "plan"
          })

        assert html_response(response, 409) =~ "Action not completed."
        assert_snapshot_same(accepted.purchase_id, payment.id, before)
        assert commercial_decision_ids(accepted.purchase_id) == []

        assert [%{case_id: case_id, commercial_context: context, outcome: :denied}] =
                 commercial_privileged_denials(fixture.actor.id)

        assert case_id == accepted.purchase_id
        assert context["operation"] == "propose"
        assert context["attempted_grant_id"] == propose_grant
      end)
    end)
  end

  test "provider-backed browser POSTs deny every mutation before lifecycle side effects" do
    with_operator_entry(fn ->
      with_dispute_fixture_key(fn fixture ->
        %{source: source, payment: payment, payer: payer} = commerce_qualified_plan()

        {maker, checker, propose_grant, check_grant, apply_grant, inspect_grant} =
          correction_grants(fixture, source)

        checker_inspect_grant = operator_inspection_grant(fixture, source, fixture.reviewer)

        maker_page =
          open_commercial_case(fixture.actor, "finance", source.purchase_id, inspect_grant, 0)

        assert html_response(maker_page, 200) =~ "Provider-backed case. This view is read-only."
        maker_base = commercial_state_from_page(html_response(maker_page, 200))

        checker_page =
          open_commercial_case(
            fixture.reviewer,
            "finance",
            source.purchase_id,
            checker_inspect_grant,
            60
          )

        checker_base = commercial_state_from_page(html_response(checker_page, 200))

        replay_operation = Ash.UUID.generate()

        replay_decision =
          owner_propose_correction(source, maker, propose_grant, replay_operation)

        proposed = owner_propose_correction(source, maker, propose_grant)
        expired = owner_propose_correction(source, maker, propose_grant)

        assert {:ok, %{state: :approved}} =
                 Commerce.review_fixture_commercial_correction(
                   checker,
                   check_grant,
                   expired,
                   :approve
                 )

        expires_at = Ash.get!(FixtureCommercialDecision, expired, authorize?: false).expires_at

        applied = owner_propose_correction(source, maker, propose_grant)

        assert {:ok, %{state: :approved}} =
                 Commerce.review_fixture_commercial_correction(
                   checker,
                   check_grant,
                   applied,
                   :approve
                 )

        invalidated = owner_propose_correction(source, maker, propose_grant)

        assert {:ok, %{state: :approved}} =
                 Commerce.review_fixture_commercial_correction(
                   checker,
                   check_grant,
                   invalidated,
                   :approve
                 )

        assert {:ok, %{refund_id: refund_id}} =
                 Commerce.apply_fixture_commercial_correction(maker, apply_grant, applied)

        refund = Ash.get!(FixtureRefund, refund_id, authorize?: false)
        assert refund.state == :owed

        assert {:ok, intent} =
                 PaystackRefundDispatch.reserve_approved(
                   payer.credentials,
                   payment.id,
                   :plan
                 )

        refund_tag =
          with_partial_refund_receiver([intent], fn listener, tag ->
            assert {:ok, %{state: :unresolved}} =
                     PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

            assert {:ok, %{status: :processed}} = recover(intent.id, listener)
            assert_partial_refund_exchanges(tag, source, [intent])
            tag
          end)

        assert :ok = Commerce.deliver_fixture_refund(refund.id)

        assert %{state: :processed, acknowledged_at: %DateTime{}} =
                 Ash.get!(FixtureRefund, refund_id, authorize?: false)

        {reconcile_grant, close_grant} = operator_followup_grants(fixture, source)
        before_browser_actions = commercial_business_snapshot(source.purchase_id, payment.id)

        # The request carries a local source claim, but the owner requalifies
        # it from current Purchase, payment and dispatch facts.
        new_operation = Ash.UUID.generate()

        for operation_id <- [new_operation, replay_operation] do
          base =
            if operation_id == new_operation,
              do: Map.put(maker_base, "source", "local_fixture"),
              else: maker_base

          response =
            browser_submit(fixture.actor, %{
              "intent" => "propose",
              "state" => operation_state(base, operation_id),
              "grant_id" => propose_grant,
              "component" => "plan"
            })

          assert html_response(response, 409) =~ "Action not completed."
        end

        assert Enum.sort(commercial_decision_ids(source.purchase_id)) ==
                 Enum.sort([replay_decision, proposed, expired, applied, invalidated])

        for {member, base, intent, grant_id} <- [
              {fixture.reviewer, checker_base, "approve", check_grant},
              {fixture.reviewer, checker_base, "reject", check_grant},
              {fixture.actor, maker_base, "withdraw", propose_grant}
            ] do
          response =
            browser_submit(member, %{
              "intent" => intent,
              "state" => decision_state(base, proposed),
              "grant_id" => grant_id
            })

          assert html_response(response, 409) =~ "Action not completed."

          assert %{state: :proposed} =
                   Ash.get!(FixtureCommercialDecision, proposed, authorize?: false)
        end

        Process.put(@commercial_case_clock, DateTime.add(expires_at, 1, :second))

        expired_apply =
          browser_submit(fixture.actor, %{
            "intent" => "apply",
            "state" => decision_state(maker_base, expired),
            "grant_id" => apply_grant
          })

        Process.delete(@commercial_case_clock)
        assert html_response(expired_apply, 409) =~ "Action not completed."

        assert %{state: :approved, refund_id: nil} =
                 Ash.get!(FixtureCommercialDecision, expired, authorize?: false)

        reconciled_evidence_before =
          commercial_decision_evidence(
            source.purchase_id,
            :fixture_commercial_correction_reconciled
          )

        reconcile =
          browser_submit(fixture.actor, %{
            "intent" => "reconcile",
            "state" => decision_state(maker_base, applied),
            "grant_id" => reconcile_grant
          })

        assert html_response(reconcile, 409) =~ "Action not completed."

        assert commercial_decision_evidence(
                 source.purchase_id,
                 :fixture_commercial_correction_reconciled
               ) == reconciled_evidence_before

        close =
          browser_submit(fixture.actor, %{
            "intent" => "close",
            "state" => decision_state(maker_base, applied),
            "grant_id" => close_grant
          })

        assert html_response(close, 409) =~ "Action not completed."

        assert %{state: :applied, closed_at: nil, refund_id: ^refund_id} =
                 Ash.get!(FixtureCommercialDecision, applied, authorize?: false)

        revoker = P813HoldFixture.factor_member()

        approval =
          Grants.approve(
            source.purchase_id,
            source.payer_id,
            revoker,
            fixture.approver,
            :approve_finance_commercial_grant
          )

        Grants.step_up!(revoker)

        assert {:ok, %{state: :revoked}} =
                 NewYou.Identity.revoke_fixture_commercial_grant(
                   revoker.credentials,
                   approval.id,
                   check_grant
                 )

        invalidation_evidence_before =
          commercial_decision_evidence(
            source.purchase_id,
            :fixture_commercial_correction_invalidated
          )

        invalidated_apply =
          browser_submit(fixture.actor, %{
            "intent" => "apply",
            "state" => decision_state(maker_base, invalidated),
            "grant_id" => apply_grant
          })

        assert html_response(invalidated_apply, 409) =~ "Action not completed."

        assert %{state: :approved, refund_id: nil} =
                 Ash.get!(FixtureCommercialDecision, invalidated, authorize?: false)

        assert commercial_decision_evidence(
                 source.purchase_id,
                 :fixture_commercial_correction_invalidated
               ) == invalidation_evidence_before

        NewYou.Commerce.PaidFixtureBundle.with_paid_bundle(fn local_paid ->
          local_source = %{
            purchase_id: local_paid.accepted.purchase_id,
            payer_id: local_paid.payer.account_id,
            payment_id: local_paid.payment.id,
            amount_minor: local_paid.accepted.terms.components.plan.amount_minor
          }

          {local_maker, _local_checker, local_propose, local_check, _local_apply, _local_inspect} =
            correction_grants(fixture, local_source)

          local_inspect = operator_inspection_grant(fixture, local_source, fixture.reviewer)
          local_positive = owner_propose_correction(local_source, local_maker, local_propose)

          local_checker_page =
            open_commercial_case(
              fixture.reviewer,
              "finance",
              local_source.purchase_id,
              local_inspect,
              300
            )

          local_checker_base = commercial_state_from_page(html_response(local_checker_page, 200))

          positive_control =
            browser_submit(fixture.reviewer, %{
              "intent" => "approve",
              "state" => decision_state(local_checker_base, local_positive),
              "grant_id" => local_check
            })

          assert html_response(positive_control, 200) =~ "Approval recorded."

          local_cross_case = owner_propose_correction(local_source, local_maker, local_propose)

          local_snapshot =
            commercial_business_snapshot(local_source.purchase_id, local_paid.payment.id)

          cross_case_state =
            local_checker_base
            |> Map.put("case", source.purchase_id)
            |> decision_state(local_cross_case)

          cross_case_response =
            browser_submit(fixture.reviewer, %{
              "intent" => "approve",
              "state" => cross_case_state,
              "grant_id" => local_check
            })

          assert html_response(cross_case_response, 409) =~ "Action not completed."

          assert %{state: :proposed} =
                   Ash.get!(FixtureCommercialDecision, local_cross_case, authorize?: false)

          assert_snapshot_same(local_source.purchase_id, local_paid.payment.id, local_snapshot)

          assert [%{commercial_context: context, outcome: :denied}] =
                   NewYou.Audit.EvidenceObligation
                   |> Ash.Query.filter(
                     actor_id == ^fixture.reviewer.id and
                       evidence_type == :fixture_commercial_privileged_denied and
                       commercial_context["attempted_decision_id"] == ^local_cross_case and
                       commercial_context["operation"] == "approve"
                   )
                   |> Ash.read!(authorize?: false)

          assert context["attempted_grant_id"] == local_check
        end)

        assert_snapshot_same(source.purchase_id, payment.id, before_browser_actions)

        refute_received {^refund_tag, "POST", "/refund", _, _}
        refute_received {^refund_tag, "GET", "/refund", _, _}

        maker_denials = commercial_privileged_denials(fixture.actor.id)
        reviewer_denials = commercial_privileged_denials(fixture.reviewer.id)

        assert Enum.frequencies_by(maker_denials, & &1.commercial_context["operation"]) == %{
                 "apply" => 2,
                 "close" => 1,
                 "propose" => 2,
                 "reconcile" => 1,
                 "withdraw" => 1
               }

        assert Enum.frequencies_by(reviewer_denials, & &1.commercial_context["operation"]) == %{
                 "approve" => 2,
                 "reject" => 1
               }

        assert Enum.all?(maker_denials ++ reviewer_denials, &(&1.outcome == :denied))

        assert {:error, :commercial_correction_unavailable} =
                 Commerce.fixture_operator_commercial_case_action(
                   maker,
                   propose_grant,
                   nil,
                   :approve,
                   %{decision_id: replay_decision}
                 )
      end)
    end)
  end

  # WELL-262: these sources come from Commerce checkout, qualification and Plan
  # delivery rather than direct construction. The Verify body mirrors only the
  # sanitized shape and R399 card values of the WELL-194 genuine TEST collection
  # (Plane f30c3ce2). Every identifier and every dispute event here is synthetic,
  # and receipts are persisted at the receipt boundary, not through signed HTTP.
  test "a Commerce-qualified Paystack payment is restored by a won dispute" do
    with_dispute_fixture_key(fn ->
      %{source: source, payment: payment, recipient: recipient} = commerce_qualified_plan()

      open_raw = Jason.encode!(paystack_dispute_event(source, "25901", "pending", nil))

      assert [:ok, :ok] =
               contend(fn ->
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(open_raw, [
                   sign_paystack_fixture(open_raw)
                 ])
               end)

      won = dispute_case(source.payment_id, "25901")
      assert %{state: :contested, payment_id: won_payment} = won
      assert won_payment == payment.id
      assert :ok = Commerce.deliver_paystack_dispute(won.id)
      assert_source_right(source, :suspended)
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      remind_raw =
        Jason.encode!(paystack_dispute_event(source, "25901", "awaiting-merchant-feedback", nil))

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(remind_raw, [
                 sign_paystack_fixture(remind_raw)
               ])

      assert_source_right(source, :suspended)
      qualify_paystack_dispute(won.id, :restored)
      assert :ok = Commerce.deliver_paystack_dispute(won.id)
      assert :ok = Commerce.deliver_paystack_dispute(won.id)
      assert %{state: :restored} = Ash.get!(PaystackDisputeCase, won.id, authorize?: false)
      assert_source_right(source, :held_unconsumed)
      assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)

      receipts =
        PaystackDisputeReceipt
        |> Ash.Query.filter(payment_id == ^payment.id)
        |> Ash.read!(authorize?: false)

      assert Enum.all?(receipts, &(&1.transaction_id == source.transaction_id))

      assert 1 ==
               Enum.count(
                 receipts,
                 &(&1.dispute_id == "25901" and &1.source == :webhook and
                     &1.provider_status == "pending")
               )

      assert_single_plan_payment(source, payment)
    end)
  end

  test "a Commerce-qualified Paystack payment ends on a lost dispute and stale success replays" do
    with_dispute_fixture_key(fn ->
      %{
        source: source,
        payment: payment,
        recipient: recipient,
        receipt: receipt,
        verify: verify
      } = commerce_qualified_plan()

      %{id: consequence_id} = assert_single_plan_payment(source, payment)

      lost_raw =
        Jason.encode!(%{
          "event" => "charge.dispute.resolve",
          "data" =>
            paystack_dispute_event(source, "25902", "resolved", "merchant-accepted")["data"]
        })

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(lost_raw, [
                 sign_paystack_fixture(lost_raw)
               ])

      lost = dispute_case(source.payment_id, "25902")
      assert lost.payment_id == payment.id
      qualify_paystack_dispute(lost.id, :lost)
      assert :ok = Commerce.deliver_paystack_dispute(lost.id)
      assert :ok = Commerce.deliver_paystack_dispute(lost.id)
      assert %{state: :lost} = Ash.get!(PaystackDisputeCase, lost.id, authorize?: false)
      assert_source_right(source, :ended)
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      # Same provider source and transaction, newly observed after finality.
      stale =
        paystack_verify_receipt(
          Map.put(verify, "paid_at", "2026-12-05T09:20:15.000Z"),
          verify["reference"]
        )

      assert stale.id != receipt.id and stale.transaction_id == source.transaction_id
      assert stale.integration == :voelgoedwinkel
      assert :ok = Commerce.apply_hosted_payment_evidence(stale.id)
      assert :ok = Commerce.apply_hosted_payment_evidence(stale.id)

      assert %{state: :qualified, classification: :replayed} =
               Ash.get!(HostedPaymentReceipt, stale.id, authorize?: false)

      assert Ash.get!(VerifiedPayment, payment.id, authorize?: false) == payment
      assert %{id: ^consequence_id} = assert_single_plan_payment(source, payment)
      assert {:ok, []} = Commerce.open_plan_payment_consequences(source.purchase_id)
      assert %{state: :lost} = Ash.get!(PaystackDisputeCase, lost.id, authorize?: false)
      assert_source_right(source, :ended)
      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

      assert ["25902"] ==
               PaystackDisputeCase
               |> Ash.Query.filter(payment_id == ^payment.id)
               |> Ash.read!(authorize?: false)
               |> Enum.map(& &1.dispute_id)
    end)
  end

  test "Paystack TEST receipts qualify only against the exact claimed dispatch" do
    with_dispute_fixture_key(fn ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:plan, %{amount_minor: 39_900, plan_list_minor: 39_900})

      {unclaimed, unclaimed_reference} =
        provider_plan_checkout(payer, recipient, initialize?: false)

      assert %{claim_id: nil} =
               Ash.get!(HostedDispatch, unclaimed.attempt_id, authorize?: false)

      unclaimed_receipt =
        paystack_verify_receipt(
          paystack_verify(unclaimed_reference, large_provider_id()),
          unclaimed_reference
        )

      assert_source_mismatch(unclaimed_receipt, unclaimed)

      {accepted, reference} = provider_plan_checkout(payer, recipient, initialize?: true)
      transaction_id = large_provider_id()
      verify = paystack_verify(reference, transaction_id)
      other_reference = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

      for {label, data, requested, attrs} <- [
            {:amount, Map.merge(verify, %{"amount" => 39_800, "requested_amount" => 39_800}),
             reference, %{}},
            {:currency, verify, reference, %{currency: "USD"}},
            {:requested_reference, verify, other_reference, %{}},
            {:unknown_reference, Map.put(verify, "reference", other_reference), other_reference,
             %{}},
            {:foreign_integration, verify, reference, %{integration: :local_fixture}},
            {:provider_excess, verify, nil, %{source: :webhook, outcome: :excess}}
          ] do
        receipt =
          paystack_verify_receipt(
            Map.put(data, "mismatch", Atom.to_string(label)),
            requested,
            attrs
          )

        assert_source_mismatch(receipt, accepted)
      end

      receipt = paystack_verify_receipt(verify, reference)
      assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

      assert %{state: :qualified, classification: :applied} =
               Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

      assert [%{provider_receipt_id: receipt_id, provider_transaction_id: ^transaction_id}] =
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
               |> Ash.read!(authorize?: false)

      assert receipt_id == receipt.id

      assert [] ==
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^unclaimed.purchase_id)
               |> Ash.read!(authorize?: false)
    end)
  end

  defp with_dispute_fixture_key(fun) do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        if is_function(fun, 1), do: fun.(fixture), else: fun.()
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  defp with_operator_entry(fun) do
    previous = Application.get_env(:new_you, :fp001_development_entry)
    Application.put_env(:new_you, :fp001_development_entry, true)

    try do
      fun.()
    after
      case previous do
        nil -> Application.delete_env(:new_you, :fp001_development_entry)
        value -> Application.put_env(:new_you, :fp001_development_entry, value)
      end
    end
  end

  defp open_commercial_case(member, view, case_id, grant_id, offset, locale \\ "en") do
    timestamp = 1_800_000_000 + offset
    Process.put(PrivilegedAccessSeam, timestamp)

    browser_submit(
      member,
      %{
        "intent" => "open",
        "view" => view,
        "case_id" => case_id,
        "grant_id" => grant_id,
        "password" => member.password,
        "code" => NimbleTOTP.verification_code(member.secret, time: timestamp)
      },
      locale
    )
  end

  defp browser_submit(member, params, locale \\ "en") do
    _ = Plug.CSRFProtection.get_csrf_token()
    csrf_state = Plug.CSRFProtection.dump_state()

    conn =
      build_conn()
      |> put_private(:plug_skip_csrf_protection, false)
      |> Plug.Test.init_test_session(%{
        "_csrf_token" => csrf_state,
        identity_session_id: member.credentials.session_id,
        identity_token: member.credentials.token
      })

    path = if locale == "af", do: @commercial_case_af, else: @commercial_case_en
    post(conn, path, Map.put(params, "_csrf_token", Plug.CSRFProtection.get_csrf_token()))
  end

  defp commercial_state_from_page(body) do
    [_, token] =
      Regex.run(~r/<form[^>]*id="case-refresh"[^>]*>.*?name="state" value="([^"]+)"/s, body)

    {:ok, state} = Phoenix.Token.decrypt(@endpoint, @commercial_case_salt, token, max_age: 300)
    state
  end

  defp operation_state(state, operation_id) do
    state
    |> Map.put("operation", operation_id)
    |> then(&Phoenix.Token.encrypt(@endpoint, @commercial_case_salt, &1))
  end

  defp decision_state(state, decision_id) do
    state
    |> Map.put("decision", decision_id)
    |> then(&Phoenix.Token.encrypt(@endpoint, @commercial_case_salt, &1))
  end

  defp owner_propose_correction(
         source,
         credentials,
         grant_id,
         operation_id \\ Ash.UUID.generate()
       ) do
    assert {:ok, %{id: id}} =
             Commerce.propose_fixture_commercial_correction(credentials, grant_id, %{
               purchase_id: source.purchase_id,
               payment_id: source.payment_id,
               allocation: :plan,
               amount_minor: source.amount_minor,
               reason: :unused_component,
               operation_id: operation_id
             })

    id
  end

  defp operator_inspection_grant(fixture, source, subject) do
    issuer = P813HoldFixture.factor_member()

    approval =
      Grants.approve(
        source.purchase_id,
        source.payer_id,
        issuer,
        fixture.approver,
        :approve_finance_commercial_grant
      )

    Grants.step_up!(issuer)
    Grants.issue!(issuer, approval, subject, :finance_inspect).id
  end

  defp operator_support_access(fixture, source) do
    issuer = P813HoldFixture.factor_member()

    approval =
      Grants.approve(
        source.purchase_id,
        source.payer_id,
        issuer,
        fixture.approver,
        :approve_support_commercial_grant
      )

    Grants.step_up!(issuer)
    actor = P813HoldFixture.factor_member()
    grant = Grants.issue!(issuer, approval, actor, :support_commercial_read)

    %{
      issuer: issuer,
      approval: approval,
      actor: actor,
      grant: grant,
      credentials: Grants.step_up!(actor)
    }
  end

  defp operator_followup_grants(fixture, source) do
    issuer = P813HoldFixture.factor_member()

    approval =
      Grants.approve(
        source.purchase_id,
        source.payer_id,
        issuer,
        fixture.approver,
        :approve_finance_commercial_grant
      )

    Grants.step_up!(issuer)
    reconcile = Grants.issue!(issuer, approval, fixture.actor, :finance_reconcile)
    close = Grants.issue!(issuer, approval, fixture.actor, :finance_close)
    {reconcile.id, close.id}
  end

  defp commercial_decision_evidence(case_id, evidence_type) do
    NewYou.Audit.EvidenceObligation
    |> Ash.Query.filter(case_id == ^case_id and evidence_type == ^evidence_type)
    |> Ash.read!(authorize?: false)
  end

  defp commercial_decision_ids(case_id) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  defp assert_snapshot_same(case_id, payment_id, before) do
    unchanged? = commercial_business_snapshot(case_id, payment_id) == before
    assert unchanged?, "commercial business snapshot changed"
  end

  # Keep whole rows and their multiplicities; read order is not part of the snapshot.
  defp commercial_decision_multiset(rows), do: Enum.frequencies(rows)

  defp commercial_business_snapshot(case_id, payment_id) do
    purchase = Ash.get!(Purchase, case_id, authorize?: false)

    decisions =
      FixtureCommercialDecision
      |> Ash.Query.filter(purchase_id == ^case_id)
      |> Ash.read!(authorize?: false)
      |> commercial_decision_multiset()

    refunds =
      FixtureRefund
      |> Ash.Query.filter(purchase_id == ^case_id)
      |> Ash.read!(authorize?: false)

    rights =
      PlanRight
      |> Ash.Query.filter(purchase_id == ^case_id)
      |> Ash.read!(authorize?: false)

    consequences =
      NewYou.Commerce.PaymentConsequence
      |> Ash.Query.filter(payment_id == ^payment_id)
      |> Ash.read!(authorize?: false)

    refund_intents =
      PaystackRefundIntent
      |> Ash.Query.filter(payment_id == ^payment_id)
      |> Ash.read!(authorize?: false)

    intent_ids = Enum.map(refund_intents, & &1.id)

    provider_refunds =
      PaystackRefundReceipt
      |> Ash.Query.filter(intent_id in ^intent_ids)
      |> Ash.read!(authorize?: false)

    payments =
      VerifiedPayment
      |> Ash.Query.filter(purchase_id == ^case_id)
      |> Ash.read!(authorize?: false)

    receipt_ids =
      payments
      |> Enum.flat_map(&[&1.provider_receipt_id, &1.fixture_receipt_id])
      |> Enum.reject(&is_nil/1)

    receipts =
      HostedPaymentReceipt
      |> Ash.Query.filter(id in ^receipt_ids)
      |> Ash.read!(authorize?: false)

    dispatches =
      HostedDispatch
      |> Ash.Query.filter(attempt_id == ^purchase.attempt_id)
      |> Ash.read!(authorize?: false)

    disputes =
      PaystackDisputeCase
      |> Ash.Query.filter(payment_id == ^payment_id)
      |> Ash.read!(authorize?: false)

    dispute_receipts =
      PaystackDisputeReceipt
      |> Ash.Query.filter(payment_id == ^payment_id)
      |> Ash.read!(authorize?: false)

    %{
      purchase: purchase,
      dispatches: dispatches,
      decisions: decisions,
      refunds: refunds,
      rights: rights,
      consequences: consequences,
      payments: payments,
      receipts: receipts,
      refund_intents: refund_intents,
      provider_refunds: provider_refunds,
      disputes: disputes,
      dispute_receipts: dispute_receipts
    }
  end

  defp bounded_projection_refund(paid, amount_minor, dispatchable?) do
    transaction_id = large_provider_id()

    payment =
      Ash.create!(
        VerifiedPayment,
        %{
          purchase_id: paid.accepted.purchase_id,
          fixture_receipt_id: paid.payment.fixture_receipt_id,
          fixture_transaction_id: transaction_id
        },
        action: :record_excess,
        authorize?: false
      )

    purchase = Ash.get!(Purchase, paid.accepted.purchase_id, authorize?: false)

    Ash.create!(
      FixtureRefund,
      %{
        purchase_id: purchase.id,
        quote_id: purchase.quote_id,
        payment_id: payment.id,
        payer_id: purchase.payer_id,
        transaction_id: transaction_id,
        reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
        fingerprint: :crypto.strong_rand_bytes(32),
        amount_minor: amount_minor,
        currency: "ZAR",
        allocation: :excess,
        dispatchable?: dispatchable?
      },
      action: :establish,
      authorize?: false
    )
  end

  defp bounded_projection_settlement(refund) do
    Ash.create!(
      FixtureRefundReceipt,
      %{
        source: :commercial_fixture,
        digest: :crypto.strong_rand_bytes(32),
        reference: refund.reference,
        transaction_id: refund.transaction_id,
        amount_minor: refund.amount_minor,
        currency: refund.currency,
        outcome: :processed
      },
      action: :receive,
      authorize?: false
    )
  end

  defp commercial_disclosure_count(case_id) do
    NewYou.Audit.EvidenceObligation
    |> Ash.Query.filter(
      case_id == ^case_id and evidence_type == :fixture_commercial_case_disclosed
    )
    |> Ash.read!(authorize?: false)
    |> length()
  end

  defp commercial_privileged_denials(actor_id) do
    NewYou.Audit.EvidenceObligation
    |> Ash.Query.filter(
      actor_id == ^actor_id and evidence_type == :fixture_commercial_privileged_denied
    )
    |> Ash.read!(authorize?: false)
  end

  defp commerce_qualified_plan(opts \\ []) do
    payer = verified_party()
    recipient = verified_party()
    assert :ok = establish_clear_eligibility(recipient)
    publish!(:plan, %{amount_minor: 39_900, plan_list_minor: 39_900})
    {accepted, reference} = provider_plan_checkout(payer, recipient, initialize?: true)
    transaction_id = large_provider_id()
    verify = paystack_verify(reference, transaction_id)
    receipt = paystack_verify_receipt(verify, reference)

    assert %{state: :pending, outcome: :succeeded, transaction_id: ^transaction_id} = receipt
    assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)
    assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

    assert %{state: :qualified, classification: :applied} =
             Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

    assert [payment] =
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
             |> Ash.read!(authorize?: false)

    assert %{
             collection_kind: :primary,
             provider_receipt_id: receipt_id,
             provider_transaction_id: ^transaction_id,
             fixture_receipt_id: nil,
             fixture_transaction_id: nil
           } = payment

    assert receipt_id == receipt.id

    assert %{reference: ^reference, claim_id: claim} =
             Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    assert is_binary(claim)

    # Qualification established the delivery consequence; the owner action delivers it.
    assert {:ok, [consequence_id]} =
             Commerce.open_plan_payment_consequences(accepted.purchase_id)

    if Keyword.get(opts, :deliver_consequence?, true) do
      assert {:ok, %NewYou.Entitlements.PlanRight{payment_id: right_payment}} =
               Commerce.deliver_plan_payment_consequence(consequence_id)

      assert right_payment == payment.id
      assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
      assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)
    else
      assert %{fulfilled_at: nil} =
               Ash.get!(PaymentConsequence, consequence_id, authorize?: false)

      assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)
    end

    assert {:ok, source} = lookup(payer.credentials, payment.id, :plan)

    assert source == %{
             purchase_id: accepted.purchase_id,
             quote_id: Ash.get!(Purchase, accepted.purchase_id, authorize?: false).quote_id,
             payment_id: payment.id,
             payer_id: payer.account_id,
             recipient_id: recipient.account_id,
             transaction_id: transaction_id,
             allocation: :plan,
             amount_minor: 39_900,
             currency: "ZAR"
           }

    assert %{id: ^consequence_id} = assert_single_plan_payment(source, payment)

    %{
      source: source,
      payment: payment,
      receipt: receipt,
      verify: verify,
      consequence_id: consequence_id,
      payer: payer,
      recipient: recipient
    }
  end

  defp provider_plan_checkout(payer, recipient, options) do
    initialize? = Keyword.fetch!(options, :initialize?)

    accepted =
      Keyword.get_lazy(options, :accepted, fn ->
        authority = parties(payer, recipient)

        assert {:ok, accepted} =
                 OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

        accepted
      end)

    scope = %{
      provider: :paystack,
      integration: :voelgoedwinkel,
      environment: :test,
      channel: :card
    }

    reference =
      HostedCheckoutReceiver.with_bound_receiver(
        fn conn, payload ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: payload["reference"],
              access_code: "well262-checkout",
              authorization_url: "https://checkout.paystack.com/well262-checkout"
            }
          })
        end,
        fn listener, observed ->
          Application.put_env(:new_you, :paystack_test_checkout, %{
            attempt_id: accepted.attempt_id,
            restricted_key: "rk_test_local_well262",
            email: "checkout@example.com",
            capability_key: :crypto.strong_rand_bytes(32),
            listener: listener
          })

          try do
            assert {:ok, %{status: :prepared, reference: reference}} =
                     HostedCheckout.prepare(payer.credentials, accepted, scope)

            if initialize? do
              assert {:ok, %{status: :retained, reference: ^reference}} =
                       HostedCheckout.initialize(payer.credentials, accepted, scope)

              assert_receive {^observed, "POST", "/transaction/initialize", _,
                              %{"reference" => ^reference, "amount" => 39_900}}
            end

            refute_receive {^observed, _, _, _, _}
            reference
          after
            Application.delete_env(:new_you, :paystack_test_checkout)
          end
        end
      )

    {accepted, reference}
  end

  defp paystack_verify(reference, transaction_id) do
    %{
      "id" => String.to_integer(transaction_id),
      "reference" => reference,
      "amount" => 39_900,
      "requested_amount" => 39_900,
      "currency" => "ZAR",
      "status" => "success",
      "domain" => "test",
      "channel" => "card",
      "gateway_response_code" => "approved"
    }
  end

  defp paystack_verify_receipt(data, requested_reference, attrs \\ %{}) do
    data
    |> Commerce.PaystackPaymentObservation.normalize()
    |> Map.take([:reference, :transaction_id, :amount_minor, :currency, :outcome])
    |> Map.merge(%{
      source: :verify,
      requested_reference: requested_reference,
      integration: :voelgoedwinkel,
      digest: :crypto.hash(:sha256, Jason.encode!(data))
    })
    |> Map.merge(attrs)
    |> then(&Ash.create!(HostedPaymentReceipt, &1, action: :receive_evidence, authorize?: false))
  end

  defp assert_source_mismatch(receipt, accepted) do
    assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)

    assert %{state: :quarantined, classification: :source_mismatch} =
             Ash.get!(HostedPaymentReceipt, receipt.id, authorize?: false)

    assert [] ==
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
             |> Ash.read!(authorize?: false)

    assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
  end

  defp assert_single_plan_payment(source, payment) do
    assert [_] =
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^source.purchase_id)
             |> Ash.read!(authorize?: false)

    assert [%{payment_id: consequence_payment} = consequence] =
             Commerce.PaymentConsequence
             |> Ash.Query.filter(purchase_id == ^source.purchase_id and delivery_kind == :plan)
             |> Ash.read!(authorize?: false)

    assert consequence_payment == payment.id
    consequence
  end

  test "competing refund and terminal disagreement preserve the refund fence" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        intent = authorize_paystack_refund(fixture, payer, source)
        event = paystack_dispute_event(source, "7834", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7834")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)
        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)

        contradictory =
          event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

        contradictory_raw = Jason.encode!(contradictory)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   contradictory_raw,
                   [sign_paystack_fixture(contradictory_raw)]
                 )

        assert {:ok, {{:ok, :suspend}, {:ok, :suspend}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        assert %{state: :owed, claim_id: nil} =
                 Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert %{effect_version: effect, acknowledged_version: acknowledged} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert acknowledged == effect

        assert [%{state: :pending}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and state == :pending)
                 |> Ash.read!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a pending terminal contradiction outranks another unresolved dispute" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7836", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7836")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert {:ok, {:ok, prior_read}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)

        assert {:ok, competing_id} =
                 NewYou.Commerce.PaystackDisputeReconciliation.admit_known(
                   source.payment_id,
                   "7837"
                 )

        assert %{state: :unresolved, qualified_effect: :none} =
                 Ash.get!(PaystackDisputeCase, competing_id, authorize?: false)

        assert {:ok, {:ok, _}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                   Ash.update(current, %{},
                     action: :flag_terminal_disagreement,
                     authorize?: false
                   )
                 end)

        assert {:ok, {:ok, newer_read}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        contradictory =
          event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

        envelope = Jason.decode!(Jason.encode!(contradictory))

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   prior_read.read_token,
                   Jason.encode!(%{"status" => true, "data" => envelope["data"]}),
                   %{"status" => true, "data" => envelope["data"]}
                 )

        assert [%{state: :pending}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and state == :pending)
                 |> Ash.read!(authorize?: false)

        assert {:ok, {{:ok, :suspend}, {:ok, :suspend}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert current.acknowledged_version == current.effect_version

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   newer_read.read_token,
                   Jason.encode!(%{"status" => true, "data" => envelope["data"]}),
                   %{"status" => true, "data" => envelope["data"]}
                 )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a contradictory superseded read schedules suspension after acknowledged restoration" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        publish!(:plan)
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        source = qualified_plan_source(verified_party(), recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "783", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "783")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        before = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        contradictory =
          event
          |> put_in(["data", "refund_amount"], div(source.amount_minor, 2))

        data = contradictory["data"]

        assert {:ok, {:ok, _}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                   Ash.update(current, %{},
                     action: :flag_terminal_disagreement,
                     authorize?: false
                   )
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)

        assert {:ok, {:ok, newer}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: data}),
                   %{"status" => true, "data" => data}
                 )

        after_read = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
        assert after_read.state == :restored
        assert after_read.qualified_effect == :restore
        assert after_read.effect_version == before.effect_version + 2
        assert after_read.last_receipt_id == before.last_receipt_id
        assert %DateTime{} = after_read.read_after

        assert [%{state: :pending}] =
                 PaystackDisputeReceipt
                 |> Ash.Query.filter(payment_id == ^source.payment_id and source == :read)
                 |> Ash.read!(authorize?: false)

        assert {:ok, {{:ok, :suspend}, {:ok, :suspend}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert {:ok, {:ok, false}} =
                 Ash.transact(Purchase, fn ->
                   PaystackDisputeFence.refund_clear_locked?(source.payment_id)
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert %{effect_version: effect, acknowledged_version: acknowledged} =
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert acknowledged == effect

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   reserved.read_token,
                   Jason.encode!(%{status: true, data: data}),
                   %{"status" => true, "data" => data}
                 )

        assert Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false).effect_version ==
                 effect

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   dispute.id,
                   newer.read_token,
                   Jason.encode!(%{status: true, data: data}),
                   %{"status" => true, "data" => data}
                 )

        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a pending receipt from another case schedules the restored payment consequence" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)

        first_raw = source |> paystack_dispute_event("781052", "pending", nil) |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(first_raw, [
                   sign_paystack_fixture(first_raw)
                 ])

        first = dispute_case(source.payment_id, "781052")
        assert :ok = Commerce.deliver_paystack_dispute(first.id)
        qualify_paystack_dispute(first.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(first.id)

        before = Ash.get!(PaystackDisputeCase, first.id, authorize?: false)
        assert before.acknowledged_version == before.effect_version

        second_raw = source |> paystack_dispute_event("781053", "pending", nil) |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(second_raw, [
                   sign_paystack_fixture(second_raw)
                 ])

        second = dispute_case(source.payment_id, "781053")
        qualify_paystack_dispute(second.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(second.id)

        assert {:ok, {:ok, _}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, second.id, authorize?: false)

                   Ash.update(current, %{},
                     action: :flag_terminal_disagreement,
                     authorize?: false
                   )
                 end)

        assert :ok = Commerce.deliver_paystack_dispute(second.id)

        assert {:ok, {:ok, reserved}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, second.id, authorize?: false)

                   Ash.update(current, %{}, action: :reserve_read, authorize?: false)
                 end)

        assert is_binary(reserved.read_token)

        assert {:ok, {:ok, _}} =
                 Ash.transact(Purchase, fn ->
                   current = Ash.get!(PaystackDisputeCase, second.id, authorize?: false)

                   Ash.update(current, %{},
                     action: :flag_terminal_disagreement,
                     authorize?: false
                   )
                 end)

        stale_raw = Jason.encode!(paystack_dispute_event(source, "781053", "pending", nil))
        stale_data = Jason.decode!(stale_raw)["data"]

        assert :ok =
                 PaystackDisputeEvidence.receive_read(
                   second.id,
                   reserved.read_token,
                   Jason.encode!(%{"status" => true, "data" => stale_data}),
                   %{"status" => true, "data" => stale_data}
                 )

        scheduled = Ash.get!(PaystackDisputeCase, first.id, authorize?: false)
        assert scheduled.effect_version > scheduled.acknowledged_version

        assert {:ok, {right_effect, visibility_effect}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeCase.visibility_effect(source.payment_id)}
                 end)

        assert right_effect == visibility_effect

        assert :ok = Commerce.deliver_paystack_dispute(first.id)
        assert_source_right(source, :suspended)

        completed = Ash.get!(PaystackDisputeCase, first.id, authorize?: false)
        assert completed.acknowledged_version == completed.effect_version
        assert completed.read_round <= 6

        right_before_redundant_receipt =
          NewYou.Entitlements.PlanRight
          |> Ash.Query.filter(payment_id == ^source.payment_id)
          |> Ash.read!(authorize?: false)

        third_raw = Jason.encode!(paystack_dispute_event(source, "781054", "pending", nil))

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(third_raw, [
                   sign_paystack_fixture(third_raw)
                 ])

        after_redundant_receipt = Ash.get!(PaystackDisputeCase, first.id, authorize?: false)

        assert after_redundant_receipt.effect_version == completed.effect_version
        assert after_redundant_receipt.acknowledged_version == completed.acknowledged_version
        assert :ok = Commerce.deliver_paystack_dispute(first.id)

        assert right_before_redundant_receipt ==
                 NewYou.Entitlements.PlanRight
                 |> Ash.Query.filter(payment_id == ^source.payment_id)
                 |> Ash.read!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "qualified dispute effect reads stay bounded beyond the operator case limit" do
    with_operator_entry(fn ->
      with_dispute_fixture_key(fn fixture ->
        %{source: source, recipient: recipient} = commerce_qualified_plan()

        {maker, _checker, _propose, _check, _apply, inspect_grant} =
          correction_grants(fixture, source)

        for index <- 1..25 do
          raw =
            source
            |> paystack_dispute_event("9000#{index}", "pending", nil)
            |> Jason.encode!()

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])
        end

        decisive_raw =
          source
          |> paystack_dispute_event("900026", "pending", nil)
          |> Jason.encode!()

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(decisive_raw, [
                   sign_paystack_fixture(decisive_raw)
                 ])

        decisive = dispute_case(source.payment_id, "900026")
        qualify_paystack_dispute(decisive.id, :lost)

        displayed_ids =
          PaystackDisputeCase
          |> Ash.Query.filter(payment_id == ^source.payment_id)
          |> Ash.Query.sort(:id)
          |> Ash.Query.select([:id])
          |> Ash.Query.limit(25)
          |> Ash.read!(authorize?: false)
          |> Enum.map(& &1.id)

        refute decisive.id in displayed_ids

        {effect_result, case_read_rows} =
          observe_dispute_case_query_rows(fn ->
            Ash.transact(Purchase, fn ->
              {PaystackDisputeCase.right_effect_locked(source.payment_id),
               PaystackDisputeCase.visibility_effect(source.payment_id)}
            end)
          end)

        assert {:ok, {{:ok, :end}, {:ok, :end}}} = effect_result
        assert length(case_read_rows) == 2
        assert Enum.all?(case_read_rows, &(&1 <= 4))

        {visibility_result, visibility_read_rows} =
          observe_dispute_case_query_rows(fn ->
            Ash.transact(PlanRight, fn ->
              PaystackDisputeCase.visibility_effect(source.payment_id)
            end)
          end)

        assert {:ok, {:ok, :end}} = visibility_result
        assert length(visibility_read_rows) == 1
        assert Enum.all?(visibility_read_rows, &(&1 <= 4))

        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        assert {:ok, {:ok, %{rights: %{plan: :ended}}}} =
                 Ash.transact(Purchase, fn ->
                   NewYou.Entitlements.fixture_commercial_right_status_locked(
                     source.purchase_id,
                     source.recipient_id,
                     [:plan]
                   )
                 end)

        assert {:ok, operator_projection} =
                 Commerce.read_fixture_operator_case(
                   maker,
                   source.purchase_id,
                   {:finance, inspect_grant}
                 )

        assert operator_projection.primary_qualified_dispute_access_effect == :end
        assert operator_projection.right_status.plan == :ended
        refute :lost in operator_projection.dispute_statuses
      end)
    end)
  end

  test "superseded matching evidence schedules suspension without spending disabled read allowance" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        grant_original_plan(source)
        event = paystack_dispute_event(source, "7835", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7835")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        qualify_paystack_dispute(dispute.id, :restored)
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :held_unconsumed)

        disabled_before =
          Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
          |> Map.take([:read_round, :read_tokens, :read_token, :read_after])

        assert {:error, :dispute_reconciliation_unavailable} =
                 NewYou.Commerce.PaystackDisputeReconciliation.preflight_read(
                   dispute.id,
                   fn _dispute_id, _round -> {:error, :dispute_read_unavailable} end
                 )

        assert disabled_before ==
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                 |> Map.take([:read_round, :read_tokens, :read_token, :read_after])

        assert {:error, :dispute_reconciliation_unavailable} =
                 NewYou.Commerce.PaystackDisputeReconciliation.read_due(dispute.id)

        disabled_after =
          Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
          |> Map.take([:read_round, :read_tokens, :read_token, :read_after])

        assert disabled_after == disabled_before

        reads = :counters.new(1, [])
        parent = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _ ->
            :counters.add(reads, 1, 1)
            send(parent, {:terminal_dispute_read, conn.method, conn.request_path})
            Plug.Conn.send_resp(conn, 503, "")
          end,
          fn listener, _tag ->
            for round <- 1..6 do
              assert {:ok, {:ok, _}} =
                       Ash.transact(Purchase, fn ->
                         current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                         Ash.update(current, %{},
                           action: :flag_terminal_disagreement,
                           authorize?: false
                         )
                       end)

              if round > 1 do
                assert {:ok, {:ok, _}} =
                         Ash.transact(Purchase, fn ->
                           current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                           Ash.update(current, %{},
                             action: :expire_read_backoff_for_test,
                             authorize?: false
                           )
                         end)
              end

              read_result =
                NewYou.Commerce.PaystackDisputeReconciliation.read_due(dispute.id, listener)

              assert {:error, :dispute_reconciliation_unavailable} = read_result

              current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
              assert current.read_round == round
              assert is_binary(current.read_token)

              if round == 6 do
                assert is_nil(current.read_after)
              else
                assert %DateTime{} = current.read_after
              end

              assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
              assert_source_right(source, :held_unconsumed)
            end

            assert :counters.get(reads, 1) == 6
            exhausted = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

            superseded_token = exhausted.read_token
            assert is_binary(superseded_token)
            assert is_nil(exhausted.read_after)

            assert {:ok, {:ok, _}} =
                     Ash.transact(Purchase, fn ->
                       current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                       Ash.update(current, %{},
                         action: :flag_terminal_disagreement,
                         authorize?: false
                       )
                     end)

            assert :ok = Commerce.deliver_paystack_dispute(dispute.id)

            assert %{state: :restored, acknowledged_version: effect, effect_version: effect} =
                     Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

            assert_source_right(source, :held_unconsumed)

            assert {:error, :dispute_reconciliation_unavailable} =
                     NewYou.Commerce.PaystackDisputeReconciliation.read_due(
                       dispute.id,
                       listener
                     )

            assert :counters.get(reads, 1) == 6

            matching_raw = Jason.encode!(event)
            envelope = Jason.decode!(matching_raw)

            assert :ok =
                     PaystackDisputeEvidence.receive_read(
                       dispute.id,
                       superseded_token,
                       Jason.encode!(%{"status" => true, "data" => envelope["data"]}),
                       %{"status" => true, "data" => envelope["data"]}
                     )

            pending = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
            assert pending.effect_version == effect + 1
            assert pending.acknowledged_version == effect
            assert pending.read_round == 6
            assert is_nil(pending.read_after)
            assert is_nil(pending.read_token)

            assert :ok =
                     PaystackDisputeEvidence.receive_read(
                       dispute.id,
                       superseded_token,
                       Jason.encode!(%{"status" => true, "data" => envelope["data"]}),
                       %{"status" => true, "data" => envelope["data"]}
                     )

            assert Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false).effect_version ==
                     effect + 1

            assert {:ok, {{:ok, :suspend}, {:ok, :suspend}}} =
                     Ash.transact(Purchase, fn ->
                       {PaystackDisputeCase.right_effect_locked(source.payment_id),
                        PaystackDisputeCase.visibility_effect(source.payment_id)}
                     end)

            assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

            {program, args} =
              FreshMix.command([
                "run",
                "--no-compile",
                "test/proof/well195_paystack_dispute_restart.exs"
              ])

            input = Jason.encode!(%{"case_id" => dispute.id, "mode" => "effect_only"})

            assert %{status: :ok, cleanup: :confirmed, marker: :well195_completed} =
                     P815Port.run(program, args, input, 60_000)

            assert_source_right(source, :suspended)

            completed = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
            assert completed.acknowledged_version == completed.effect_version
            assert completed.read_round == 6
            assert is_nil(completed.read_after)
            assert :counters.get(reads, 1) == 6
          end
        )

        for _round <- 1..6 do
          assert_receive {:terminal_dispute_read, "GET", "/__test/dispute/7835"}, 2_000
        end

        refute_receive {:terminal_dispute_read, _, _}, 100
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a stale dispute read preflight does not consume another reserved round" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        event = paystack_dispute_event(source, "7836", "pending", nil)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7836")
        initial = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

        assert {:error, :dispute_reconciliation_unavailable} =
                 NewYou.Commerce.PaystackDisputeReconciliation.preflight_read(
                   dispute.id,
                   fn _dispute_id, _round ->
                     assert {:ok, {:ok, concurrent}} =
                              Ash.transact(Purchase, fn ->
                                current =
                                  Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

                                with {:ok, _reserved} <-
                                       Ash.update(current, %{},
                                         action: :reserve_read,
                                         authorize?: false
                                       ),
                                     latest <-
                                       Ash.get!(PaystackDisputeCase, dispute.id,
                                         authorize?: false
                                       ),
                                     {:ok, _} <-
                                       Ash.update(latest, %{},
                                         action: :expire_read_backoff_for_test,
                                         authorize?: false
                                       ) do
                                  {:ok,
                                   Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)}
                                end
                              end)

                     send(self(), {:concurrent_read_reservation, concurrent})
                     Req.Request.new(method: :get, url: "http://127.0.0.1/unused")
                   end
                 )

        assert_receive {:concurrent_read_reservation, concurrent_reservation}

        concurrent_snapshot =
          concurrent_reservation
          |> Map.take([:read_round, :read_tokens, :read_token, :read_after])

        assert concurrent_snapshot ==
                 Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
                 |> Map.take([:read_round, :read_tokens, :read_token, :read_after])

        assert concurrent_snapshot.read_round == initial.read_round + 1
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a partial amount equal to a standalone component price stays unresolved and source-bound" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:bundle, %{amount_minor: 59_900, plan_discount_minor: 0})
        source = qualified_plan_source(payer, recipient, :bundle)
        grant_original_plan(source)

        {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)

        assert {:ok, _} =
                 Ash.create(
                   NewYou.Entitlements.PlanRight,
                   assessment
                   |> Map.take([:purchase_id, :payment_id, :recipient_id])
                   |> Map.put(:component, :assessment),
                   action: :grant,
                   authorize?: false
                 )

        assert source.amount_minor == 39_900

        publish!(:plan)
        independent = qualified_plan_source(payer, verified_party())
        grant_original_plan(independent)
        assert independent.amount_minor == source.amount_minor

        event = paystack_dispute_event(source, "7519", "pending", nil)
        event = put_in(event, ["data", "refund_amount"], source.amount_minor)
        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        dispute = dispute_case(source.payment_id, "7519")
        assert dispute.state == :unresolved
        assert dispute.qualified_effect == :none
        assert dispute.effect_version == 0
        assert dispute.reconcile_version == 1
        assert_component_right(source, :plan, :held_unconsumed)
        assert_component_right(source, :assessment, :held_unconsumed)
        assert_source_right(independent, :held_unconsumed)

        assert {:ok, {{:ok, :withhold}, {:ok, false}}} =
                 Ash.transact(Purchase, fn ->
                   {PaystackDisputeCase.right_effect_locked(source.payment_id),
                    PaystackDisputeFence.refund_clear_locked?(source.payment_id)}
                 end)

        assert {:ok, %{plan: :held_unconsumed, assessment: :available_unused}} =
                 NewYou.Entitlements.fixture_purchase_rights(
                   recipient.credentials,
                   source.purchase_id
                 )

        assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "the Paystack correction fence holds dispute-first and refund-first orderings" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        publish!(:plan)

        dispute_first = qualified_plan_source(payer, verified_party())
        dispute_first_intent = authorize_paystack_refund(fixture, payer, dispute_first)
        first_event = paystack_dispute_event(dispute_first, "761", "pending", nil)
        first_raw = Jason.encode!(first_event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                   first_raw,
                   [sign_paystack_fixture(first_raw)]
                 )

        owner = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _payload ->
            send(owner, :unexpected_refund_post)
            HostedCheckoutReceiver.json(conn, 200, %{status: true})
          end,
          fn listener, _tag ->
            assert {:error, :refund_dispatch_unavailable} =
                     PaystackRefundDispatch.dispatch(
                       payer.credentials,
                       dispute_first_intent.id,
                       listener
                     )

            refute_received :unexpected_refund_post
          end
        )

        assert %{state: :owed, claim_id: nil} =
                 Ash.get!(PaystackRefundIntent, dispute_first_intent.id, authorize?: false)

        refund_first = qualified_plan_source(payer, verified_party())
        refund_first_intent = authorize_paystack_refund(fixture, payer, refund_first)
        owner = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _payload ->
            send(owner, {:refund_post_waiting, self()})

            receive do
              :release_refund -> HostedCheckoutReceiver.json(conn, 200, %{status: true})
            after
              5_000 -> raise "local refund receiver was not released"
            end
          end,
          fn listener, tag ->
            dispatch =
              Task.async(fn ->
                Sandbox.unboxed_run(Repo, fn ->
                  PaystackRefundDispatch.dispatch(
                    payer.credentials,
                    refund_first_intent.id,
                    listener
                  )
                end)
              end)

            assert_receive {:refund_post_waiting, receiver}, 2_000
            assert_receive {^tag, "POST", "/refund", _, _}, 2_000

            second_event = paystack_dispute_event(refund_first, "762", "pending", nil)
            second_raw = Jason.encode!(second_event)

            assert :ok =
                     HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                       second_raw,
                       [sign_paystack_fixture(second_raw)]
                     )

            assert %{state: :contested, effect_version: 1} =
                     dispute_case(refund_first.payment_id, "762")

            assert %{state: :unresolved, claim_id: claim_id} =
                     Ash.get!(PaystackRefundIntent, refund_first_intent.id, authorize?: false)

            assert is_binary(claim_id)
            send(receiver, :release_refund)
            assert {:ok, _} = Task.await(dispatch, 3_000)
            refute_received {^tag, "POST", "/refund", _, _}
          end
        )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "retained processed refund settles after dispute restoration exhausts reads" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:bundle)
        source = qualified_plan_source(payer, recipient, :bundle)
        intent = authorize_paystack_refund(fixture, payer, source)

        [refund_obligation] =
          NewYou.Commerce.FixtureRefund
          |> Ash.Query.filter(payment_id == ^source.payment_id and allocation == :plan)
          |> Ash.read!(authorize?: false)

        {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)

        assert {:ok, _} =
                 Ash.create(
                   NewYou.Entitlements.PlanRight,
                   assessment
                   |> Map.take([:purchase_id, :payment_id, :recipient_id])
                   |> Map.put(:component, :assessment),
                   action: :grant,
                   authorize?: false
                 )

        with_partial_refund_receiver([intent], fn listener, tag ->
          assert {:ok, %{state: :unresolved}} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          assert_receive {^tag, "POST", "/refund", _, _}

          event = paystack_dispute_event(source, "764", "pending", nil)
          raw = Jason.encode!(event)

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                     sign_paystack_fixture(raw)
                   ])

          dispute = dispute_case(source.payment_id, "764")
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert_component_right(source, :plan, :suspended)
          assert_component_right(source, :assessment, :suspended)

          second_event = paystack_dispute_event(source, "765", "pending", nil)
          second_raw = Jason.encode!(second_event)

          assert :ok =
                   HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                     second_raw,
                     [sign_paystack_fixture(second_raw)]
                   )

          second_dispute = dispute_case(source.payment_id, "765")
          assert :ok = Commerce.deliver_paystack_dispute(second_dispute.id)

          assert {:unresolved, :competing_dispute} = recover(intent.id, listener)
          assert_receive {^tag, "GET", "/refund", _, _}

          assert [%{status: :processed, source: :reconciliation}] =
                   refund_receipts(intent.id, :reconciliation)

          assert %{state: :owed, paystack_processed_receipt_id: nil} =
                   read_obligation(refund_obligation.id)

          for _ <- 1..6 do
            assert %{reconcile_after: %DateTime{} = due} =
                     Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

            assert :ok = read_at(intent.id, due)
          end

          assert %{state: :unresolved, reconcile_round: 6, reconcile_after: nil} =
                   Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

          qualify_paystack_dispute(dispute.id, :restored)
          qualify_paystack_dispute(second_dispute.id, :restored)
          assert :ok = PaystackRefundDispatch.reconcile_retained_processed_for_dispute(dispute.id)
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert :ok = Commerce.deliver_paystack_dispute(second_dispute.id)

          stable_effects =
            Enum.map([dispute.id, second_dispute.id], fn id ->
              current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
              {id, current.effect_version, current.acknowledged_version}
            end)

          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert :ok = Commerce.deliver_paystack_dispute(second_dispute.id)

          assert stable_effects ==
                   Enum.map([dispute.id, second_dispute.id], fn id ->
                     current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
                     {id, current.effect_version, current.acknowledged_version}
                   end)
        end)

        refund = Ash.get!(NewYou.Commerce.FixtureRefund, refund_obligation.id, authorize?: false)

        [processed_receipt] = refund_receipts(intent.id, :reconciliation)

        assert refund.state == :processed
        assert refund.paystack_processed_receipt_id == processed_receipt.id
        assert_component_right(source, :plan, :ended)
        assert_component_right(source, :assessment, :held_unconsumed)
        assert {:ok, []} = NewYou.Entitlements.plan_rights(recipient.credentials)

        assert {:ok, %{plan: :ended, assessment: :available_unused}} =
                 NewYou.Entitlements.fixture_purchase_rights(
                   recipient.credentials,
                   source.purchase_id
                 )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "an ambiguous dispute after a refund claim withholds grants without suspending rights" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:bundle)
        source = qualified_plan_source(payer, recipient, :bundle)
        intent = authorize_paystack_refund(fixture, payer, source)

        {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)

        assert {:ok, _} =
                 Ash.create(
                   NewYou.Entitlements.PlanRight,
                   assessment
                   |> Map.take([:purchase_id, :payment_id, :recipient_id])
                   |> Map.put(:component, :assessment),
                   action: :grant,
                   authorize?: false
                 )

        owner = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _ ->
            send(owner, {:ambiguous_dispute_refund_post, self()})

            receive do
              :release_refund -> HostedCheckoutReceiver.json(conn, 200, %{status: true})
            after
              5_000 -> raise "local refund receiver was not released"
            end
          end,
          fn listener, tag ->
            dispatch =
              Task.async(fn ->
                Sandbox.unboxed_run(Repo, fn ->
                  PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)
                end)
              end)

            assert_receive {:ambiguous_dispute_refund_post, receiver}, 2_000
            assert_receive {^tag, "POST", "/refund", _, _}, 2_000
            event = paystack_dispute_event(source, "765", "pending", nil)
            event = put_in(event, ["data", "refund_amount"], div(source.amount_minor, 2))
            event = put_in(event, ["data", "currency"], "USD")
            raw = Jason.encode!(event)

            assert :ok =
                     Sandbox.unboxed_run(Repo, fn ->
                       HostedPaymentEvidence.ingest_paystack_dispute_fixture(
                         raw,
                         [sign_paystack_fixture(raw)]
                       )
                     end)

            Sandbox.unboxed_run(Repo, fn ->
              dispute = dispute_case(source.payment_id, "765")
              assert dispute.state == :unresolved
              assert dispute.qualified_effect == :none

              assert {:ok, {:ok, :withhold}} =
                       Ash.transact(Purchase, fn ->
                         PaystackDisputeCase.right_effect_locked(source.payment_id)
                       end)

              assert_component_right(source, :plan, :held_unconsumed)
              assert_component_right(source, :assessment, :held_unconsumed)
              assert {:ok, [_]} = NewYou.Entitlements.plan_rights(recipient.credentials)
            end)

            send(receiver, :release_refund)
            assert {:ok, _} = Task.await(dispatch, 3_000)
          end
        )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "independent PostgreSQL contention between dispute receipt and refund claim keeps the source fenced" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, verified_party())
        intent = authorize_paystack_refund(fixture, payer, source)
        event = paystack_dispute_event(source, "763", "pending", nil)
        raw = Jason.encode!(event)
        signature = sign_paystack_fixture(raw)
        parent = self()

        HostedCheckoutReceiver.with_bound_receiver(
          fn conn, _ ->
            send(parent, {:contended_dispute_refund_post, conn.method, conn.request_path})
            HostedCheckoutReceiver.json(conn, 200, %{status: true})
          end,
          fn listener, _tag ->
            results =
              contend_distinct(
                fn ->
                  HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])
                end,
                fn -> PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener) end
              )

            assert [:ok, dispatch_result] = results

            case dispatch_result do
              {:ok, _intent} ->
                assert_receive {:contended_dispute_refund_post, "POST", "/refund"}, 2_000
                assert :contested == dispute_case(source.payment_id, "763").state

              {:error, :refund_dispatch_unavailable} ->
                refute_received {:contended_dispute_refund_post, _, _}
                assert :contested == dispute_case(source.payment_id, "763").state
            end
          end
        )

        case Ash.get!(PaystackRefundIntent, intent.id, authorize?: false) do
          %{state: :unresolved, claim_id: claim_id} when is_binary(claim_id) ->
            assert :contested == dispute_case(source.payment_id, "763").state

          %{state: :owed, claim_id: nil} ->
            assert :contested == dispute_case(source.payment_id, "763").state
        end

        dispute = dispute_case(source.payment_id, "763")
        assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
        assert_source_right(source, :suspended)

        assert [%{state: :owed}] =
                 NewYou.Commerce.FixtureRefund
                 |> Ash.Query.filter(payment_id == ^source.payment_id and allocation == :plan)
                 |> Ash.read!(authorize?: false)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "concurrent processed refund and dispute converge once on the original source" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        intent = authorize_paystack_refund(fixture, payer, source)

        [refund] =
          NewYou.Commerce.FixtureRefund
          |> Ash.Query.filter(payment_id == ^source.payment_id and allocation == :plan)
          |> Ash.read!(authorize?: false)

        raw = source |> paystack_dispute_event("789", "pending", nil) |> Jason.encode!()
        signature = sign_paystack_fixture(raw)

        with_partial_refund_receiver([intent], fn listener, tag ->
          assert {:ok, _} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          assert_receive {^tag, "POST", "/refund", _, _}

          assert [:ok, refund_result] =
                   contend_distinct(
                     fn ->
                       HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])
                     end,
                     fn -> PaystackRefundDispatch.reconcile(intent.id, listener) end
                   )

          assert match?({:ok, %{status: :processed}}, refund_result) or
                   refund_result == {:unresolved, :competing_dispute}

          assert_receive {^tag, "GET", "/refund", _, _}
          dispute = dispute_case(source.payment_id, "789")
          qualify_paystack_dispute(dispute.id, :restored)
          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert :ok = Commerce.deliver_fixture_refund(refund.id)
          assert_source_right(source, :ended)

          assert %{state: :processed, paystack_processed_receipt_id: receipt_id} =
                   read_obligation(refund.id)

          assert [%{id: ^receipt_id, status: :processed}] =
                   refund_receipts(intent.id, :reconciliation)

          assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
          assert_source_right(source, :ended)
        end)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  test "a pending refund that fails still leaves the approved refund owed" do
    exercise_refund_order(:provider_failed)
  end

  test "a failed claimed refund and a contested dispute preserve the owed obligation" do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        assert :ok = establish_clear_eligibility(recipient)
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)
        intent = authorize_paystack_refund(fixture, payer, source)

        [refund] =
          NewYou.Commerce.FixtureRefund
          |> Ash.Query.filter(payment_id == ^source.payment_id and allocation == :plan)
          |> Ash.read!(authorize?: false)

        with_partial_refund_receiver(
          [intent],
          fn listener, tag ->
            assert {:ok, _} =
                     PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

            assert_receive {^tag, "POST", "/refund", _, _}
            raw = source |> paystack_dispute_event("788", "pending", nil) |> Jason.encode!()

            assert :ok =
                     HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                       sign_paystack_fixture(raw)
                     ])

            dispute = dispute_case(source.payment_id, "788")
            assert :ok = Commerce.deliver_paystack_dispute(dispute.id)
            assert {:ok, %{status: :failed}} = recover(intent.id, listener)
            assert_receive {^tag, "GET", "/refund", _, _}
            assert %{state: :owed} = read_obligation(refund.id)
            assert_source_right(source, :suspended)
            assert [%{status: :failed}] = refund_receipts(intent.id, :reconciliation)
          end,
          "failed"
        )
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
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

  test "an unknown source-bound refund identity fences a different reconciled refund" do
    exercise_refund_order(:excess_verify_unknown_conflict)
  end

  test "an unknown refund identity after pending reconciliation fences settlement" do
    exercise_refund_order(:excess_verify_pending_unknown_conflict)
  end

  test "an early signed provider failure fences contradictory processed reconciliation" do
    exercise_refund_order(:excess_verify_early_failure)
  end

  test "secondary Verify retains an exact response mismatch without admitting excess money" do
    exercise_refund_order(:excess_verify_mismatch)
  end

  test "secondary Initialize consumes one committed claim and replays status only" do
    exercise_refund_order(:excess_initialize)
  end

  test "secondary approval withdrawn at the receiver withholds even a retained URL" do
    exercise_refund_order(:excess_initialize_revoked)
  end

  test "secondary Initialize stays fenced after the receiver drops the response" do
    exercise_refund_order(:excess_initialize_lost)
  end

  test "secondary approval withdrawal and response loss deny identity without reopening dispatch" do
    exercise_refund_order(:excess_lost_revoked)
  end

  test "secondary approval withdrawal and rejected retention deny identity without reopening dispatch" do
    exercise_refund_order(:excess_retention_revoked)
  end

  test "independent duplicate partial refund dispatch commits one claim and one consequence" do
    P813HoldFixture.with_fixture(fn fixture ->
      payer = verified_party()
      recipient = verified_party()
      assert :ok = establish_clear_eligibility(recipient)
      publish!(:bundle)
      source = qualified_plan_source(payer, recipient, :bundle)
      assert {:ok, assessment} = lookup(payer.credentials, source.payment_id, :assessment)
      grant_original_plan(source)

      assert {:ok, _} =
               Ash.create(
                 NewYou.Entitlements.PlanRight,
                 assessment
                 |> Map.take([:purchase_id, :payment_id, :recipient_id])
                 |> Map.put(:component, :assessment),
                 action: :grant,
                 authorize?: false
               )

      grants = correction_grants(fixture, source)
      {obligation, _, _} = approve_component_refund(source, grants)

      assert {:ok, intent} =
               PaystackRefundDispatch.reserve_approved(
                 payer.credentials,
                 source.payment_id,
                 :plan
               )

      assert intent.amount_minor == 34_900
      assert intent.amount_minor < 54_900
      owner = self()

      at_post = fn ->
        claim =
          Sandbox.unboxed_run(Repo, fn ->
            Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)
          end)

        send(owner, {:claim_at_post, claim.state, claim.claim_id})
      end

      with_partial_refund_receiver(
        [intent],
        fn listener, tag ->
          parent = self()

          locker =
            start_contender(parent, fn ->
              Ash.transact(Purchase, fn ->
                assert {:ok, _} =
                         Commerce.FixtureCorrectionSource.lock_purchase(source.purchase_id)

                send(parent, {:purchase_locked, self()})

                receive do
                  :release_purchase -> :ok
                after
                  15_000 -> flunk("purchase lock was not released")
                end
              end)
            end)

          assert_receive {:ready, locker_pid, locker_backend}, 2_000
          send(locker_pid, :contend)
          assert_receive {:purchase_locked, ^locker_pid}, 2_000

          dispatch = fn ->
            PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)
          end

          first = start_contender(parent, dispatch)
          second = start_contender(parent, dispatch)
          assert_receive {:ready, first_pid, first_backend}, 2_000
          assert_receive {:ready, second_pid, second_backend}, 2_000
          assert length(Enum.uniq([locker_backend, first_backend, second_backend])) == 3

          try do
            send(first_pid, :contend)
            assert_dispute_sql_wait(first_backend, locker_backend, 75)
            send(second_pid, :contend)
            assert_dispute_sql_wait(second_backend, first_backend, 75)
          after
            send(locker_pid, :release_purchase)
          end

          assert {:ok, :ok} = Task.await(locker)

          assert [
                   {:ok, %{state: :unresolved, claim_id: first_claim}},
                   {:ok, %{state: :unresolved, claim_id: second_claim}}
                 ] =
                   Task.await_many([first, second])

          assert_receive {:claim_at_post, :unresolved, claim_id}
          assert is_binary(claim_id)
          assert first_claim == claim_id and second_claim == claim_id
          assert_receive {^tag, "POST", "/refund", _, body}

          assert body == %{
                   "transaction" => source.transaction_id,
                   "reference" => intent.reference,
                   "amount" => 34_900,
                   "currency" => "ZAR"
                 }

          refute_receive {^tag, "POST", "/refund", _, _}, 30

          assert {:ok, %{claim_id: ^claim_id}} =
                   PaystackRefundDispatch.dispatch(payer.credentials, intent.id, listener)

          refute_receive {^tag, "POST", "/refund", _, _}, 30
          assert {:ok, %{status: :processed, amount_minor: 34_900}} = recover(intent.id, listener)
          assert :ok = Commerce.deliver_fixture_refund(obligation)

          assert %{state: :processed, amount_minor: 34_900} =
                   settled = read_obligation(obligation)

          assert :ok = Commerce.deliver_fixture_refund(obligation)
          assert settled == read_obligation(obligation)

          assert {:ok, %{plan: :ended, assessment: :available_unused}} =
                   NewYou.Entitlements.fixture_purchase_rights(
                     recipient.credentials,
                     source.purchase_id
                   )
        end,
        "processed",
        %{},
        at_post
      )
    end)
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

  defp capture_inclusive_window(feed, from, until, now, rows) do
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(feed, from, until, now)

    for offset <- [0, 1] do
      assert :ok =
               NewYou.Commerce.FixtureReconciliation.read_provider_page(
                 window.id,
                 DateTime.add(now, offset),
                 fn _, _, _, 0 -> {:ok, rows, :terminal} end
               )
    end

    window
  end

  defp inclusive_observations(window_id) do
    NewYou.Commerce.ReconciliationObservation
    |> Ash.Query.filter(window_id == ^window_id)
    |> Ash.read!(authorize?: false)
  end

  defp with_partial_refund_receiver(
         intents,
         run,
         status \\ "processed",
         ids \\ %{},
         at_post \\ fn -> :ok end,
         fetch_row \\ &Function.identity/1
       ) do
    accepted = start_supervised!({Agent, fn -> [] end}, id: :partial_refunds)

    refund_data =
      Map.new(intents, fn intent ->
        {intent.reference,
         %{
           "id" => Map.get_lazy(ids, intent.reference, &large_provider_id/0),
           "reference" => intent.reference,
           "transaction" => %{"id" => intent.transaction_id},
           "amount" => intent.amount_minor,
           "currency" => "ZAR",
           "domain" => "test",
           "status" => status
         }}
      end)

    reply = fn
      %{method: "POST"} = conn, %{"reference" => ref} ->
        at_post.()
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
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: fetch_row.(row)})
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

  defp qualified_plan_source(payer, recipient, product \\ :plan),
    do: qualified_provider_product_source(payer, recipient, product, :plan)

  defp qualified_provider_product_source(
         payer,
         recipient,
         product,
         component,
         opts \\ []
       ) do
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
          integration: Keyword.get(opts, :receipt_integration, :voelgoedwinkel),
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

    source =
      case lookup(payer.credentials, payment.id, component) do
        {:ok, source} ->
          source

        {:error, :refund_source_unavailable} when opts != [] ->
          %{
            purchase_id: purchase.id,
            quote_id: purchase.quote_id,
            payment_id: payment.id,
            payer_id: payer.account_id,
            recipient_id: recipient.account_id,
            transaction_id: transaction_id,
            allocation: component,
            amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, component),
            currency: "ZAR"
          }
      end

    assert source == %{
             purchase_id: purchase.id,
             quote_id: purchase.quote_id,
             payment_id: payment.id,
             payer_id: payer.account_id,
             recipient_id: recipient.account_id,
             transaction_id: transaction_id,
             allocation: component,
             amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, component),
             currency: "ZAR"
           }

    if product == :plan and component == :plan,
      do: refute_source(payer.credentials, payment.id, :assessment)

    refute_source(recipient.credentials, payment.id, component)

    assert {:error, :refund_source_unavailable} =
             PaystackRefundSource.locked(payer.credentials, payment.id, component)

    source
  end

  defp paystack_dispute_event(source, dispute_id, status, resolution) do
    %{
      "event" =>
        cond do
          status == "pending" ->
            "charge.dispute.create"

          status in ["awaiting-merchant-feedback", "awaiting-bank-feedback"] ->
            "charge.dispute.remind"

          true ->
            "charge.dispute.resolve"
        end,
      "data" => %{
        "id" => dispute_id,
        "domain" => "test",
        "status" => status,
        "resolution" => resolution,
        "refund_amount" => payment_amount(source.payment_id),
        "currency" => source.currency,
        "transaction" => %{
          "id" => source.transaction_id,
          "domain" => "test",
          "reference" => source_reference(source.payment_id),
          "amount" => payment_amount(source.payment_id),
          "currency" => source.currency
        }
      }
    }
  end

  defp source_reference(payment_id) do
    payment = Ash.get!(VerifiedPayment, payment_id, authorize?: false)
    Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false).reference
  end

  defp payment_amount(payment_id) do
    payment = Ash.get!(VerifiedPayment, payment_id, authorize?: false)
    Ash.get!(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false).amount_minor
  end

  defp dispute_case(payment_id, dispute_id) do
    [dispute] =
      PaystackDisputeCase
      |> Ash.Query.filter(payment_id == ^payment_id and dispute_id == ^dispute_id)
      |> Ash.read!(authorize?: false)

    dispute
  end

  defp with_terminal_test_dispute(status, partial?, fun, resolution_override \\ :default) do
    previous_key = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      P813HoldFixture.with_fixture(fn _fixture ->
        Application.put_env(:new_you, :fixture_webhook_key, key)
        payer = verified_party()
        recipient = verified_party()
        publish!(:plan)
        source = qualified_plan_source(payer, recipient)

        resolution =
          case resolution_override do
            :default -> if(status == "resolved", do: "declined", else: nil)
            value -> value
          end

        event = paystack_dispute_event(source, "78199", status, resolution)

        event =
          if partial? do
            put_in(event, ["data", "refund_amount"], div(payment_amount(source.payment_id), 2))
          else
            event
          end

        raw = Jason.encode!(event)

        assert :ok =
                 HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                   sign_paystack_fixture(raw)
                 ])

        fun.(dispute_case(source.payment_id, "78199"), source)
      end)
    after
      if is_nil(previous_key),
        do: Application.delete_env(:new_you, :fixture_webhook_key),
        else: Application.put_env(:new_you, :fixture_webhook_key, previous_key)
    end
  end

  defp qualify_paystack_dispute_without_marker(dispute, outcome) do
    Ash.update(
      dispute,
      %{
        outcome: outcome,
        evidence_receipt_id: dispute.last_receipt_id,
        component_scope: :payment
      },
      action: :qualify_test_outcome,
      authorize?: false
    )
  end

  defp terminal_test_proof(dispute, receipt, outcome, component_scope) do
    proof =
      NewYou.Proof.PlanPaymentObservation.produce(%{
        scope: :paystack_dispute_terminal_qualification,
        qualification: :controlled_terminal_fixture,
        outcome: outcome,
        payment_id: dispute.payment_id,
        dispute_id: dispute.dispute_id,
        receipt_id: receipt.id,
        source: receipt.source,
        provider_status: receipt.provider_status,
        resolution: receipt.resolution,
        component_scope: component_scope,
        effect_version: dispute.effect_version,
        reconcile_version: dispute.reconcile_version
      })

    %{fields: proof.fields, signature: proof.signature}
  end

  defp assert_terminal_fixture_rejected_without_changes(dispute, evidence) do
    receipt = Ash.get!(PaystackDisputeReceipt, dispute.last_receipt_id, authorize?: false)
    assert Map.take(receipt, Map.keys(evidence)) == evidence
    proof = terminal_test_proof(dispute, receipt, :lost, :payment)

    case_before =
      Map.take(dispute, [
        :state,
        :qualified_effect,
        :effect_version,
        :reconcile_version,
        :acknowledged_version
      ])

    rights_before =
      NewYou.Entitlements.PlanRight
      |> Ash.Query.filter(payment_id == ^dispute.payment_id)
      |> Ash.read!(authorize?: false)

    case_count =
      PaystackDisputeCase
      |> Ash.Query.filter(payment_id == ^dispute.payment_id and dispute_id == ^dispute.dispute_id)
      |> Ash.count!(authorize?: false)

    assert {:error, _} =
             Ash.update(
               dispute,
               %{
                 outcome: :lost,
                 evidence_receipt_id: receipt.id,
                 component_scope: :payment,
                 terminal_evidence: proof
               },
               action: :qualify_test_outcome,
               authorize?: false
             )

    current_case = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)

    current_rights =
      NewYou.Entitlements.PlanRight
      |> Ash.Query.filter(payment_id == ^dispute.payment_id)
      |> Ash.read!(authorize?: false)

    assert Map.take(current_case, Map.keys(case_before)) == case_before
    assert current_rights == rights_before

    assert case_count ==
             PaystackDisputeCase
             |> Ash.Query.filter(
               payment_id == ^dispute.payment_id and dispute_id == ^dispute.dispute_id
             )
             |> Ash.count!(authorize?: false)
  end

  # Positive outcome fixtures use a retained resolved receipt; the explicit outcome stays separate.
  defp qualify_paystack_dispute(id, outcome) when outcome in [:restored, :lost] do
    dispute = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    receipt = Ash.get!(PaystackDisputeReceipt, dispute.last_receipt_id, authorize?: false)
    receipt = terminal_fixture_receipt(dispute, receipt)
    dispute = Ash.get!(PaystackDisputeCase, id, authorize?: false)

    Ash.update!(
      dispute,
      %{
        outcome: outcome,
        evidence_receipt_id: dispute.last_receipt_id,
        component_scope: :payment,
        terminal_evidence: terminal_test_proof(dispute, receipt, outcome, :payment)
      },
      action: :qualify_test_outcome,
      authorize?: false
    )
  end

  defp terminal_fixture_receipt(dispute, receipt) do
    if terminal_test_receipt?(receipt) do
      receipt
    else
      true = receipt.refund_amount_minor == receipt.transaction_amount_minor
      true = receipt.dispute_currency == receipt.transaction_currency

      event = %{
        "event" => "charge.dispute.resolve",
        "data" => %{
          "id" => receipt.dispute_id,
          "domain" => "test",
          "status" => "resolved",
          "resolution" => "declined",
          "refund_amount" => receipt.transaction_amount_minor,
          "currency" => receipt.transaction_currency,
          "dueAt" =>
            DateTime.utc_now()
            |> DateTime.add(System.unique_integer([:positive]), :microsecond)
            |> DateTime.to_iso8601(),
          "transaction" => %{
            "id" => receipt.transaction_id,
            "domain" => "test",
            "reference" => receipt.reference,
            "amount" => receipt.transaction_amount_minor,
            "currency" => receipt.transaction_currency
          }
        }
      }

      raw = Jason.encode!(event)

      assert :ok =
               HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [
                 sign_paystack_fixture(raw)
               ])

      current = Ash.get!(PaystackDisputeCase, dispute.id, authorize?: false)
      Ash.get!(PaystackDisputeReceipt, current.last_receipt_id, authorize?: false)
    end
  end

  defp terminal_test_receipt?(receipt) do
    receipt.state == :qualified and receipt.provider_status == "resolved" and
      is_binary(receipt.resolution) and
      receipt.resolution != "unknown" and
      receipt.refund_amount_minor == receipt.transaction_amount_minor and
      receipt.dispute_currency == receipt.transaction_currency
  end

  defp assert_component_right(source, component, state) do
    rights =
      NewYou.Entitlements.PlanRight
      |> Ash.Query.filter(payment_id == ^source.payment_id and component == ^component)
      |> Ash.read!(authorize?: false)

    assert [%{state: ^state}] = rights
  end

  defp sign_paystack_fixture(raw) do
    key = Application.fetch_env!(:new_you, :fixture_webhook_key)
    :crypto.mac(:hmac, :sha512, key, raw) |> Base.encode16(case: :lower)
  end

  defp finish_order(mode, source, _payer, _recipient, _)
       when mode in [
              :excess_initialize,
              :excess_initialize_lost,
              :excess_initialize_revoked,
              :excess_lost_revoked,
              :excess_retention_revoked
            ] do
    grant_original_plan(source)
    {:ok, binding} = Commerce.bind_paystack_excess_reference(source.payment_id)
    operation = uuid()
    url = "https://checkout.paystack.com/secondary-fixture"
    parent = self()

    reply = secondary_initialize_reply(mode, binding, operation, parent, url)

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      with_secondary_initialize_settings(binding, operation, listener, fn scope, settings ->
        assert_secondary_initialize(mode, binding, operation, tag, url)
        assert_locked_secondary_denied(mode, source.purchase_id, binding.id, operation, scope)

        assert_changed_initialize_denied(binding, operation, scope, settings)
        refute_receive {^tag, _, _, _, _}
      end)
    end)

    assert_source_right(source, :held_unconsumed)
    assert {:ok, []} = Commerce.open_plan_payment_consequences(source.purchase_id)
  end

  defp finish_order(order, source, payer, _recipient, _)
       when order in [
              :excess_verify,
              :excess_verify_early_failure,
              :excess_verify_unknown_conflict,
              :excess_verify_pending_unknown_conflict,
              :excess_verify_mismatch
            ] do
    grant_original_plan(source)
    {:ok, binding} = Commerce.bind_paystack_excess_reference(source.payment_id)
    operation = uuid()
    transaction = large_provider_id()
    path = "/transaction/verify/" <> binding.reference

    {response_reference, state} =
      case order do
        order
        when order in [
               :excess_verify,
               :excess_verify_early_failure,
               :excess_verify_unknown_conflict,
               :excess_verify_pending_unknown_conflict
             ] ->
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

  defp secondary_initialize_reply(mode, binding, operation, parent, url) do
    fn conn, _ ->
      if mode == :excess_retention_revoked do
        send(
          parent,
          {:prior_retention, preempt_retention(binding.id, operation, url).initialize_capability}
        )
      end

      if mode in [:excess_initialize_revoked, :excess_lost_revoked, :excess_retention_revoked],
        do: System.delete_env("NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE")

      send(
        parent,
        {:secondary_claim_at_receiver, observe_initialize_claim(binding.id, operation)}
      )

      if mode == :excess_lost_revoked, do: Process.exit(self(), :kill)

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

  # Occupy the guarded write before the HTTP response reaches the dispatcher.
  defp preempt_retention(id, operation, url) do
    Sandbox.unboxed_run(Repo, fn ->
      current = Ash.get!(PaystackExcessBinding, id, authorize?: false)
      {:ok, settings} = Commerce.PaystackTestIntegration.excess_initialize_settings(id, operation)
      sealed = Commerce.PaystackTestIntegration.seal(current, url, settings.capability_key)

      Ash.update!(
        current,
        %{
          operation_id: operation,
          digest: current.initialize_digest,
          initialize_capability: sealed
        },
        action: :retain_initialize,
        authorize?: false
      )
    end)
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

  defp assert_secondary_initialize(mode, binding, operation, tag, _)
       when mode in [:excess_initialize_revoked, :excess_lost_revoked, :excess_retention_revoked] do
    scope = "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE"
    reference = binding.reference
    initialize = fn -> HostedCheckout.initialize_excess(binding.id, operation) end
    result = initialize.()

    assert_receive {^tag, "POST", "/transaction/initialize", _, %{"reference" => ^reference}}
    assert_receive {:secondary_claim_at_receiver, {:ok, true}}
    assert is_nil(System.get_env(scope))

    if mode == :excess_retention_revoked do
      assert_receive {:prior_retention, sealed}
      assert is_binary(sealed)

      assert Ash.get!(PaystackExcessBinding, binding.id, authorize?: false).initialize_capability ==
               sealed
    end

    assert {:error, :checkout_unavailable} = result
    assert {:error, :checkout_unavailable} = initialize.()

    System.put_env(scope, binding.id <> ":" <> operation)
    status = if mode == :excess_lost_revoked, do: :ambiguous, else: :retained

    HostedCheckoutReceiver.with_release_slot(:secondary, fn slot ->
      assert {:ok,
              %{
                status: ^status,
                authorization_url: nil,
                reference: ^reference,
                attempt_id: ^operation
              }} = initialize.()

      refute File.exists?(slot)
      assert :ok = Commerce.PaystackCampaignTransport.reserve_hosted_completion(:secondary)
    end)
  end

  defp assert_secondary_initialize(mode, binding, operation, tag, url) do
    assert {:error, :checkout_unavailable} = HostedCheckout.initialize_excess(binding.id, uuid())
    refute_received {^tag, _, _, _, _}

    {status, expected_url} =
      if mode == :excess_initialize, do: {:retained, url}, else: {:ambiguous, nil}

    initialize = fn -> HostedCheckout.initialize_excess(binding.id, operation) end
    results = contend(initialize)

    assert Enum.count(results, &match?({:ok, %{status: :retained, authorization_url: ^url}}, &1)) ==
             if(expected_url, do: 1, else: 0)

    assert Enum.all?(results, fn {:ok, checkout} ->
             checkout.attempt_id == operation and checkout.reference == binding.reference and
               checkout.authorization_url in [nil, expected_url] and
               checkout.status in [:ambiguous, status]
           end)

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

    HostedCheckoutReceiver.with_release_slot(:secondary, fn slot ->
      assert {:ok,
              %{
                status: ^status,
                authorization_url: nil,
                reference: ^reference,
                attempt_id: ^operation
              }} = initialize.()

      refute File.exists?(slot)
      assert :ok = Commerce.PaystackCampaignTransport.reserve_hosted_completion(:secondary)
      assert File.exists?(slot)
    end)
  end

  defp assert_locked_secondary_denied(mode, purchase_id, id, operation, scope)
       when mode in [:excess_initialize, :excess_initialize_lost] do
    read = fn -> Ash.get!(PaystackExcessBinding, id, authorize?: false) end
    before_replay = read.()
    reference = before_replay.reference
    status = if before_replay.initialize_capability, do: :retained, else: :ambiguous
    replay = fn -> HostedCheckout.initialize_excess(id, operation) end

    HostedCheckoutReceiver.with_release_slot(:secondary, fn slot ->
      assert {:error, :checkout_unavailable} =
               HostedCheckoutReceiver.blocked_replay(purchase_id, replay, fn ->
                 System.delete_env(scope)
               end)

      System.put_env(scope, id <> ":" <> operation)

      assert {:error, :checkout_unavailable} =
               HostedCheckoutReceiver.replay_with_changed_key(purchase_id, replay)

      assert {:ok,
              %{
                attempt_id: ^operation,
                reference: ^reference,
                status: ^status,
                authorization_url: nil
              }} = replay.()

      refute File.exists?(slot)
      assert read.() == before_replay
    end)
  end

  defp assert_locked_secondary_denied(_, _, _, _, _), do: :ok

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

    send_invalid_record = fn ->
      unknown = Map.put(payload, "status", "future-status")
      raw = Jason.encode!(%{event: "refund.future-status", data: unknown})
      hash = :crypto.mac(:hmac, :sha512, key, [Integer.to_string(now), ".", raw])
      signature = ["t=#{now},v1=synthetic:#{Base.encode16(hash, case: :lower)}"]

      HostedPaymentEvidence.ingest_paystack_refund_fixture(
        raw,
        signature,
        {:v1, [key]},
        now,
        fn _, _ ->
          {:unresolved, {:unknown_status, %{provider_refund_id: "invalid"}}}
        end
      )
    end

    if order in [:excess_verify_unknown_conflict, :excess_verify_pending_unknown_conflict] do
      other_id = large_provider_id()
      unknown = payload |> Map.put("status", "future-status") |> Map.put("id", other_id)

      before_reconciliation = fn ->
        assert :ok = send_event.(unknown, false)

        assert [%{provider_refund_id: ^other_id}] =
                 PaystackRefundUnresolvedObservation
                 |> Ash.Query.filter(intent_id == ^intent.id)
                 |> Ash.read!(authorize?: false)
      end

      result = settle_unknown_conflict(order, intent, payer, provider_id, before_reconciliation)

      assert {:unresolved, :conflicting_signed_evidence} = result

      assert %{state: :owed, paystack_processed_receipt_id: nil} = excess_debt(intent.payment_id)
    else
      assert_provider_shaped_webhook_recovery(
        intent,
        payer,
        order,
        provider_id,
        payload,
        send_event,
        send_invalid_record
      )
    end
  end

  defp settle_unknown_conflict(:excess_verify_unknown_conflict, intent, payer, _, deliver) do
    settle_excess(intent, payer, deliver, fn -> :ok end)
  end

  defp settle_unknown_conflict(
         :excess_verify_pending_unknown_conflict,
         intent,
         payer,
         id,
         deliver
       ) do
    settle_excess(intent, payer, fn -> :ok end, fn -> :ok end, {:pending_conflict, id, deliver})
  end

  defp assert_provider_shaped_webhook_recovery(
         intent,
         payer,
         order,
         provider_id,
         payload,
         send_event,
         send_invalid_record
       ) do
    early_status = if order == :excess_verify_early_failure, do: :failed, else: :processed
    early_payload = %{payload | "status" => Atom.to_string(early_status)}

    early_delivery = fn round ->
      before_delivery = Ash.get!(PaystackRefundIntent, intent.id, authorize?: false)

      assert %{state: :unresolved, reconcile_round: ^round, reconcile_after: %DateTime{}} =
               before_delivery

      if early_status == :processed do
        assert_unknown_refund_delivery(
          intent,
          provider_id,
          payload,
          send_event,
          send_invalid_record,
          round
        )
      end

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
        assert :ok = send_event.(%{payload | "status" => "future-status"}, false)

        assert {:error, :unsupported} =
                 send_event.(
                   payload
                   |> Map.put("status", "future-status")
                   |> Map.put("id", large_provider_id()),
                   false
                 )

        assert excess_debt(intent.payment_id) == settled
    end

    assert :ok = send_event.(Map.put(early_payload, "future_field", %{"ignored" => true}), false)
    assert :ok = send_event.(Map.delete(early_payload, "refund_reference"), false)
    assert excess_debt(intent.payment_id) == settled
  end

  defp assert_unknown_refund_delivery(
         intent,
         provider_id,
         payload,
         send_event,
         send_invalid_record,
         round
       ) do
    unknown = %{payload | "status" => "future-status"}

    if round == 0 do
      assert {:error, :unauthenticated} = send_event.(unknown, true)
      assert {:error, :unavailable} = send_invalid_record.()

      assert [] =
               PaystackRefundUnresolvedObservation
               |> Ash.Query.filter(intent_id == ^intent.id)
               |> Ash.read!(authorize?: false)
    end

    assert :ok = send_event.(unknown, false)
    assert :ok = send_event.(unknown, false)

    assert [%{provider_refund_id: ^provider_id, digest: digest}] =
             PaystackRefundUnresolvedObservation
             |> Ash.Query.filter(intent_id == ^intent.id)
             |> Ash.read!(authorize?: false)

    assert byte_size(digest) == 32

    if round == 0 do
      {program, args} =
        FreshMix.command([
          "run",
          "--no-compile",
          "test/proof/well286_unknown_refund_restart.exs"
        ])

      input = Jason.encode!(%{intent_id: intent.id, provider_refund_id: provider_id})

      assert %{status: :ok, marker: :well286_retained, cleanup: :confirmed} =
               P815Port.run(program, args, input, 60_000)
    end

    assert %{state: :owed, paystack_processed_receipt_id: nil} =
             excess_debt(intent.payment_id)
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
        {:pending_conflict, id, _} -> {id, "pending"}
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

    {:ok, provider_state} = Agent.start_link(fn -> data end)

    reply = fn
      %{method: "POST"} = conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{status: true})

      %{request_path: "/refund"} = conn, _ ->
        data = Agent.get(provider_state, & &1)

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: [data],
          meta: %{page: 1, perPage: 10, total: 1, pageCount: 1}
        })

      conn, _ ->
        deliver_during_fetch(status)
        data = Agent.get(provider_state, & &1)
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: data})
    end

    try do
      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
        assert {:error, :refund_dispatch_unavailable} =
                 PaystackRefundDispatch.dispatch_owned_excess(intent.id, <<0::256>>, listener)

        dispatch = fn ->
          PaystackRefundDispatch.dispatch_owned_excess(intent.id, intent.request_digest, listener)
        end

        assert [{:ok, %{claim_id: claim}}, {:ok, %{claim_id: claim}}] = contend(dispatch)
        after_dispatch.()

        result =
          case status do
            {:targeted, _, _, _} ->
              assert_targeted_excess_round(intent, tag, data["id"], status)

            {:pending_conflict, id, before_processed} ->
              assert {:ok, %{status: :pending, provider_refund_id: ^id}} =
                       recover(intent.id, listener)

              assert %{state: :owed, paystack_processed_receipt_id: nil} =
                       excess_debt(intent.payment_id)

              before_processed.()
              Agent.update(provider_state, &Map.put(&1, "status", "processed"))
              recover(intent.id, listener)

            _ ->
              recover(intent.id, listener)
          end

        after_reconciliation.()
        assert {:ok, %{claim_id: ^claim}} = dispatch.()
        assert_receive {^tag, "POST", "/refund", _, _}
        refute_received {^tag, "POST", "/refund", _, _}
        result
      end)
    after
      Agent.stop(provider_state)
    end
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
    assert {:ok, consequence} = establish_original_plan_consequence(source)
    result = Commerce.deliver_plan_payment_consequence(consequence.id)
    assert {:ok, _} = result, "original paid Plan delivery returned #{inspect(result)}"
  end

  defp establish_original_plan_consequence(source) do
    assert {:ok, consequence} =
             Ash.create(
               Commerce.PaymentConsequence,
               Map.take(source, [:purchase_id, :payment_id]) |> Map.put(:delivery_kind, :plan),
               action: :establish,
               authorize?: false
             )

    {:ok, consequence}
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

  defp authorize_paystack_refund(fixture, payer, source) do
    grant_original_plan(source)
    grants = correction_grants(fixture, source)
    _refund = approve_component_refund(source, grants)

    assert {:ok, intent} =
             PaystackRefundDispatch.reserve_approved(
               payer.credentials,
               source.payment_id,
               :plan
             )

    intent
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
    expected_exhausted? = order in [:dispute_first, :provider_insufficient_balance]

    assert {:error, :refund_unavailable} =
             FixtureRefunds.exhausted_paystack_work?(source.purchase_id)

    assert {:ok, {:ok, ^expected_exhausted?}} =
             Ash.transact(Purchase, fn ->
               FixtureRefunds.exhausted_paystack_work?(source.purchase_id)
             end)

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

  defp record_signed_refund_webhook(intent, provider_refund_id, status) do
    now = System.system_time(:second)
    key = Application.fetch_env!(:new_you, :fixture_webhook_key)
    integration = 123

    data = %{
      "id" => provider_refund_id,
      "reference" => intent.reference,
      "refund_reference" => nil,
      "transaction_reference" => intent.transaction_id,
      "integration" => integration,
      "amount" => intent.amount_minor,
      "currency" => "ZAR",
      "domain" => "test",
      "status" => Atom.to_string(status)
    }

    raw = Jason.encode!(%{event: "refund.#{status}", data: data})
    hash = :crypto.mac(:hmac, :sha512, key, [Integer.to_string(now), ".", raw])
    signature = ["t=#{now},v1=synthetic:#{Base.encode16(hash, case: :lower)}"]

    assert [:ok, :ok] =
             contend(fn ->
               HostedPaymentEvidence.ingest_paystack_refund_fixture(
                 raw,
                 signature,
                 {:v1, [key]},
                 now,
                 fn event, current_intent ->
                   intent_id = current_intent.id

                   refund_ids =
                     PaystackRefundReceipt
                     |> Ash.Query.filter(intent_id == ^intent_id and source == :reconciliation)
                     |> Ash.Query.select([:provider_refund_id])
                     |> Ash.read!(authorize?: false)
                     |> Enum.map(& &1.provider_refund_id)
                     |> Enum.uniq()

                   expected =
                     Map.merge(current_intent, %{
                       transaction_reference: current_intent.transaction_id,
                       provider_integration: integration,
                       provider_refund_id: List.first(refund_ids)
                     })

                   NewYou.Commerce.PaystackRefundObservation.qualify_webhook(event, expected)
                 end
               )
             end)
  end

  defp observe_dispute_case_query_rows(fun) do
    table = :ets.new(:paystack_dispute_case_query_rows, [:set, :public])
    handler_id = make_ref()
    event = (Repo.config()[:telemetry_prefix] || [:new_you, :repo]) ++ [:query]

    :ok =
      :telemetry.attach(
        handler_id,
        event,
        &record_dispute_case_query_rows/4,
        table
      )

    try do
      result = fun.()
      rows = :ets.tab2list(table) |> Enum.map(fn {_ref, count} -> count end)
      {result, rows}
    after
      :telemetry.detach(handler_id)
      :ets.delete(table)
    end
  end

  defp record_dispute_case_query_rows(
         _event,
         _measurements,
         %{query: query, result: {:ok, %{num_rows: count}}},
         table_id
       )
       when is_binary(query) do
    if String.contains?(query, "commerce_paystack_dispute_cases"),
      do: :ets.insert(table_id, {make_ref(), count})
  end

  defp record_dispute_case_query_rows(_, _, _, _), do: :ok

  defp qualify_dispute_while_observation_waits(case_record, observation, now, outcome) do
    initial = Ash.get!(PaystackDisputeReceipt, case_record.last_receipt_id, authorize?: false)
    terminal_fixture_receipt(case_record, initial)
    parent = self()

    owner =
      start_contender(parent, fn ->
        Ash.transact(Purchase, fn ->
          current = qualify_paystack_dispute(case_record.id, outcome)
          send(parent, {:owner_changed, self()})

          receive do
            :commit_owner -> current
          after
            5_000 -> raise "owner transition did not receive commit signal"
          end
        end)
      end)

    scanner =
      start_contender(parent, fn ->
        NewYou.Commerce.FixtureReconciliation.qualify(observation.id, DateTime.add(now, 2))
      end)

    owner_pid = owner.pid
    scanner_pid = scanner.pid
    assert_receive {:ready, ^owner_pid, owner_backend}, 2_000
    assert_receive {:ready, ^scanner_pid, scanner_backend}, 2_000
    refute owner_backend == scanner_backend
    send(owner_pid, :contend)
    assert_receive {:owner_changed, ^owner_pid}, 2_000
    send(scanner_pid, :contend)
    assert_dispute_sql_wait(scanner_backend, owner_backend, 75)
    send(owner.pid, :commit_owner)
    assert {:ok, current} = Task.await(owner)
    assert :ok = Task.await(scanner)
    current
  end

  defp assert_dispute_sql_wait(scanner_backend, owner_backend, attempts) do
    assert attempts > 0,
           "observation qualification must wait for the owning PostgreSQL transaction"

    case Repo.query!("SELECT $2::integer = ANY(pg_blocking_pids($1::integer))", [
           scanner_backend,
           owner_backend
         ]).rows do
      [[true]] ->
        :ok

      [[false]] ->
        Process.sleep(20)
        assert_dispute_sql_wait(scanner_backend, owner_backend, attempts - 1)
    end
  end

  defp contend(operation), do: contend_pair(operation, operation)

  defp contend_distinct(first_action, second_action) do
    parent = self()

    tasks = [start_contender(parent, first_action), start_contender(parent, second_action)]

    assert_receive {:ready, first, first_backend}, 2_000
    assert_receive {:ready, second, second_backend}, 2_000
    refute first_backend == second_backend
    send(first, :contend)
    send(second, :contend)
    Task.await_many(tasks)
  end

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
