defmodule NewYou.Commerce.FixtureReconciliationEffectTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Entitlements, Repo}

  alias NewYou.Commerce.{
    FixtureDispute,
    FixtureDisputeReceipt,
    FixtureCommercialCases,
    FixtureCorrectionSource,
    FixtureReconciliation,
    FixtureRefund,
    FixtureRefundReceipt,
    HostedCheckout,
    HostedCheckoutReceiver,
    HostedDispatch,
    HostedPaymentEvidence,
    HostedPaymentReceipt,
    OfferAdmission,
    Purchase,
    ReconciliationObservation,
    VerifiedPayment
  }

  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{FreshMix, P805, P815Port}

  import ExUnit.CaptureLog
  import NewYou.Commerce.OfferFixtures
  require Ash.Query

  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
  @evidence %{"provider" => "paystack", "integration" => "local_fixture", "environment" => "test"}
  @amount 39_900

  test "an identifiable unsupported dispute resolves from later exact owner evidence" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, _payer, reference, _tag ->
        now = DateTime.utc_now()
        transaction = large_provider_id()
        row = payment_row(reference, transaction)

        with_window(:payment, now, [row], fn _, [observation] ->
          assert :ok = FixtureReconciliation.qualify(observation.id, observation.due_at)
        end)

        assert [collection] = payments(accepted)
        supported = dispute_row(reference, transaction, large_provider_id(), 4, "contested")
        unknown = %{supported | "outcome" => "future-status"}

        with_window(:dispute, now, [unknown], fn window, [original] ->
          assert %{payload: %{"outcome" => "unknown"}, due_at: %DateTime{}} = original
          assert :ok = FixtureReconciliation.qualify(original.id, original.due_at)
          assert [] = disputes(collection)
          assert {:ok, %{unresolved: 1}} = FixtureReconciliation.status(window)

          with_window(:dispute, now, [supported], fn _, [observation] ->
            assert :ok = FixtureReconciliation.qualify(observation.id, observation.due_at)
          end)

          assert [%{state: :contested, revision: 4, effect_version: 1}] = disputes(collection)
          assert :ok = FixtureReconciliation.qualify(original.id, DateTime.add(now, 600))
          recovered = Ash.get!(ReconciliationObservation, original.id, authorize?: false)
          assert recovered.payload == original.payload
          assert recovered.digest == original.digest
          assert {:ok, %{unresolved: 0, complete?: true}} = FixtureReconciliation.status(window)
          assert_dispute_discovery_denials(unknown, now)
        end)
      end)
    end)
  end

  defp assert_dispute_discovery_denials(unknown, now) do
    wrong_scope = %{unknown | "scope" => "foreign_dispute_feed"}
    foreign_ref = %{unknown | "reference" => String.duplicate("0", 32)}
    later_revision = %{unknown | "revision" => 5}

    with_window(:dispute, now, [wrong_scope], fn id, [row] ->
      assert %{payload: nil, due_at: nil, reason: :invalid_observation} = row
      assert {:ok, %{complete?: false, unresolved: 1}} = FixtureReconciliation.status(id)
    end)

    for denied <- [foreign_ref, later_revision] do
      with_window(:dispute, now, [denied], fn id, [row] ->
        assert :ok = FixtureReconciliation.qualify(row.id, row.due_at)
        assert {:ok, %{complete?: false, unresolved: 1}} = FixtureReconciliation.status(id)
      end)
    end
  end

  test "owner failure, denied evidence and retries keep references out of logs and telemetry" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, _payer, reference, _tag ->
        now = DateTime.add(DateTime.utc_now(), -180)
        row = payment_row(reference, large_provider_id())
        denied = %{row | "amount" => @amount + 1}

        capture_reconciliation_redaction([row["reference"], row["id"]], fn ->
          assert_denied_discovery(accepted, denied, now)
          assert_owner_retry(accepted, row, now)
        end)
      end)
    end)
  end

  defp assert_denied_discovery(accepted, row, now) do
    with_window(:payment, now, [row], fn window, [observation] ->
      assert :ok = FixtureReconciliation.qualify(observation.id, observation.due_at)
      assert [] = payments(accepted)
      assert {:ok, %{unresolved: 1, complete?: false}} = FixtureReconciliation.status(window)
      retry = read_observation(observation.id)
      assert retry.reason == :owner_unresolved
      assert :ok = FixtureReconciliation.qualify(retry.id, retry.due_at)
      assert [] = payments(accepted)
    end)
  end

  defp assert_owner_retry(accepted, row, now) do
    with_window(:payment, now, [row], fn window, [original] ->
      P805.with_rejected_insert("commerce_hosted_payment_receipts", fn reached? ->
        assert :ok = FixtureReconciliation.qualify(original.id, original.due_at)
        assert reached?.()
      end)

      assert [] = payments(accepted)

      assert %{attempts: 1, reason: :owner_failure, due_at: retry_at, digest: digest} =
               read_observation(original.id)

      assert digest == original.digest
      assert DateTime.diff(retry_at, original.due_at) >= 30

      assert %{failure: 0, discard: 0, queues_not_drained: []} =
               AshOban.Test.schedule_and_run_triggers({ReconciliationObservation, :qualify})

      assert [_payment] = payments(accepted)
      assert {:ok, %{complete?: true}} = FixtureReconciliation.status(window)
    end)
  end

  defp capture_reconciliation_redaction(needles, callback) do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:new_you, :repo, :query],
          [:new_you, :commerce, :fixture_payment, :classification],
          [:new_you, :commerce, :fixture_reconciliation, :checkpoint]
        ],
        &__MODULE__.reject_restricted_event/4,
        {self(), needles}
      )

    try do
      log = capture_log(callback)
      Enum.each(needles, fn needle -> refute log =~ needle end)
      refute_received {:restricted_reconciliation_event, _, _, _}
    after
      :telemetry.detach(handler)
    end
  end

  def reject_restricted_event(event, _measurements, metadata, {owner, needles}) do
    keys =
      for {key, value} <- metadata,
          :binary.match(:erlang.term_to_binary(value), needles) != :nomatch,
          do: key

    if keys != [] do
      send(owner, {:restricted_reconciliation_event, event, metadata[:source], keys})
    end
  end

  test "processed historical refund remains bound after repricing, withdrawal and restart" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, payer, reference, tag ->
        now = DateTime.utc_now()
        transaction = large_provider_id()

        with_window(:payment, now, [payment_row(reference, transaction)], fn _, [row] ->
          assert :ok = FixtureReconciliation.qualify(row.id, row.due_at)
        end)

        assert [payment] = payments(accepted)
        refund = claim_refund(payer, accepted, payment, tag)

        row =
          Map.merge(@evidence, %{
            "id" => large_provider_id(),
            "reference" => refund.reference,
            "transaction" => transaction,
            "amount" => refund.amount_minor,
            "currency" => "ZAR",
            "status" => "processed"
          })

        with_window(:refund, now, [row], fn _, [observation] ->
          assert :ok = FixtureReconciliation.qualify(observation.id, observation.due_at)
        end)

        assert %{state: :processed} = Ash.get!(FixtureRefund, refund.id, authorize?: false)
        replacement = publish!(:plan, %{amount_minor: 40_900, plan_list_minor: 40_900})
        assert {:ok, _} = Commerce.OfferCatalogue.withdraw(withdrawal(replacement))

        {program, args} =
          FreshMix.command([
            "run",
            "--no-compile",
            "test/proof/well211_refund_history_restart.exs"
          ])

        input =
          Jason.encode!(%{
            purchase_id: accepted.purchase_id,
            quote_id: accepted.terms.quote_id,
            price_version: accepted.terms.price_version,
            disclosure_id: accepted.terms.disclosure_id,
            refund_id: refund.id,
            component: :plan,
            amount: refund.amount_minor
          })

        assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
                 P815Port.run(program, args, input, 60_000)
      end)
    end)
  end

  test "fresh BEAMs recover staged payment, dispute and refund effects on the same financial source" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, payer, reference, tag ->
        now = DateTime.utc_now()
        transaction = large_provider_id()
        row = payment_row(reference, transaction)

        with_window(:payment, now, [row], fn window, [observation] ->
          assert [] == payments(accepted)
          restart_effect(observation, "grant", accepted.purchase_id)
          assert {:ok, %{complete?: true}} = FixtureReconciliation.status(window)
          assert [payment] = payments(accepted)
          assert payment.fixture_transaction_id == transaction
          assert {:ok, [grant_id]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert [%{id: right_id, state: :held_unconsumed}] = rights(payment)

          restart_effect(observation, "acknowledge", grant_id)
          assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert [^payment] = payments(accepted)
          assert [%{id: ^right_id, state: :held_unconsumed}] = rights(payment)

          refund = claim_refund(payer, accepted, payment, tag)
          reconcile_dispute_loss(payment, reference, transaction, now, right_id)
          reconcile_claimed_refund(refund, now)
          assert [%{id: ^right_id, state: :ended}] = rights(payment)
          assert [^payment] = payments(accepted)
        end)
      end)
    end)
  end

  test "fresh discovery replay after deletion cannot reconstruct a right that was never delivered" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, payer, reference, _tag ->
        now = DateTime.utc_now()
        row = payment_row(reference, large_provider_id())

        with_window(:payment, now, [row], fn _, [observation] ->
          restart_effect(observation, "none", accepted.purchase_id)
          assert [payment] = payments(accepted)
          assert {:ok, [grant_id]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          assert [] == rights(payment)

          assert :ok =
                   SyntheticSuppression.suppress(
                     proof(%{scope: :completed_deletion, subject_id: payer.account_id})
                   )

          with_window(:payment, now, [row], fn _, [replay] ->
            restart_effect(replay, "withheld", grant_id)
            assert [] == rights(payment)
            assert [^payment] = payments(accepted)
          end)
        end)
      end)
    end)
  end

  defp reconcile_dispute_loss(payment, reference, transaction, now, right_id) do
    key = large_provider_id()
    contested = dispute_row(reference, transaction, key, 1, "contested")
    lost = dispute_row(reference, transaction, key, 2, "lost")
    restored = dispute_row(reference, transaction, key, 1, "restored")

    assert %{id: case_id, state: :contested, effect_version: 1, acknowledged_version: 1} =
             restart_dispute(payment, contested, now)

    assert [%{id: ^right_id, state: :suspended}] = rights(payment)

    assert %{id: ^case_id, state: :lost, effect_version: 2, acknowledged_version: 2} =
             restart_dispute(payment, lost, now)

    assert [%{id: ^right_id, state: :ended}] = rights(payment)

    assert %{id: ^case_id, state: :lost, effect_version: 3, acknowledged_version: 3} =
             final =
             restart_dispute(payment, restored, now)

    assert ^final = restart_dispute(payment, restored, now)
    assert [%{id: ^right_id, state: :ended}] = rights(payment)
  end

  defp restart_dispute(payment, row, now) do
    with_window(:dispute, now, [row], fn _, [observation] ->
      restart_effect(observation, "dispute", payment.id)
    end)

    assert [dispute] = disputes(payment)
    dispute
  end

  defp claim_refund(payer, accepted, payment, tag) do
    assert {:ok, owed} = authorize(payer, accepted, payment)
    assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, owed.id)
    assert {:ok, claim} = Commerce.dispatch_fixture_refund(payer.credentials, owed.id)
    assert_receive {^tag, "POST", "/refund", _, _}
    claim
  end

  defp reconcile_claimed_refund(refund, now) do
    row =
      Map.merge(@evidence, %{
        "id" => large_provider_id(),
        "reference" => refund.reference,
        "transaction" => refund.transaction_id,
        "amount" => refund.amount_minor,
        "currency" => refund.currency,
        "status" => "processed"
      })

    id = refund.id

    with_window(:refund, now, [row], fn window, [observation] ->
      restart_effect(observation, "refund", id)
      assert {:ok, %{complete?: true}} = FixtureReconciliation.status(window)

      assert %{
               state: :processed,
               claim_id: claim_id,
               processed_receipt_id: receipt_id,
               acknowledged_at: %DateTime{}
             } =
               settled =
               Ash.get!(FixtureRefund, id, authorize?: false)

      assert claim_id == refund.claim_id
      assert [%{id: ^receipt_id, source: :discovery}] = refund_receipts(refund.reference)

      restart_effect(observation, "refund", id)
      assert ^settled = Ash.get!(FixtureRefund, id, authorize?: false)
    end)
  end

  defp rights(payment) do
    Ash.read!(Ash.Query.filter(Entitlements.PlanRight, payment_id == ^payment.id),
      authorize?: false
    )
  end

  defp restart_effect(observation, effect, source_id) do
    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well235_reconciliation_restart.exs"])

    input = Jason.encode!(%{observation_id: observation.id, effect: effect, source_id: source_id})

    assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
             P815Port.run(program, args, input, 60_000)
  end

  test "distinct discovery evidence converges on one original payment and consequence" do
    P805.with_fixture(fn ->
      checkout(:plan, fn accepted, _payer, reference, _tag ->
        now = DateTime.utc_now()
        transaction = large_provider_id()
        row = payment_row(reference, transaction)
        equivalent = %{row | "id" => String.to_integer(transaction)}

        with_window(:payment, now, [row], fn first, [a] ->
          with_window(:payment, now, [equivalent], fn second, [b] ->
            refute a.id == b.id
            refute a.digest == b.digest
            assert a.payload == b.payload

            operations =
              Enum.map([a, b], fn row ->
                fn -> FixtureReconciliation.qualify(row.id, row.due_at) end
              end)

            race_purchase_qualification(accepted.purchase_id, operations)
            assert {:ok, %{complete?: true}} = FixtureReconciliation.status(first)
            assert {:ok, %{complete?: true}} = FixtureReconciliation.status(second)
            assert [%{fixture_transaction_id: ^transaction}] = payments(accepted)
            assert {:ok, [_one]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
          end)
        end)
      end)
    end)
  end

  for ingress <- [:webhook, :verify] do
    test "discovery and #{ingress} contend on one Commerce purchase through independent connections" do
      ingress = unquote(ingress)
      transaction = large_provider_id()

      P805.with_fixture(fn ->
        checkout(
          :plan,
          fn accepted, payer, reference, tag ->
            row = payment_row(reference, transaction)
            now = DateTime.utc_now()
            apply_ingress = prepare_ingress(ingress, accepted, row)

            with_window(:payment, now, [row], fn window, [observation] ->
              apply_discovery = fn ->
                FixtureReconciliation.qualify(observation.id, observation.due_at)
              end

              race_purchase_qualification(accepted.purchase_id, [apply_ingress, apply_discovery])

              assert {:ok, %{complete?: true, unresolved: 0}} =
                       FixtureReconciliation.status(window)

              assert_ingress_read(ingress, tag, reference)

              receipts =
                Ash.read!(Ash.Query.filter(HostedPaymentReceipt, reference == ^reference),
                  authorize?: false
                )

              assert MapSet.new(receipts, &{&1.source, &1.state}) ==
                       MapSet.new([{ingress, :qualified}, {:discovery, :qualified}])

              assert length(receipts) == 2

              assert [%{id: payment_id, fixture_transaction_id: ^transaction}] =
                       payments(accepted)

              assert {:ok, [grant]} =
                       Commerce.open_plan_payment_consequences(accepted.purchase_id)

              assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(grant)
              assert {:ok, %{id: ^right_id}} = Commerce.deliver_plan_payment_consequence(grant)

              assert {:ok, [%{id: ^right_id, payment_id: ^payment_id}]} =
                       Entitlements.plan_rights(payer.credentials)
            end)
          end,
          transaction
        )
      end)
    end
  end

  defp assert_ingress_read(:verify, tag, reference) do
    path = "/transaction/verify/" <> reference
    assert_receive {^tag, "GET", ^path, _, _}
  end

  defp assert_ingress_read(:webhook, _tag, _reference), do: :ok

  defp prepare_ingress(:webhook, _accepted, row) do
    key = :crypto.strong_rand_bytes(32)
    previous = Application.get_env(:new_you, :fixture_webhook_key)
    raw = Jason.encode!(%{"event" => "charge.success", "data" => row})
    digest = :crypto.hash(:sha256, raw)
    P805.track_webhook_receipt_digest(digest)
    signature = Base.encode16(:crypto.mac(:hmac, :sha512, key, raw), case: :lower)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      assert :ok = HostedPaymentEvidence.ingest(raw, [signature])
    after
      if previous,
        do: Application.put_env(:new_you, :fixture_webhook_key, previous),
        else: Application.delete_env(:new_you, :fixture_webhook_key)
    end

    receipt =
      Ash.read_one!(
        Ash.Query.filter(HostedPaymentReceipt, source == :webhook and digest == ^digest),
        authorize?: false
      )

    fn -> Commerce.apply_hosted_payment_evidence(receipt.id) end
  end

  defp prepare_ingress(:verify, accepted, _row) do
    Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)
    |> Ash.update!(%{verify_after: DateTime.add(DateTime.utc_now(), -1)},
      action: :defer_verify,
      authorize?: false
    )

    fn -> HostedPaymentEvidence.verify_due(accepted.attempt_id) end
  end

  defp race_purchase_qualification(purchase_id, operations) do
    parent = self()

    assert {:ok, contenders} =
             Repo.transaction(fn ->
               assert {:ok, %Commerce.Purchase{}} =
                        Commerce.FixtureCorrectionSource.lock_purchase(purchase_id)

               [[blocker]] = Repo.query!("SELECT pg_backend_pid()").rows
               contenders = Enum.map(operations, &start_contender(parent, &1))
               connections = Enum.map(contenders, &checked_out_connection/1)
               assert Enum.uniq(connections) == connections
               refute blocker in connections
               Enum.each(contenders, fn {pid, _} -> send(pid, :qualify) end)

               {elapsed, :ok} = :timer.tc(fn -> await_pg_locks(connections, blocker, 100) end)

               IO.puts(
                 "WELL235 owner contention blocked_workers=#{length(connections)} observed_us=#{elapsed}"
               )

               contenders
             end)

    for {worker, monitor} <- contenders do
      assert_receive {:DOWN, ^monitor, :process, ^worker, :normal}, 5_000
    end
  end

  defp start_contender(parent, operation) do
    spawn_monitor(fn -> contender(parent, operation) end)
  end

  defp contender(parent, operation) do
    started = System.monotonic_time(:microsecond)

    Sandbox.unboxed_run(Repo, fn ->
      [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
      send(parent, {:checked_out, self(), backend, System.monotonic_time(:microsecond) - started})

      receive do
        :qualify -> assert :ok = operation.()
      end
    end)
  end

  defp checked_out_connection({worker, _}) do
    assert_receive {:checked_out, ^worker, backend, elapsed}, 5_000
    IO.puts("WELL235 owner pool checkout_and_probe_us=#{elapsed}")
    backend
  end

  defp await_pg_locks(connections, blocker, attempts) do
    assert attempts > 0, "both workers must wait on the same owning SQL row"

    result =
      Repo.query!(
        """
        WITH RECURSIVE waiting(root, pid) AS (
          SELECT pid, pid FROM unnest($1::integer[]) AS origin(pid)
          UNION
          SELECT waiting.root, upstream.pid
          FROM waiting
          CROSS JOIN LATERAL unnest(pg_blocking_pids(waiting.pid)) AS upstream(pid)
        )
        SELECT count(DISTINCT root) = cardinality($1::integer[]) FROM waiting WHERE pid = $2
        """,
        [connections, blocker]
      )

    case result.rows do
      [[true]] ->
        :ok

      [[false]] ->
        Process.sleep(20)
        await_pg_locks(connections, blocker, attempts - 1)
    end
  end

  defp payment_row(reference, transaction) do
    Map.merge(@evidence, %{
      "id" => transaction,
      "reference" => reference,
      "amount" => @amount,
      "currency" => "ZAR",
      "status" => "success"
    })
  end

  defp dispute_row(reference, transaction, dispute, revision, outcome) do
    %{
      "id" => dispute,
      "reference" => reference,
      "transaction" => transaction,
      "amount" => @amount,
      "currency" => "ZAR",
      "scope" => "newyou_dispute_fixture",
      "revision" => revision,
      "outcome" => outcome
    }
  end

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

            assert {:ok, :ok} =
                     Ash.transact(Purchase, fn ->
                       {:ok, purchase} =
                         FixtureCorrectionSource.lock_purchase(accepted.purchase_id)

                       FixtureCommercialCases.operator_mutation_allowed_locked(
                         purchase,
                         collection.id
                       )
                     end)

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

  defp checkout(product, callback, verify_transaction \\ nil) do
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

        %{method: "GET", path_info: ["transaction", "verify", ^reference]} = conn, _
        when is_binary(verify_transaction) ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: payment_row(reference, verify_transaction)
          })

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

      observations = read_observations(run.id)

      callback.(run.id, observations)
    after
      cleanup_window(run)
    end
  end

  # Assertions inspect persisted evidence. Keep those direct reads out of
  # telemetry capture so it measures the callable reconciliation boundary.
  defp read_observation(id) do
    Repo.without_query_telemetry(fn ->
      Ash.get!(ReconciliationObservation, id, authorize?: false)
    end)
  end

  defp read_observations(window_id) do
    Repo.without_query_telemetry(fn ->
      Ash.read!(Ash.Query.filter(ReconciliationObservation, window_id == ^window_id),
        authorize?: false
      )
    end)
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
    Repo.without_query_telemetry(fn ->
      Ash.read!(Ash.Query.filter(VerifiedPayment, purchase_id == ^accepted.purchase_id),
        authorize?: false
      )
    end)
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
