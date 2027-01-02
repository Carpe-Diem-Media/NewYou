defmodule NewYou.Temperament.ExternalAssessmentDisputedCustodyTest do
  use ExUnit.Case, async: false
  alias NewYou.{Commerce, Temperament}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805

  alias NewYou.Temperament.{
    AssessmentAvailability,
    AssessmentDeliveryHistory,
    AssessmentResult,
    Attempt,
    Attempts,
    CandidatePackage
  }

  import NewYou.CandidateFixtures, only: [approved: 2, parties: 0, with_publisher: 1]
  import NewYou.ExternalAssessmentFixtures, only: [external_fixture: 1, register: 2]

  import NewYou.Proof.DeclarationFixtures,
    only: [rows: 2, contend: 2, contend_at_commit: 3]

  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0, uuid: 0]
  require Ash.Query
  @source :external_assessment_source_receipts
  @registry :external_assessment_participant_receipts
  @denied {:error, :unavailable}

  setup do
    keys = [@source, @registry, :fixture_webhook_key]
    previous = Enum.map(keys, &{&1, Application.fetch_env(:new_you, &1)})
    Enum.each(keys, &Application.delete_env(:new_you, &1))

    on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end)

    :ok
  end

  defp with_context(locale, run) do
    external_dispute_fixture(locale, 2, fn f, p, binding, entry, right ->
      paid = %{recipient: p, accepted: %{purchase_id: right.purchase_id}}
      context = external_submit_expiry_context(paid, binding, entry, right, locale)
      payment = Ash.get!(Commerce.VerifiedPayment, right.payment_id, authorize?: false)
      provider_id = Commerce.OfferFixtures.large_provider_id()
      key = :crypto.strong_rand_bytes(32)
      Application.put_env(:new_you, :fixture_webhook_key, key)
      run.(f, binding, context, payment, provider_id, key)
    end)
  end

  defp admit(payment, provider_id) do
    assert {:ok, case_id} =
             Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

    case_id
  end

  defp observed(case_id, payment, provider_id, key) do
    dispute_webhook(payment, provider_id, "pending", nil, key)
    row = case_row(case_id)

    assert %{
             state: :contested,
             qualified_effect: :suspend,
             reconcile_version: 1,
             effect_version: 1,
             acknowledged_version: 0
           } = row

    row
  end

  defp suspended(case_id, context) do
    assert :ok = Commerce.deliver_paystack_dispute(case_id)
    case_row = case_row(case_id)

    assert %{
             state: :contested,
             qualified_effect: :suspend,
             reconcile_version: 1,
             effect_version: 1,
             acknowledged_version: 1
           } = case_row

    receipt =
      Ash.get!(Commerce.PaystackDisputeReceipt, case_row.last_receipt_id, authorize?: false)

    assert %{state: :qualified, applied_version: 1} = receipt
    right = reload(context.right)
    assert %{state: :suspended, consumed_delivery_id: nil, consumed_at: nil} = right
    assert right.claim_id == context.held.claim_id
    %{case: case_row, receipt: receipt, right: right, right_version: right_revision(right)}
  end

  defp case_row(id), do: Ash.get!(Commerce.PaystackDisputeCase, id, authorize?: false)

  defp qualified(context, payment, provider_id, key) do
    id = admit(payment, provider_id)
    observed(id, payment, provider_id, key)
    suspended(id, context)
  end

  defp fields(context, case_row) do
    technical_fields(context)
    |> Map.merge(%{
      scope: :external_assessment_disputed_technical_failure,
      dispute_case_id: case_row.id,
      dispute_receipt_id: case_row.last_receipt_id,
      reconcile_version: 1,
      effect_version: 1
    })
  end

  defp preserve(context, signed),
    do:
      at_attempt(context.a, -1, fn -> Temperament.preserve_external_disputed_attempt(signed) end)

  defp assert_frozen(context, qualified, marked) do
    assert [row] = rows(Attempt, context.p)
    assert row == %{context.active | recovery_required: marked}
    assert reload(context.right) == qualified.right
    assert right_revision(context.right) == qualified.right_version
    assert case_row(qualified.case.id) == qualified.case

    assert Ash.get!(Commerce.PaystackDisputeReceipt, qualified.receipt.id, authorize?: false) ==
             qualified.receipt

    assert_no_delivery(context.p, context.entry)
    row
  end

  defp assert_no_exercise(context) do
    p = context.p
    a = context.a
    assert @denied = Temperament.external_attempt_status(p.credentials, a.id)
    assert @denied = Temperament.resume_external_attempt(p.credentials, a.id)
    assert @denied = Temperament.external_assessment_screen(p.credentials, a.id)

    assert @denied =
             Temperament.external_participant_review(
               p.credentials,
               a.locale,
               a.id,
               context.active.revision
             )

    assert @denied =
             Temperament.external_participant_pending(p.credentials, a.locale, {:screen, a.id})

    assert @denied = save_external(p, a, context.active.revision, "o2")
    assert @denied = Temperament.submit_external_attempt(p.credentials, a.id, context.request)
    assert @denied = Temperament.recover_external_submission(p.credentials, a.id)
    assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
    assert @denied = Attempts.expire(a.id)
    assert @denied = Attempts.reconcile(a.id)
    assert @denied = Temperament.start_external_attempt(p.credentials, a.locale, uuid())
    assert @denied = Temperament.preserve_external_attempt(proof(technical_fields(context)))
  end

  for locale <- ~w(en af) do
    test "WELL-637 exact first acknowledged contested dispute custody and current replay (#{locale})" do
      with_context(unquote(locale), fn f, binding, context, payment, provider_id, key ->
        case_id = admit(payment, provider_id)
        known = case_row(case_id)

        assert @denied =
                 preserve(context, proof(fields(context, %{known | last_receipt_id: uuid()})))

        initial = observed(case_id, payment, provider_id, key)
        signed = proof(fields(context, initial))
        assert @denied = preserve(context, signed)
        assert [context.active] == rows(Attempt, context.p)
        # Actual Entitlements effect without Commerce acknowledgement is still insufficient.
        assert {:ok, 1} = NewYou.Entitlements.apply_paystack_dispute(case_id)
        assert reload(context.right).state == :suspended
        assert case_row(case_id).acknowledged_version == 0
        assert @denied = preserve(context, signed)
        qualified = suspended(case_id, context)
        at_attempt(context.a, -1, fn -> assert_no_exercise(context) end)
        assert_negative_proofs(context, signed)

        for offset <- [0, 1],
            do:
              assert(
                @denied =
                  at_attempt(context.a, offset, fn ->
                    Temperament.preserve_external_disputed_attempt(signed)
                  end)
              )

        assert_frozen(context, qualified, false)
        assert {:ok, %{state: :recovery_required}} = preserve(context, signed)
        row = assert_frozen(context, qualified, true)
        xmin = technical_row_revision(row.id)

        for offset <- [-1, 0, 1] do
          assert {:ok, %{state: :recovery_required}} =
                   at_attempt(context.a, offset, fn ->
                     Temperament.preserve_external_disputed_attempt(signed)
                   end)

          at_attempt(context.a, offset, fn -> assert_no_exercise(context) end)
          assert row == assert_frozen(context, qualified, true)
          assert xmin == technical_row_revision(row.id)
        end

        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = preserve(context, signed)
        assert_frozen(context, qualified, true)
      end)
    end
  end

  defp assert_negative_proofs(context, signed) do
    fields = signed.fields
    assert @denied = Temperament.preserve_external_disputed_attempt(fields)

    assert @denied =
             Temperament.preserve_external_disputed_attempt(%{signed | signature: <<0::256>>})

    assert @denied = Temperament.preserve_external_attempt(signed)
    assert @denied = Temperament.preserve_external_owed_attempt(signed)
    assert @denied = Temperament.preserve_attempt(signed)

    for bad <- [
          %{fields | dispute_case_id: uuid()},
          %{fields | dispute_receipt_id: uuid()},
          %{fields | reconcile_version: 2},
          %{fields | effect_version: 0},
          %{fields | claim_id: uuid()},
          %{fields | attempt_id: uuid()},
          %{fields | attempt_operation_id: uuid()},
          %{fields | revision: fields.revision + 1},
          %{fields | deadline_us: fields.deadline_us + 1},
          Map.put(fields, :extra, :extra)
        ] do
      assert @denied = preserve(context, proof(bad))
    end

    foreign = verified_party()
    registry = Application.fetch_env!(:new_you, @registry)
    foreign_entry = %{context.entry | recipient_id: foreign.account_id}
    Application.put_env(:new_you, @registry, Map.put(registry, foreign.account_id, foreign_entry))
    assert @denied = preserve(context, proof(%{fields | recipient_receipt: foreign_entry}))
    Application.delete_env(:new_you, @registry)
    assert @denied = preserve(context, signed)
    Application.put_env(:new_you, @registry, registry)
    source = Application.fetch_env!(:new_you, @source)
    Application.delete_env(:new_you, @source)
    assert @denied = preserve(context, signed)
    Application.put_env(:new_you, @source, source)
  end

  for {locale, outcome} <- [{"en", :restored}, {"af", :lost}] do
    test "WELL-637 actual later verified #{outcome} cannot reuse initial dispute custody (#{locale})" do
      with_context(unquote(locale), fn _, _, context, payment, provider_id, key ->
        qualified = qualified(context, payment, provider_id, key)
        signed = proof(fields(context, qualified.case))
        assert {:ok, %{state: :recovery_required}} = preserve(context, signed)
        retained = assert_frozen(context, qualified, true)

        # A changed terminal observation is not current initial custody even before actual qualification.
        dispute_webhook(payment, provider_id, "resolved", "declined", key)
        assert @denied = preserve(context, signed)
        qualify_terminal(qualified.case.id, unquote(outcome))
        assert @denied = preserve(context, signed)
        assert [^retained] = rows(Attempt, context.p)
        assert reload(context.right).claim_id == qualified.right.claim_id
        assert_no_delivery(context.p, context.entry)
      end)
    end
  end

  test "WELL-637 actual competing known case denies initial acknowledged custody" do
    with_context("en", fn _, _, context, payment, provider_id, key ->
      qualified = qualified(context, payment, provider_id, key)
      signed = proof(fields(context, qualified.case))
      admit(payment, Commerce.OfferFixtures.large_provider_id())
      assert @denied = preserve(context, signed)
      assert [context.active] == rows(Attempt, context.p)
      assert_no_delivery(context.p, context.entry)
    end)
  end

  test "WELL-637 partial unknown actual observation cannot elect disputed custody" do
    with_context("en", fn _, _, context, payment, provider_id, key ->
      case_id = admit(payment, provider_id)
      dispute_webhook(payment, provider_id, "pending", nil, key, -1)
      row = case_row(case_id)
      assert row.state == :unresolved and row.qualified_effect == :none
      assert @denied = preserve(context, proof(fields(context, row)))
      assert [context.active] == rows(Attempt, context.p)
      assert_no_delivery(context.p, context.entry)
    end)
  end

  test "WELL-637 bare storage suspension cannot act as positive source receipt" do
    with_context("af", fn _, _, context, _, _, _ ->
      assert {:ok, suspended} =
               Ash.update(context.held, %{}, action: :suspend_component, authorize?: false)

      assert suspended.state == :suspended
      expected = %{context.held | state: :suspended}
      assert reload(context.right) == expected
      xmin = right_revision(context.right)

      signed = proof(fields(context, %{id: uuid(), last_receipt_id: uuid()}))
      assert @denied = preserve(context, signed)
      assert [context.active] == rows(Attempt, context.p)
      assert reload(context.right) == expected
      assert xmin == right_revision(context.right)
      assert_no_delivery(context.p, context.entry)
    end)
  end

  test "WELL-637 actual prior accepted freeze remains distinct from suspended unfinished custody" do
    with_context("en", fn _, _, context, payment, provider_id, key ->
      assert {:ok, accepted} =
               at_attempt(context.a, -1, fn ->
                 Temperament.submit_external_attempt(
                   context.p.credentials,
                   context.a.id,
                   context.request
                 )
               end)

      [frozen] = rows(Attempt, context.p)
      assert frozen.accepted_at == accepted.accepted_at
      qualified = qualified(context, payment, provider_id, key)
      signed = proof(fields(context, qualified.case))
      assert @denied = preserve(context, signed)
      assert [^frozen] = rows(Attempt, context.p)
      assert reload(context.right) == qualified.right
      assert cutoff(context.paid) == accepted.accepted_at
      assert is_nil(result(context.a))
      assert_warning_no_native_delivery(context.p, context.entry)
    end)
  end

  for boundary <- [:owner_lock, :marker_write_lock] do
    test "WELL-637 initial disputed custody rolls back at natural #{boundary} deadline" do
      with_context("en", fn _, _, context, payment, provider_id, key ->
        qualified = qualified(context, payment, provider_id, key)
        deadline = DateTime.add(DateTime.utc_now(), 3, :second)
        shift_deadline(context.a.id, deadline)
        [active] = rows(Attempt, context.p)
        context = %{context | active: active, a: %{context.a | deadline: deadline}}
        signed = proof(fields(context, qualified.case))
        revision = technical_row_revision(active.id)
        lock = fn -> hold_boundary(unquote(boundary), context.p.account_id) end
        assert {_, @denied} = contend_at_clock(lock, signed, deadline)
        assert_frozen(context, qualified, false)
        assert revision == technical_row_revision(active.id)
      end)
    end
  end

  defp contend_at_clock(lock, signed, deadline) do
    NewYou.Proof.DeclarationFixtures.contend(
      lock,
      fn -> Temperament.preserve_external_disputed_attempt(signed) end,
      fn ->
        now = DateTime.utc_now()
        assert DateTime.before?(now, deadline)
        Process.sleep(DateTime.diff(deadline, now, :millisecond) + 20)
      end
    )
  end

  defp hold_boundary(:owner_lock, recipient),
    do:
      Ash.get!(NewYou.Privacy.SyntheticDeletionScope, recipient,
        lock: :for_update,
        authorize?: false
      )

  defp hold_boundary(:marker_write_lock, _),
    do: NewYou.Repo.query!("LOCK TABLE temperament_attempts IN SHARE MODE")

  defp shift_deadline(id, deadline) do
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

  for order <- [:preserve_first, :dispute_first] do
    test "WELL-637 actual ordinary preservation versus known dispute admission #{order}, then qualified suspension" do
      with_context("en", fn _, _, context, payment, provider_id, key ->
        ordinary = fn ->
          at_attempt(context.a, -1, fn ->
            Temperament.preserve_external_attempt(proof(technical_fields(context)))
          end)
        end

        # Admission itself is the authoritative competing restriction under
        # Purchase. Actual webhook and delivery require top-level commits;
        # complete that positive current suspension after both commit orders.
        dispute = fn -> admit(payment, provider_id) end
        case_id = ordered_preserve(unquote(order), ordinary, dispute)
        observed(case_id, payment, provider_id, key)
        qualified = suspended(case_id, context)
        signed = proof(fields(context, qualified.case))
        assert {:ok, %{state: :recovery_required}} = preserve(context, signed)
        assert_frozen(context, qualified, true)
      end)
    end
  end

  defp ordered_preserve(:preserve_first, ordinary, dispute) do
    assert {{:ok, %{state: :recovery_required}}, qualified} = contend(ordinary, dispute)
    qualified
  end

  defp ordered_preserve(:dispute_first, ordinary, dispute) do
    assert {qualified, @denied} = contend(dispute, ordinary)
    qualified
  end

  test "WELL-637 outer rollback retains exact suspended claim and independent retry" do
    with_context("en", fn _, _, context, payment, provider_id, key ->
      qualified = qualified(context, payment, provider_id, key)
      signed = proof(fields(context, qualified.case))

      holder = fn barrier ->
        Ash.transact(Attempt, fn ->
          assert {:ok, %{state: :recovery_required}} = preserve(context, signed)
          assert_frozen(context, qualified, true)
          barrier.()
          Ash.DataLayer.rollback(Attempt, :forced)
        end)
      end

      assert {{:error, _}, {:ok, %{state: :recovery_required}}} =
               contend_at_commit(holder, fn -> preserve(context, signed) end, fn ->
                 assert_frozen(context, qualified, false)
               end)

      assert_frozen(context, qualified, true)
    end)
  end

  @tag timeout: 300_000
  test "WELL-637 fresh first disputed custody after physical precommit loss" do
    with_context("en", fn f, binding, context, payment, provider_id, key ->
      qualified = qualified(context, payment, provider_id, key)
      signed = proof(fields(context, qualified.case))
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               restart(context, signed, source, "before")

      assert_frozen(context, qualified, false)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(context, signed, source, "recover")

      preserved = assert_frozen(context, qualified, true)
      xmin = technical_row_revision(preserved.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(context, signed, source, "retry")

      assert xmin == technical_row_revision(preserved.id)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(context, signed, source, "deny_current")

      assert_frozen(context, qualified, true)
    end)
  end

  @tag timeout: 480_000
  test "WELL-637 actual committed disputed custody lost ACK only exact current replay" do
    with_context("af", fn _, _, context, payment, provider_id, key ->
      qualified = qualified(context, payment, provider_id, key)
      signed = proof(fields(context, qualified.case))
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               restart(context, signed, source, "after")

      preserved = assert_frozen(context, qualified, true)
      xmin = technical_row_revision(preserved.id)

      for cut <- ["retry", "deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 restart(context, signed, source, cut)

        assert xmin == technical_row_revision(preserved.id)
        assert_frozen(context, qualified, true)
      end

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(context, signed, source, "deny_current")

      assert [] == rows(Attempt, context.p)
      assert reload(context.right) == qualified.right
      assert case_row(qualified.case.id) == qualified.case
      assert_no_delivery(context.p, context.entry)
    end)
  end

  defp external_dispute_fixture(locale, count, run) do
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

  defp dispute_webhook(payment, dispute, status, resolution, key, amount_offset \\ 0) do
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
        "refund_amount" => receipt.amount_minor + amount_offset,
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

  defp qualify_terminal(dispute_id, outcome) do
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
  end

  defp grant_external(p, entry) do
    register_recipient(p, entry)

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )
  end

  defp save_external(p, attempt, revision, option) do
    Temperament.save_external_progress(p.credentials, attempt.id, %{
      binding: attempt.binding,
      locale: attempt.locale,
      revision: revision,
      change: %{"q1" => option}
    })
  end

  defp at_attempt(attempt, offset, run) do
    key = {Attempts, :clock}
    previous = Process.get(key)
    Process.put(key, DateTime.add(attempt.deadline, offset, :microsecond))

    try do
      run.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
  end

  defp right_revision(right) do
    P805.scalar("SELECT xmin::text FROM entitlements_plan_rights WHERE id = $1", [
      Ecto.UUID.dump!(right.id)
    ])
  end

  defp assert_no_delivery(p, entry) do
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

  defp external_submit_expiry_context(paid, binding, entry, right, locale) do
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

  defp technical_fields(context) do
    %{
      scope: :external_assessment_technical_failure,
      failure_operation: :external_progress_unavailable,
      attempt_id: context.active.id,
      claim_id: context.held.claim_id,
      attempt_operation_id: context.active.operation_id,
      revision: context.active.revision,
      deadline_us: DateTime.to_unix(context.active.deadline, :microsecond),
      recipient_receipt: context.entry
    }
  end

  defp technical_row_revision(id) do
    P805.scalar("SELECT xmin::text FROM temperament_attempts WHERE id = $1", [Ecto.UUID.dump!(id)])
  end

  defp result(attempt),
    do:
      AssessmentResult
      |> Ash.Query.filter(attempt_id == ^attempt.id)
      |> Ash.read_one!(authorize?: false)

  defp cutoff(paid),
    do:
      Ash.get!(Commerce.AssessmentAdmission, paid.accepted.purchase_id, authorize?: false).ordinary_refund_cutoff_at

  defp assert_warning_no_native_delivery(p, entry) do
    assert delivery_history(p.account_id) == []
    right = Ash.get!(PlanRight, entry.right_id, authorize?: false)
    assert is_nil(right.consumed_delivery_id) and is_nil(right.consumed_at)

    refute AssessmentAvailability
           |> Ash.Query.filter(recipient_id == ^p.account_id)
           |> Ash.exists?(authorize?: false)
  end

  defp delivery_history(recipient) do
    AssessmentDeliveryHistory
    |> Ash.Query.filter(recipient_id == ^recipient)
    |> Ash.read!(authorize?: false)
  end

  defp restart(context, signed, source, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well637_external_disputed_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        cut: cut,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret)),
        source_registration: source,
        recipient_receipt: context.entry,
        authority: %{fields: signed.fields, signature: Base.encode64(signed.signature)}
      })

    assert byte_size(payload) < 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp register_recipient(p, entry),
    do: Application.put_env(:new_you, @registry, %{p.account_id => entry})

  defp reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)
end
