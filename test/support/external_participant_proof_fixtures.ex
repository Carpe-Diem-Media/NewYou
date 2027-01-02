defmodule NewYou.ExternalParticipantProofFixtures do
  @moduledoc "Shared fictional external participant TEST proof helpers; no runtime authority."
  import ExUnit.Assertions

  alias NewYou.{Commerce, Communications, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Communications.AssessmentReminder
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805

  alias NewYou.Temperament.{
    AssessmentAvailability,
    AssessmentDeliveryHistory,
    AssessmentReport,
    AssessmentResult,
    Attempt,
    Attempts,
    CandidatePackage
  }

  import NewYou.CandidateFixtures
  import NewYou.ExternalAssessmentFixtures

  import NewYou.Proof.DeclarationFixtures,
    only: [rows: 2, contend: 2, contend: 3, contend_at_commit: 2, contend_at_commit: 3]

  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0]

  require Ash.Query

  @registry :external_assessment_participant_receipts
  @denied {:error, :unavailable}

  def external_report_history(p),
    do: Ash.get!(Temperament.AssessmentDeliveryEvidence, p.account_id, authorize?: false)

  def external_dispute_fixture(run), do: external_dispute_fixture("en", 1, run)

  def external_dispute_fixture(locale, count, run) do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      {subject, _} = external_fixture(count)
      register(subject, f.author.id)
      binding = approved(f, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
      p = verified_party()
      assert :ok = NewYou.Commerce.OfferFixtures.establish_clear_eligibility(p)
      purchase = dispute_assessment(p)
      [right] = Enum.filter(rows(PlanRight, p), &(&1.component == :assessment))
      assert right.purchase_id == purchase

      assert {:ok, %{method: method, method_pin: pin}} =
               CandidatePackage.scoring_method(subject, f.author.id)

      entry = %{
        recipient_id: p.account_id,
        purchase_id: purchase,
        payment_id: right.payment_id,
        right_id: right.id,
        author_id: f.author.id,
        binding: binding,
        method_pin: pin,
        locale: locale,
        source_digest: method.locale_digests[locale]
      }

      run.(f, p, binding, entry, right)
    end)
  end

  defp dispute_assessment(p) do
    NewYou.Commerce.OfferFixtures.publish!(:assessment)

    auth =
      NewYou.Commerce.OfferFixtures.parties(NewYou.Commerce.OfferFixtures.verified_party(), p)

    assert {:ok, accepted} =
             Commerce.OfferAdmission.accept(
               auth,
               NewYou.Commerce.OfferFixtures.acceptance(
                 NewYou.Commerce.OfferFixtures.quote!(auth, :assessment)
               )
             )

    id = accepted.purchase_id
    reference = Ecto.UUID.generate()
    transaction = NewYou.Commerce.OfferFixtures.large_provider_id()

    receipt =
      Ash.create!(
        Commerce.HostedPaymentReceipt,
        %{
          source: :verify,
          integration: :voelgoedwinkel,
          digest: :crypto.hash(:sha256, reference),
          requested_reference: reference,
          reference: reference,
          transaction_id: transaction,
          amount_minor: accepted.terms.amount_minor,
          currency: accepted.terms.currency,
          outcome: :succeeded
        },
        action: :receive_evidence,
        authorize?: false
      )

    payment =
      Ash.create!(
        Commerce.VerifiedPayment,
        %{purchase_id: id, provider_receipt_id: receipt.id, provider_transaction_id: transaction},
        action: :apply,
        authorize?: false
      )

    Ash.update!(receipt, %{state: :qualified, classification: :applied},
      action: :classify,
      authorize?: false
    )

    assert :ok =
             Commerce.AssessmentAdmissions.record_payment(
               Ash.get!(Commerce.Purchase, id, authorize?: false),
               :s1_fixture
             )

    source = %{purchase_id: id, payment_id: payment.id}

    consequence =
      Ash.create!(Commerce.PaymentConsequence, Map.put(source, :delivery_kind, :s1_fixture),
        action: :establish,
        authorize?: false
      )

    Ash.create!(
      PlanRight,
      Map.merge(source, %{recipient_id: p.account_id, component: :assessment}),
      action: :grant,
      authorize?: false
    )

    assert :ok = Commerce.AssessmentAdmissions.acknowledge_credit(consequence.id)
    id
  end

  defp dispute_webhook(payment, dispute, status, resolution, key) do
    receipt =
      Ash.get!(Commerce.HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)

    event = %{
      "event" =>
        if(status == "pending", do: "charge.dispute.create", else: "charge.dispute.resolve"),
      "data" => %{
        "id" => dispute,
        "domain" => "test",
        "status" => status,
        "resolution" => resolution,
        "refund_amount" => receipt.amount_minor,
        "currency" => receipt.currency,
        "transaction" => %{
          "id" => payment.provider_transaction_id,
          "domain" => "test",
          "reference" => receipt.reference,
          "amount" => receipt.amount_minor,
          "currency" => receipt.currency
        }
      }
    }

    raw = Jason.encode!(event)
    signature = Base.encode16(:crypto.mac(:hmac, :sha512, key, raw), case: :lower)
    assert :ok = Commerce.HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])
  end

  def qualify_delivery_dispute(dispute_id, payment, provider_id, outcome) do
    require Ash.Query
    previous = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      dispute_webhook(payment, provider_id, "pending", nil, key)
      assert :ok = Commerce.deliver_paystack_dispute(dispute_id)
      disputed = Ash.get!(Commerce.PaystackDisputeCase, dispute_id, authorize?: false)
      assert disputed.qualified_effect == :suspend

      assert %{state: :suspended} =
               Ash.get!(
                 PlanRight,
                 Ash.read_one!(
                   Ash.Query.filter(
                     PlanRight,
                     payment_id == ^payment.id and component == :assessment
                   ),
                   authorize?: false
                 ).id,
                 authorize?: false
               )

      dispute_webhook(payment, provider_id, "resolved", "declined", key)
      current = Ash.get!(Commerce.PaystackDisputeCase, dispute_id, authorize?: false)

      receipt =
        Ash.get!(Commerce.PaystackDisputeReceipt, current.last_receipt_id, authorize?: false)

      authority =
        proof(%{
          scope: :paystack_dispute_terminal_qualification,
          qualification: :controlled_terminal_fixture,
          outcome: outcome,
          payment_id: current.payment_id,
          dispute_id: current.dispute_id,
          receipt_id: receipt.id,
          source: receipt.source,
          provider_status: receipt.provider_status,
          resolution: receipt.resolution,
          component_scope: :payment,
          effect_version: current.effect_version,
          reconcile_version: current.reconcile_version
        })

      assert {:ok, _} =
               Ash.update(
                 current,
                 %{
                   outcome: outcome,
                   evidence_receipt_id: receipt.id,
                   component_scope: :payment,
                   terminal_evidence: %{fields: authority.fields, signature: authority.signature}
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )

      assert :ok = Commerce.deliver_paystack_dispute(dispute_id)
    after
      if previous,
        do: Application.put_env(:new_you, :fixture_webhook_key, previous),
        else: Application.delete_env(:new_you, :fixture_webhook_key)
    end
  end

  def delivery_history(recipient) do
    AssessmentDeliveryHistory
    |> Ash.Query.filter(recipient_id == ^recipient)
    |> Ash.read!(authorize?: false)
  end

  def external_delivery_fields(p, attempt, binding, raw, report, held, operation) do
    %{
      scope: :assessment_external_native_delivery_initial,
      retention_class: :synthetic_minimum_history,
      recipient_id: p.account_id,
      purchase_id: held.purchase_id,
      payment_id: held.payment_id,
      right_id: held.id,
      claim_id: held.claim_id,
      attempt_id: attempt.id,
      result_id: raw.id,
      report_id: report.id,
      operation_id: operation,
      source_digest: raw.source_digest,
      method_digest: raw.method_digest,
      interpretation_digest: report.interpretation_digest,
      language_digest: report.language_digest,
      candidate_id: raw.candidate_id,
      candidate_version: raw.candidate_version,
      candidate_digest: raw.candidate_digest,
      candidate_reviews: binding.reviews,
      method_id: raw.method_id,
      method_version: raw.method_version,
      locale: raw.locale,
      interpretation_id: report.interpretation_id,
      language_version: report.language_version
    }
  end

  def stored_external_report(result_id),
    do:
      AssessmentReport
      |> Ash.Query.filter(result_id == ^result_id)
      |> Ash.read_one!(authorize?: false)

  def ordinary_refund(paid) do
    fields = %{
      scope: :ordinary_assessment_refund_authorization,
      purchase_id: paid.accepted.purchase_id,
      quote_id: paid.accepted.terms.quote_id,
      payment_id: paid.payment.id,
      transaction_id: paid.payment.fixture_transaction_id,
      payer_id: paid.payer.account_id,
      recipient_id: paid.recipient.account_id,
      amount_minor:
        Commerce.OfferAdmission.accepted_component_minor(paid.accepted.terms, :assessment),
      currency: "ZAR",
      allocation: :assessment
    }

    assert {:ok, refund} =
             Commerce.authorize_fixture_refund(paid.payer.credentials, proof(fields))

    assert {:ok, reserved} = Commerce.reserve_fixture_refund(paid.payer.credentials, refund.id)
    reserved
  end

  def cutoff(paid),
    do:
      Ash.get!(Commerce.AssessmentAdmission, paid.accepted.purchase_id, authorize?: false).ordinary_refund_cutoff_at

  def result(attempt),
    do:
      AssessmentResult
      |> Ash.Query.filter(attempt_id == ^attempt.id)
      |> Ash.read_one!(authorize?: false)

  def grant_external(p, entry) do
    register_recipient(p, entry)

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )
  end

  def save_external(p, attempt, revision, option) do
    Temperament.save_external_progress(p.credentials, attempt.id, %{
      binding: attempt.binding,
      locale: attempt.locale,
      revision: revision,
      change: %{"q1" => option}
    })
  end

  def at_attempt(attempt, offset, run) do
    key = {Attempts, :clock}
    previous = Process.get(key)
    Process.put(key, DateTime.add(attempt.deadline, offset, :microsecond))

    try do
      run.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
  end

  def right_revision(right) do
    P805.scalar("SELECT xmin::text FROM entitlements_plan_rights WHERE id = $1", [
      Ecto.UUID.dump!(right.id)
    ])
  end

  def assert_no_delivery(p, entry) do
    assert %{status: :none} =
             Ash.get!(NewYou.Temperament.AssessmentDeliveryEvidence, p.account_id,
               authorize?: false
             )

    assert %{ordinary_refund_cutoff_at: nil} =
             Ash.get!(NewYou.Commerce.AssessmentAdmission, entry.purchase_id, authorize?: false)

    assert_warning_no_native_delivery(p, entry)

    ids = Enum.map(rows(Attempt, p), & &1.id)

    refute NewYou.Temperament.AssessmentResult
           |> Ash.Query.filter(attempt_id in ^ids)
           |> Ash.exists?(authorize?: false)
  end

  def external_submit_expiry_context(paid, binding, entry, right, locale) do
    p = paid.recipient
    grant_external(p, entry)
    assert {:ok, a} = Temperament.start_external_attempt(p.credentials, locale, uuid())
    assert {:ok, %{revision: 1}} = save_external(p, a, 0, "o1")

    assert {:ok, %{revision: 2, answers: %{"q1" => "o1", "q2" => "o2"}}} =
             Temperament.save_external_progress(p.credentials, a.id, %{
               binding: binding,
               locale: locale,
               revision: 1,
               change: %{"q2" => "o2"}
             })

    [active] = rows(Attempt, p)
    held = reload(right)
    assert is_binary(held.claim_id) and held.claim_id == active.claim_id
    request = %{binding: binding, locale: locale, revision: 2, operation_id: uuid()}
    assert @denied = Temperament.submit_attempt(p.credentials, a.id, request)
    assert @denied = Temperament.recover_submission(p.credentials, a.id)
    assert is_nil(cutoff(paid)) and is_nil(result(a))

    %{
      p: p,
      paid: paid,
      entry: entry,
      right: right,
      held: held,
      right_version: right_revision(right),
      active: active,
      a: a,
      request: request
    }
  end

  def timely_external_submit(context) do
    at_attempt(context.a, -1, fn ->
      Temperament.submit_external_attempt(
        context.p.credentials,
        context.a.id,
        context.request
      )
    end)
  end

  def boundary_external_expire(context) do
    at_attempt(context.a, 0, fn ->
      Temperament.expire_external_attempt(context.p.credentials, context.a.id)
    end)
  end

  def assert_integrated_submit_expiry(:submit_first, submit, expire, context) do
    assert {{:ok, receipt}, @denied} = contend(submit, expire)
    assert %{state: :accepted_pending, operation_id: operation, revision: 2} = receipt
    assert operation == context.request.operation_id
    assert receipt.accepted_at == DateTime.add(context.a.deadline, -1, :microsecond)
    assert cutoff(context.paid) == receipt.accepted_at
    assert [frozen] = rows(Attempt, context.p)

    assert frozen.state == :active and frozen.accepted_at == receipt.accepted_at
    assert frozen.claim_id == context.held.claim_id and frozen.frozen_revision == 2
    assert frozen.frozen_candidate_digest == context.request.binding.digest
    assert frozen.frozen_method_digest == context.entry.method_pin.digest
    assert frozen.frozen_source_digest == context.entry.source_digest
    assert frozen.answers == context.active.answers and frozen.deadline == context.active.deadline
    assert reload(context.right) == context.held
    assert right_revision(context.right) == context.right_version
    assert is_nil(result(context.a))

    # A fresh connection can acknowledge the same committed acceptance after
    # the deadline, but ordinary expiry must never release its obligation.
    assert {:ok, ^receipt} =
             P805.independent_fixture_task(fn ->
               at_attempt(context.a, 1, fn ->
                 Temperament.submit_external_attempt(
                   context.p.credentials,
                   context.a.id,
                   context.request
                 )
               end)
             end)
             |> Task.await(15_000)

    at_attempt(context.a, 1, fn ->
      assert @denied = Temperament.expire_external_attempt(context.p.credentials, context.a.id)
      assert @denied = Attempts.expire(context.a.id)

      assert @denied =
               Temperament.submit_external_attempt(
                 context.p.credentials,
                 context.a.id,
                 %{context.request | operation_id: uuid()}
               )

      assert {:ok, %{state: :result_prepared}} =
               Temperament.recover_external_submission(context.p.credentials, context.a.id)

      actual = result(context.a)
      assert actual.submission_operation_id == context.request.operation_id
      assert actual.accepted_at == receipt.accepted_at
      assert actual.method_digest == context.entry.method_pin.digest
      assert actual.source_digest == context.entry.source_digest
      assert actual.locale == context.a.locale

      assert actual.projection == %{
               "raw" => %{"axis_w" => 1, "axis_x" => 1, "axis_y" => 0, "axis_z" => 0},
               "fractions" => %{
                 "axis_w" => [1, 2],
                 "axis_x" => [1, 2],
                 "axis_y" => [0, 2],
                 "axis_z" => [0, 2]
               },
               "rank_groups" => [["axis_w", "axis_x"], ["axis_y", "axis_z"]]
             }

      assert {:ok, %{state: :result_prepared}} =
               Temperament.recover_external_submission(context.p.credentials, context.a.id)

      assert result(context.a) == actual
      assert [^frozen] = rows(Attempt, context.p)
      assert reload(context.right) == context.held
      assert right_revision(context.right) == context.right_version
      assert cutoff(context.paid) == receipt.accepted_at

      assert %{status: :none} =
               Ash.get!(NewYou.Temperament.AssessmentDeliveryEvidence, context.p.account_id,
                 authorize?: false
               )
    end)
  end

  def assert_integrated_submit_expiry(:expiry_first, submit, expire, context) do
    assert {{:ok, :expired}, @denied} = contend(expire, submit)
    assert_expired_without_acceptance(context)

    at_attempt(context.a, 1, fn ->
      assert @denied =
               Temperament.submit_external_attempt(
                 context.p.credentials,
                 context.a.id,
                 context.request
               )

      assert @denied =
               Temperament.recover_external_submission(context.p.credentials, context.a.id)

      assert {:ok, :expired} =
               Temperament.expire_external_attempt(context.p.credentials, context.a.id)

      assert {:ok, b} =
               Temperament.start_external_attempt(
                 context.p.credentials,
                 context.a.locale,
                 uuid()
               )

      assert b.id != context.a.id
      assert @denied = Temperament.expire_external_attempt(context.p.credentials, context.a.id)

      assert @denied =
               Temperament.submit_external_attempt(
                 context.p.credentials,
                 context.a.id,
                 context.request
               )

      assert reload(context.right) == context.right
      assert {:ok, _} = save_external(context.p, b, 0, "o2")
      successor = reload(context.right)
      assert successor.id == context.right.id
      assert is_binary(successor.claim_id) and successor.claim_id != context.held.claim_id
      assert @denied = Temperament.expire_external_attempt(context.p.credentials, context.a.id)

      assert @denied =
               Temperament.submit_external_attempt(
                 context.p.credentials,
                 context.a.id,
                 context.request
               )

      assert @denied =
               Temperament.recover_external_submission(context.p.credentials, context.a.id)

      assert reload(context.right) == successor
      assert_no_delivery(context.p, context.entry)
    end)
  end

  def assert_expired_without_acceptance(context) do
    assert [%{state: :expired, accepted_at: nil, submission_operation_id: nil} = terminal] =
             rows(Attempt, context.p)

    assert terminal.id == context.a.id and terminal.claim_id == context.held.claim_id

    assert terminal.answers == context.active.answers and
             terminal.deadline == context.active.deadline

    assert Enum.all?(
             Map.take(terminal, [
               :frozen_revision,
               :frozen_candidate_digest,
               :frozen_method_id,
               :frozen_method_version,
               :frozen_method_digest,
               :frozen_source_digest
             ]),
             fn {_, value} -> is_nil(value) end
           )

    assert reload(context.right) == context.right
    assert is_nil(cutoff(context.paid)) and is_nil(result(context.a))
  end

  def hold_warning_boundary(:owner_lock, recipient) do
    Ash.get!(NewYou.Privacy.SyntheticDeletionScope, recipient,
      lock: :for_update,
      authorize?: false
    )
  end

  def hold_warning_boundary(:receipt_write_lock, _recipient) do
    # SHARE ROW EXCLUSIVE allows the existing receipt lookup (AccessShare),
    # but blocks the subsequent insert until after the authoritative deadline.
    NewYou.Repo.query!(
      "LOCK TABLE communications_assessment_reminders IN SHARE ROW EXCLUSIVE MODE"
    )
  end

  def hold_warning_boundary(:receipt_read_lock, _recipient) do
    NewYou.Repo.query!("LOCK TABLE communications_assessment_reminders IN ACCESS EXCLUSIVE MODE")
  end

  def shift_warning_deadline(id, deadline) do
    NewYou.Repo.query!(
      "UPDATE temperament_attempts SET started_at=$1, warning_at=$2, deadline=$3 WHERE id=$4",
      [
        DateTime.add(deadline, -720, :hour),
        DateTime.add(deadline, -48, :hour),
        deadline,
        Ecto.UUID.dump!(id)
      ]
    )
  end

  def warning_fields(row, entry) do
    %{
      scope: :external_assessment_warning,
      attempt_id: row.id,
      claim_id: row.claim_id,
      warning_at_us: DateTime.to_unix(row.warning_at, :microsecond),
      deadline_us: DateTime.to_unix(row.deadline, :microsecond),
      recipient_receipt: entry
    }
  end

  def warning_receipt(id),
    do: Ash.get!(AssessmentReminder, id, authorize?: false, error?: false)

  def warning_receipt_revision(id) do
    P805.scalar(
      "SELECT xmin::text FROM communications_assessment_reminders WHERE attempt_id = $1",
      [
        Ecto.UUID.dump!(id)
      ]
    )
  end

  def at_warning(row, offset, run) do
    key = {Attempts, :clock}
    previous = Process.get(key)
    Process.put(key, DateTime.add(row.warning_at, offset, :microsecond))

    try do
      run.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
  end

  def assert_warning_no_native_delivery(p, entry) do
    assert delivery_history(p.account_id) == []
    right = Ash.get!(PlanRight, entry.right_id, authorize?: false)
    assert is_nil(right.consumed_delivery_id) and is_nil(right.consumed_at)

    refute AssessmentAvailability
           |> Ash.Query.filter(recipient_id == ^p.account_id)
           |> Ash.exists?(authorize?: false)
  end

  def assert_hidden_warning(context, signed) do
    assert @denied = Communications.execute_external_assessment_warning(signed)

    assert @denied =
             Communications.external_assessment_warning(context.p.credentials, context.a.id)

    assert @denied = Communications.execute_assessment_warning(context.a.id)
    assert @denied = Communications.assessment_warning(context.p.credentials, context.a.id)
  end

  def warning_delivery_availabilities(context) do
    AssessmentAvailability
    |> Ash.Query.filter(recipient_id == ^context.p.account_id)
    |> Ash.read!(authorize?: false)
  end

  def suppress_attention(:purpose, p),
    do:
      SyntheticSuppression.withdraw_attempts(
        proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
      )

  def suppress_attention(:deletion, p),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: p.account_id})
      )

  def fixture(locale, run), do: fixture(locale, 1, run)

  def fixture(locale, count, run) do
    w625_source_fixture(locale, count, run, fn next ->
      PaidFixtureBundle.with_checkout_bundle(locale, fn paid ->
        assert paid.recipient == paid.payer
        next.(paid)
      end)
    end)
  end

  def expiry_distinct_payer_fixture(run) do
    w625_source_fixture("en", 1, run, fn next ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        refute paid.recipient.account_id == paid.payer.account_id
        next.(paid)
      end)
    end)
  end

  def w625_source_fixture(locale, count, run, with_payment) do
    P805.with_credential_fixture(fn ->
      external_source_fixture(locale, count, run, with_payment)
    end)
  end

  def external_source_fixture(locale, count, run, with_payment) do
    f = with_publisher(parties())
    {subject, _} = external_fixture(count)
    register(subject, f.author.id)
    binding = approved(f, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, f.author.id)

    with_payment.(fn paid ->
      p = paid.recipient
      [right] = Enum.filter(rows(PlanRight, p), &(&1.component == :assessment))
      assert right.purchase_id == paid.accepted.purchase_id
      assert right.payment_id == paid.payment.id
      assert right.state == :held_unconsumed and is_nil(right.claim_id)

      assert {:ok, %{method: method, method_pin: pin}} =
               CandidatePackage.scoring_method(subject, f.author.id)

      entry = %{
        recipient_id: p.account_id,
        purchase_id: right.purchase_id,
        payment_id: right.payment_id,
        right_id: right.id,
        author_id: f.author.id,
        binding: binding,
        method_pin: pin,
        locale: locale,
        source_digest: method.locale_digests[locale]
      }

      run.(f, paid, subject, binding, entry, right)
    end)
  end

  def opposite("en"), do: "af"

  def opposite("af"), do: "en"

  def register_recipient(p, entry),
    do: Application.put_env(:new_you, @registry, %{p.account_id => entry})

  def reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)

  def uuid, do: Ecto.UUID.generate()
end
