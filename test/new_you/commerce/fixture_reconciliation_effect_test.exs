defmodule NewYou.Commerce.FixtureReconciliationEffectTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Entitlements, Repo}

  alias NewYou.Commerce.{
    FixtureDispute,
    FixtureDisputeReceipt,
    FixtureReconciliation,
    FixtureRefund,
    FixtureRefundReceipt,
    HostedCheckout,
    HostedCheckoutReceiver,
    HostedPaymentReceipt,
    OfferAdmission,
    ReconciliationObservation,
    VerifiedPayment
  }

  alias NewYou.Proof.P805

  import NewYou.Commerce.OfferFixtures
  require Ash.Query

  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
  @evidence %{"provider" => "paystack", "integration" => "local_fixture", "environment" => "test"}
  @amount 39_900

  test "three independent feeds use the original collection and preserve qualified effect identities" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, payer, reference, tag ->
        now = DateTime.utc_now()
        transaction = large_provider_id()

        dispute = %{
          "id" => large_provider_id(),
          "reference" => reference,
          "transaction" => transaction,
          "amount" => @amount,
          "currency" => "ZAR",
          "scope" => "newyou_dispute_fixture",
          "revision" => 1,
          "outcome" => "contested"
        }

        payment =
          Map.merge(@evidence, %{
            "id" => transaction,
            "reference" => reference,
            "amount" => @amount,
            "currency" => "ZAR",
            "status" => "success"
          })

        with_window(:dispute, now, [dispute, dispute], fn dispute_run, [discovery] ->
          assert :ok = FixtureReconciliation.qualify(discovery.id, discovery.due_at)

          assert %{reason: :awaiting_source} =
                   Ash.get!(ReconciliationObservation, discovery.id, authorize?: false)

          assert {:ok, %{complete?: false, unresolved: 1}} =
                   FixtureReconciliation.status(dispute_run)

          unsupported = Map.put(payment, "status", "unsupported")

          with_window(:payment, now, [unsupported, payment, payment], fn payment_run, evidence ->
            assert %{id: unresolved_id, due_at: unresolved_due} =
                     Enum.find(evidence, &(&1.payload["outcome"] == "unknown"))

            assert %{id: payment_id, due_at: payment_due} =
                     Enum.find(evidence, &(&1.payload["outcome"] == "succeeded"))

            assert :ok = FixtureReconciliation.qualify(unresolved_id, unresolved_due)
            assert [] == payments(accepted)
            qualify_concurrently(payment_id, payment_due)

            assert {:ok, %{complete?: false, unresolved: 1}} =
                     FixtureReconciliation.status(payment_run)

            assert :ok = FixtureReconciliation.qualify(unresolved_id, DateTime.add(now, 600))
            assert {:ok, %{complete?: true}} = FixtureReconciliation.status(payment_run)
            assert [collection] = payments(accepted)
            assert collection.fixture_transaction_id == transaction

            assert %{source: :discovery, requested_reference: nil} =
                     Ash.get!(HostedPaymentReceipt, collection.fixture_receipt_id,
                       authorize?: false
                     )

            assert {:ok, [effect]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
            assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(effect)

            assert {:ok, refund} = authorize(payer, accepted, collection)

            assert {:ok, %{state: :reserved}} =
                     Commerce.reserve_fixture_refund(payer.credentials, refund.id)

            refund_row =
              Map.merge(@evidence, %{
                "id" => large_provider_id(),
                "reference" => refund.reference,
                "transaction" => transaction,
                "amount" => @amount,
                "currency" => "ZAR",
                "status" => "processed"
              })

            with_window(:refund, now, [refund_row], fn refund_run, [refund_evidence] ->
              assert :ok =
                       FixtureReconciliation.qualify(refund_evidence.id, refund_evidence.due_at)

              assert {:ok, %{complete?: false}} = FixtureReconciliation.status(refund_run)

              assert %{claim_id: nil, state: :reserved} =
                       Ash.get!(FixtureRefund, refund.id, authorize?: false)

              assert [] == refund_receipts(refund.reference)
              refute_receive {^tag, "POST", "/refund", _, _}, 0

              assert {:ok, %{claim_id: claim}} =
                       Commerce.dispatch_fixture_refund(payer.credentials, refund.id)

              assert_receive {^tag, "POST", "/refund", _, _}

              later = DateTime.add(now, 600)
              assert :ok = FixtureReconciliation.qualify(discovery.id, later)

              assert {:ok, %{complete?: true, unresolved: 0}} =
                       FixtureReconciliation.status(dispute_run)

              assert [%{id: case_id, effect_version: version}] = disputes(collection)

              assert [%{source: :discovery, read_token: nil, payment_id: payment_id}] =
                       Ash.read!(
                         Ash.Query.filter(FixtureDisputeReceipt, payment_id == ^collection.id),
                         authorize?: false
                       )

              assert payment_id == collection.id
              assert :ok = Commerce.deliver_fixture_dispute(case_id)

              assert :ok = FixtureReconciliation.qualify(refund_evidence.id, later)
              assert {:ok, %{complete?: true}} = FixtureReconciliation.status(refund_run)

              assert [%{id: receipt_id, source: :discovery, requested_reference: nil}] =
                       refund_receipts(refund.reference)

              assert %{claim_id: ^claim, state: :processed, processed_receipt_id: ^receipt_id} =
                       Ash.get!(FixtureRefund, refund.id, authorize?: false)

              assert :ok = Commerce.deliver_fixture_refund(refund.id)

              with_window(:payment, later, [payment], fn _, [replay] ->
                assert :ok = FixtureReconciliation.qualify(replay.id, replay.due_at)
              end)

              with_window(:refund, later, [refund_row], fn _, [replay] ->
                assert :ok = FixtureReconciliation.qualify(replay.id, replay.due_at)
              end)

              with_window(:dispute, later, [dispute], fn _, [replay] ->
                assert :ok = FixtureReconciliation.qualify(replay.id, replay.due_at)
              end)

              assert [^collection] = payments(accepted)
              assert [%{id: ^case_id, effect_version: ^version}] = disputes(collection)
              assert [%{id: ^receipt_id}] = refund_receipts(refund.reference)

              assert [%{id: ^right_id, state: state}] =
                       Ash.read!(
                         Ash.Query.filter(Entitlements.PlanRight, payment_id == ^collection.id),
                         authorize?: false
                       )

              assert state == :ended
              refute_receive {^tag, _, _, _, _}, 0
            end)
          end)
        end)
      end)
    end)
  end

  for component <- [:plan, :assessment] do
    test "discovered #{component} refund keeps the accepted bundle allocation after repricing" do
      component = unquote(component)

      P805.with_fixture(fn ->
        checkout(:bundle, fn accepted, payer, reference, tag ->
          now = DateTime.utc_now()
          transaction = large_provider_id()

          payment =
            Map.merge(@evidence, %{
              "id" => transaction,
              "reference" => reference,
              "amount" => accepted.terms.amount_minor,
              "currency" => "ZAR",
              "status" => "success"
            })

          with_window(:payment, now, [payment], fn _, [row] ->
            assert :ok = FixtureReconciliation.qualify(row.id, row.due_at)
          end)

          assert [collection] = payments(accepted)

          assert {:ok, effect} =
                   Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

          assert :ok = Commerce.deliver_fixture_components(effect)

          assert {:ok, %{plan: :held_unconsumed, assessment: :available_unused}} =
                   Entitlements.fixture_purchase_rights(payer.credentials, accepted.purchase_id)

          publish!(:bundle, %{
            amount_minor: 56_900,
            plan_list_minor: 40_900,
            assessment_list_minor: 25_900
          })

          accepted_amount = OfferAdmission.accepted_component_minor(accepted.terms, component)
          updated_amount = accepted_amount + 1_000
          assert accepted_amount in [34_900, 20_000]

          assert {:ok, owed} = authorize(payer, accepted, collection, component)
          assert owed.amount_minor == accepted_amount
          assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
          assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
          assert_receive {^tag, "POST", "/refund", _, _}

          refund =
            Map.merge(@evidence, %{
              "id" => large_provider_id(),
              "reference" => owed.reference,
              "transaction" => transaction,
              "currency" => "ZAR",
              "amount" => accepted_amount,
              "status" => "processed"
            })

          with_window(:refund, now, [%{refund | "amount" => updated_amount}], fn id, [mismatch] ->
            assert :ok = FixtureReconciliation.qualify(mismatch.id, mismatch.due_at)
            assert {:ok, %{complete?: false, unresolved: 1}} = FixtureReconciliation.status(id)

            assert %{state: :unresolved, provider_refund_id: nil} =
                     Ash.get!(FixtureRefund, owed.id, authorize?: false)
          end)

          with_window(:refund, now, [refund, refund], fn id, [_row] ->
            assert %{failure: 0, discard: 0, queues_not_drained: []} =
                     AshOban.Test.schedule_and_run_triggers({ReconciliationObservation, :qualify})

            assert {:ok, %{complete?: true}} = FixtureReconciliation.status(id)
          end)

          assert %{state: :processed, amount_minor: ^accepted_amount} =
                   Ash.get!(FixtureRefund, owed.id, authorize?: false)

          assert :ok = Commerce.deliver_fixture_refund(owed.id)
          assert :ok = Commerce.deliver_fixture_components(effect)

          assert {:ok, rights} =
                   Entitlements.fixture_purchase_rights(payer.credentials, accepted.purchase_id)

          assert rights ==
                   Map.put(
                     %{plan: :held_unconsumed, assessment: :available_unused},
                     component,
                     :ended
                   )

          refute_receive {^tag, _, _, _, _}, 0
        end)
      end)
    end
  end

  test "bounded scheduled qualification drains recovered backlogs without repeating payment truth" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, _payer, reference, _tag ->
        transaction = large_provider_id()

        row =
          Map.merge(@evidence, %{
            "id" => transaction,
            "reference" => reference,
            "amount" => @amount,
            "currency" => "ZAR",
            "status" => "success"
          })

        first = scheduled_backlog(row, 20)
        second = scheduled_backlog(row, 40)
        assert first == 0 and second == 0
        assert [%{fixture_transaction_id: ^transaction}] = payments(accepted)

        assert {:ok, [_one_consequence]} =
                 Commerce.open_plan_payment_consequences(accepted.purchase_id)
      end)
    end)
  end

  defp scheduled_backlog(row, size) do
    now = DateTime.add(DateTime.utc_now(), -180)
    windows = Enum.map(1..size, fn _ -> open_window(:payment, now) end)

    try do
      Enum.each(windows, fn window ->
        assert :ok =
                 FixtureReconciliation.read_page(window.id, now, fn _, _, _, _ ->
                   {:rate_limited, 120}
                 end)

        assert {:ok, %{retry_at: due}} = FixtureReconciliation.status(window.id)

        assert :ok =
                 FixtureReconciliation.read_page(window.id, due, fn _, _, _, _ ->
                   {:ok, [row], :terminal}
                 end)
      end)

      before = Enum.map(windows, &unresolved_count/1)
      assert before == List.duplicate(1, size)

      {elapsed, result} =
        :timer.tc(fn ->
          AshOban.Test.schedule_and_run_triggers({ReconciliationObservation, :qualify})
        end)

      assert %{failure: 0, discard: 0, queues_not_drained: []} = result
      assert result.success >= size

      remaining = windows |> Enum.map(&unresolved_count/1) |> Enum.sum()

      IO.puts(
        "WELL235 qualification backlog rows=#{size} remaining=#{remaining} elapsed_us=#{elapsed}"
      )

      remaining
    after
      Enum.each(windows, &cleanup_window/1)
    end
  end

  defp unresolved_count(window) do
    assert {:ok, %{terminal?: true, unresolved: count, oldest_unresolved_at: oldest}} =
             FixtureReconciliation.status(window.id)

    assert is_nil(oldest) == (count == 0)
    count
  end

  defp qualify_concurrently(id, now) do
    owner = self()

    workers = for _ <- 1..2, do: spawn_monitor(fn -> run_qualifier(owner, id, now) end)

    backends =
      for {worker, _} <- workers do
        assert_receive {:ready, ^worker, backend}, 2_000
        backend
      end

    assert length(Enum.uniq(backends)) == 2
    for {worker, _} <- workers, do: send(worker, :start)

    for {worker, monitor} <- workers do
      assert_receive {:DOWN, ^monitor, :process, ^worker, :normal}, 2_000
    end
  end

  defp run_qualifier(owner, id, now) do
    Sandbox.unboxed_run(Repo, fn ->
      [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
      send(owner, {:ready, self(), backend})

      receive do
        :start -> assert :ok = FixtureReconciliation.qualify(id, now)
      end
    end)
  end

  defp checkout(product, callback) do
    payer = verified_party()
    if product == :bundle, do: establish_clear_eligibility(payer)
    publish!(product)
    authority = parties(payer, payer)
    quote = quote!(authority, product)
    assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
          HostedCheckoutReceiver.success(conn, fields)

        conn, _ ->
          Plug.Conn.send_resp(conn, 409, "")
      end,
      fn listener, tag ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert_receive {^tag, "POST", "/transaction/initialize", _, _}
        callback.(accepted, payer, reference, tag)
      end
    )
  end

  defp open_window(feed, now) do
    assert {:ok, run} = FixtureReconciliation.open(feed, DateTime.add(now, -60), now, now)
    run
  end

  defp with_window(feed, now, rows, callback) do
    run = open_window(feed, now)

    try do
      assert :ok =
               FixtureReconciliation.read_page(run.id, now, fn _, _, _, 0 ->
                 {:ok, rows, :terminal}
               end)

      observations =
        Ash.read!(Ash.Query.filter(ReconciliationObservation, window_id == ^run.id),
          authorize?: false
        )

      callback.(run.id, observations)
    after
      cleanup_window(run)
    end
  end

  defp cleanup_window(run) do
    id = Ecto.UUID.dump!(run.id)

    Repo.query!(
      """
      DELETE FROM oban_jobs
      WHERE args->'primary_key'->>'id' IN (
        SELECT id::text FROM commerce_reconciliation_observations WHERE window_id = $1
      )
      """,
      [id]
    )

    Repo.query!("DELETE FROM commerce_reconciliation_observations WHERE window_id = $1", [id])
    Repo.query!("DELETE FROM commerce_reconciliation_windows WHERE id = $1", [id])
  end

  defp payments(accepted) do
    Ash.read!(Ash.Query.filter(VerifiedPayment, purchase_id == ^accepted.purchase_id),
      authorize?: false
    )
  end

  defp disputes(payment) do
    Ash.read!(Ash.Query.filter(FixtureDispute, payment_id == ^payment.id), authorize?: false)
  end

  defp refund_receipts(reference) do
    Ash.read!(Ash.Query.filter(FixtureRefundReceipt, reference == ^reference), authorize?: false)
  end

  defp authorize(payer, accepted, payment, component \\ :plan) do
    Commerce.authorize_fixture_refund(
      payer.credentials,
      proof(%{
        scope: :hosted_refund_authorization,
        purchase_id: accepted.purchase_id,
        quote_id: accepted.terms.quote_id,
        payment_id: payment.id,
        transaction_id: payment.fixture_transaction_id,
        payer_id: payer.account_id,
        recipient_id: payer.account_id,
        amount_minor: OfferAdmission.accepted_component_minor(accepted.terms, component),
        currency: "ZAR",
        allocation: component
      })
    )
  end
end
