defmodule NewYou.Temperament.ExternalAssessmentTechnicalCustodyTest do
  use ExUnit.Case, async: false

  alias NewYou.{Commerce, Communications, Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, P813HoldFixture}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants
  alias NewYou.Temperament.{Attempt, Attempts}

  import NewYou.Proof.DeclarationFixtures,
    only: [rows: 2, contend: 2, contend: 3, contend_at_commit: 2, contend_at_commit: 3]

  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0]
  import NewYou.ExternalParticipantProofFixtures

  @source :external_assessment_source_receipts
  @registry :external_assessment_participant_receipts
  @denied {:error, :unavailable}

  setup do
    keys = [
      @source,
      @registry,
      :fp001_development_entry,
      :synthetic_participant_assessment_publisher
    ]

    previous = Enum.map(keys, &{&1, Application.fetch_env(:new_you, &1)})
    Enum.each([@source, @registry], &Application.delete_env(:new_you, &1))
    Application.put_env(:new_you, :fp001_development_entry, true)

    on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end)

    :ok
  end

  for locale <- ~w(en af) do
    test "WELL-629 exact external technical preserve and read-only current replay (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn f, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        signed = technical_proof(context)
        assert_technical_negative_proofs(context, signed)
        assert [context.active] == rows(Attempt, context.p)
        assert_no_delivery(context.p, entry)

        # A late first preserve is outside the narrowly authorized scope.
        for offset <- [0, 1] do
          at_attempt(context.a, offset, fn ->
            assert @denied = Temperament.preserve_external_attempt(signed)
          end)
        end

        assert [context.active] == rows(Attempt, context.p)
        warning = proof(warning_fields(context.active, entry))

        at_warning(context.active, 0, fn ->
          assert {:ok, :posted} = Communications.execute_external_assessment_warning(warning)
        end)

        posted = warning_receipt(context.a.id)
        posted_version = warning_receipt_revision(context.a.id)
        assert {:ok, %{state: :recovery_required}} = timely_technical_preserve(context, signed)
        preserved = assert_technical_preserved(context)
        revision = technical_row_revision(context.a.id)

        for offset <- [-1, 0, 1] do
          at_attempt(context.a, offset, fn ->
            assert {:ok, %{state: :recovery_required}} =
                     Temperament.preserve_external_attempt(signed)

            assert_technical_access_denied(context, warning)
          end)

          assert technical_row_revision(context.a.id) == revision
          assert [^preserved] = rows(Attempt, context.p)
          assert warning_receipt(context.a.id) == posted
          assert warning_receipt_revision(context.a.id) == posted_version
        end

        # A subject logout invalidates user operations, but the independently
        # signed worker does not borrow the user session. Live source and
        # subject purpose are still required, even for a read-only replay.
        assert :ok = Identity.revoke_session(context.p.credentials)
        assert @denied = Temperament.resume_external_attempt(context.p.credentials, context.a.id)
        assert {:ok, %{state: :recovery_required}} = Temperament.preserve_external_attempt(signed)

        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Temperament.preserve_external_attempt(signed)
        assert [^preserved] = rows(Attempt, context.p)
        assert technical_row_revision(context.a.id) == revision
        assert reload(right) == context.held
        assert_no_delivery(context.p, entry)
      end)
    end
  end

  defp technical_proof(context), do: proof(technical_fields(context))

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

  defp timely_technical_preserve(context, signed) do
    at_attempt(context.a, -1, fn -> Temperament.preserve_external_attempt(signed) end)
  end

  defp technical_row_revision(id) do
    P805.scalar("SELECT xmin::text FROM temperament_attempts WHERE id = $1", [Ecto.UUID.dump!(id)])
  end

  defp assert_technical_preserved(context) do
    assert [preserved] = rows(Attempt, context.p)
    assert preserved == %{context.active | recovery_required: true}
    assert reload(context.right) == context.held
    assert right_revision(context.right) == context.right_version
    assert is_nil(cutoff(context.paid)) and is_nil(result(context.a))
    assert_no_delivery(context.p, context.entry)
    preserved
  end

  defp assert_technical_negative_proofs(context, signed) do
    fields = technical_fields(context)
    assert @denied = Temperament.preserve_external_attempt(fields)
    assert @denied = Temperament.preserve_external_attempt(%{signed | signature: <<0::256>>})
    assert @denied = Temperament.preserve_attempt(signed)

    assert @denied =
             Temperament.preserve_attempt(
               proof(%{
                 scope: :assessment_technical_failure,
                 attempt_id: context.a.id,
                 claim_id: context.held.claim_id
               })
             )

    for wrong <- [
          %{fields | scope: :assessment_technical_failure},
          %{fields | failure_operation: :unknown},
          %{fields | attempt_id: uuid()},
          %{fields | claim_id: uuid()},
          %{fields | attempt_operation_id: uuid()},
          %{fields | revision: 0},
          %{fields | revision: fields.revision + 1},
          %{fields | revision: 2_147_483_648},
          %{fields | deadline_us: fields.deadline_us + 1},
          %{fields | deadline_us: 253_402_300_800_000_000},
          Map.put(fields, :extra, true),
          Map.delete(fields, :recipient_receipt),
          %{
            fields
            | recipient_receipt: %{context.entry | source_digest: String.duplicate("x", 4_097)}
          }
        ] do
      assert @denied = Temperament.preserve_external_attempt(proof(wrong))
    end

    foreign = verified_party()
    foreign_entry = %{context.entry | recipient_id: foreign.account_id}
    registry = Application.fetch_env!(:new_you, @registry)
    Application.put_env(:new_you, @registry, Map.put(registry, foreign.account_id, foreign_entry))

    assert @denied =
             Temperament.preserve_external_attempt(
               proof(%{fields | recipient_receipt: foreign_entry})
             )

    Application.put_env(:new_you, @registry, registry)

    Application.delete_env(:new_you, @registry)
    assert @denied = Temperament.preserve_external_attempt(signed)
    Application.put_env(:new_you, @registry, registry)
    source = Application.fetch_env!(:new_you, @source)
    Application.delete_env(:new_you, @source)
    assert @denied = Temperament.preserve_external_attempt(signed)
    Application.put_env(:new_you, @source, source)
    assert reload(context.right) == context.held
    assert right_revision(context.right) == context.right_version
  end

  defp assert_technical_access_denied(context, warning) do
    p = context.p
    a = context.a
    assert @denied = Temperament.external_attempt_status(p.credentials, a.id)
    assert @denied = Temperament.resume_external_attempt(p.credentials, a.id)
    assert @denied = Temperament.external_assessment_screen(p.credentials, a.id)
    # W627 browser read/reconnect owner must not present held technical work
    # as editing, complete review, available or accepted-pending.
    assert @denied = Temperament.external_participant_assessment(p.credentials, a.locale, :home)

    assert @denied =
             Temperament.external_participant_assessment(p.credentials, a.locale, {:screen, a.id})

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

    assert @denied =
             Temperament.start_external_attempt(
               p.credentials,
               a.locale,
               context.active.operation_id
             )

    assert @denied = Temperament.start_external_attempt(p.credentials, a.locale, uuid())
    assert_hidden_warning(context, warning)
  end

  for {locale, winner} <- [{"en", :preserve_first}, {"af", :submit_first}] do
    test "WELL-629 actual technical preservation versus timely external submit #{winner} (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn _, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        signed = technical_proof(context)
        preserve = fn -> timely_technical_preserve(context, signed) end
        submit = fn -> timely_external_submit(context) end
        assert_technical_submit_order(unquote(winner), context, preserve, submit)
      end)
    end
  end

  defp assert_technical_submit_order(:preserve_first, context, preserve, submit) do
    assert {{:ok, %{state: :recovery_required}}, @denied} = contend(preserve, submit)
    assert_technical_preserved(context)
  end

  defp assert_technical_submit_order(:submit_first, context, preserve, submit) do
    assert_integrated_submit_expiry(:submit_first, submit, preserve, context)
    assert [row] = rows(Attempt, context.p)
    refute row.recovery_required
    assert @denied = preserve.()
  end

  for {locale, winner} <- [{"af", :preserve_first}, {"en", :expiry_first}] do
    test "WELL-629 actual technical preservation versus ordinary expiry #{winner} (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn _, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        signed = technical_proof(context)
        preserve = fn -> timely_technical_preserve(context, signed) end
        expire = fn -> boundary_external_expire(context) end
        assert_technical_expiry_order(unquote(winner), context, preserve, expire)
      end)
    end
  end

  defp assert_technical_expiry_order(:preserve_first, context, preserve, expire) do
    assert {{:ok, %{state: :recovery_required}}, @denied} = contend(preserve, expire)
    assert_technical_preserved(context)
  end

  defp assert_technical_expiry_order(:expiry_first, context, preserve, expire) do
    assert {{:ok, :expired}, @denied} = contend(expire, preserve)
    assert_expired_without_acceptance(context)

    at_attempt(context.a, 1, fn ->
      assert {:ok, b} =
               Temperament.start_external_attempt(context.p.credentials, context.a.locale, uuid())

      assert b.id != context.a.id
      assert @denied = preserve.()
      assert reload(context.right) == context.right
      assert {:ok, _} = save_external(context.p, b, 0, "o1")
      successor = reload(context.right)
      assert successor.id == context.held.id and successor.claim_id != context.held.claim_id
      successor_version = right_revision(successor)
      assert @denied = preserve.()
      assert reload(context.right) == successor and right_revision(successor) == successor_version
      assert_no_delivery(context.p, context.entry)
    end)
  end

  for winner <- [:preserve_first, :restrict_first] do
    test "WELL-629 actual qualified source restriction versus technical preservation #{winner}" do
      external_dispute_fixture("en", 2, fn _, p, binding, entry, right ->
        paid = %{recipient: p, accepted: %{purchase_id: right.purchase_id}}
        context = external_submit_expiry_context(paid, binding, entry, right, "en")
        signed = technical_proof(context)
        preserve = fn -> timely_technical_preserve(context, signed) end
        payment = Ash.get!(Commerce.VerifiedPayment, right.payment_id, authorize?: false)
        provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()

        restrict = fn ->
          Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)
        end

        dispute = assert_technical_restriction_order(unquote(winner), context, preserve, restrict)
        [before] = rows(Attempt, p)
        assert @denied = preserve.()
        assert [^before] = rows(Attempt, p)
        qualify_delivery_dispute(dispute, payment, provider_id, :restored)
        assert reload(right) == context.held
        restored_context = %{context | right_version: right_revision(right)}
        assert {:ok, %{state: :recovery_required}} = preserve.()
        assert_technical_preserved(restored_context)
      end)
    end
  end

  defp assert_technical_restriction_order(:preserve_first, context, preserve, restrict) do
    assert {{:ok, %{state: :recovery_required}}, {:ok, dispute}} = contend(preserve, restrict)
    assert [row] = rows(Attempt, context.p)
    assert row == %{context.active | recovery_required: true}
    dispute
  end

  defp assert_technical_restriction_order(:restrict_first, context, preserve, restrict) do
    assert {{:ok, dispute}, @denied} = contend(restrict, preserve)
    assert [context.active] == rows(Attempt, context.p)
    dispute
  end

  test "WELL-629 actual uncommitted technical marker rolls back while ordinary expiry waits" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "en")
      signed = technical_proof(context)

      holder = fn barrier ->
        Ash.transact(Attempt, fn ->
          assert {:ok, %{state: :recovery_required}} = timely_technical_preserve(context, signed)
          assert_technical_preserved(context)
          barrier.()
          Ash.DataLayer.rollback(Attempt, :abort_external_preservation)
        end)
      end

      assert {{:error, _}, {:ok, :expired}} =
               contend_at_commit(holder, fn -> boundary_external_expire(context) end, fn ->
                 assert [context.active] == rows(Attempt, context.p)
                 assert reload(right) == context.held
                 assert_no_delivery(context.p, entry)
               end)

      assert_expired_without_acceptance(context)
      assert @denied = timely_technical_preserve(context, signed)
    end)
  end

  test "WELL-629 unclaimed and stale saved technical tuple cannot preserve work" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
      [unclaimed] = rows(Attempt, p)

      fields = %{
        scope: :external_assessment_technical_failure,
        failure_operation: :external_progress_unavailable,
        attempt_id: a.id,
        claim_id: uuid(),
        attempt_operation_id: unclaimed.operation_id,
        revision: 1,
        deadline_us: DateTime.to_unix(unclaimed.deadline, :microsecond),
        recipient_receipt: entry
      }

      assert @denied = Temperament.preserve_external_attempt(proof(fields))
      assert [^unclaimed] = rows(Attempt, p)
      assert reload(right) == right

      assert {:ok, %{revision: 1}} = save_external(p, a, 0, "o1")
      [saved] = rows(Attempt, p)
      held = reload(right)
      stale = proof(%{fields | claim_id: held.claim_id})

      assert {:ok, %{revision: 2}} =
               Temperament.save_external_progress(p.credentials, a.id, %{
                 binding: binding,
                 locale: "en",
                 revision: 1,
                 change: %{"q2" => "o2"}
               })

      [current] = rows(Attempt, p)
      assert current.revision == saved.revision + 1
      assert @denied = Temperament.preserve_external_attempt(stale)
      assert [^current] = rows(Attempt, p)
      assert reload(right) == held
      assert_no_delivery(p, entry)
    end)
  end

  for boundary <- [:owner_lock, :marker_write_lock] do
    test "WELL-629 initial technical preserve rolls back when actual deadline crosses #{boundary}" do
      boundary = unquote(boundary)

      fixture("en", 2, fn _, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, "en")
        deadline = DateTime.add(DateTime.utc_now(), 3, :second)
        shift_warning_deadline(context.a.id, deadline)
        [active] = rows(Attempt, context.p)
        context = %{context | active: active, a: %{context.a | deadline: deadline}}
        signed = technical_proof(context)
        revision = technical_row_revision(context.a.id)
        lock = fn -> hold_technical_boundary(boundary, context.p.account_id) end

        assert {_, @denied} =
                 contend(lock, fn -> Temperament.preserve_external_attempt(signed) end, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 20)
                 end)

        assert [^active] = rows(Attempt, context.p)
        assert technical_row_revision(context.a.id) == revision
        assert reload(right) == context.held
        assert right_revision(right) == context.right_version
        assert_no_delivery(context.p, entry)
      end)
    end
  end

  defp hold_technical_boundary(:owner_lock, recipient),
    do: hold_warning_boundary(:owner_lock, recipient)

  defp hold_technical_boundary(:marker_write_lock, _recipient) do
    # SHARE permits the owner's SELECT / SELECT FOR UPDATE (ACCESS SHARE and
    # ROW SHARE), but blocks the actual UPDATE (ROW EXCLUSIVE) until released.
    NewYou.Repo.query!("LOCK TABLE temperament_attempts IN SHARE MODE")
  end

  @tag timeout: 420_000
  test "WELL-629 physical loss before external preserve commit and first fresh recovery" do
    fixture("en", 2, fn f, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "en")
      signed = technical_proof(context)
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_technical_restart(context, signed, source, "before")

      assert [context.active] == rows(Attempt, context.p)
      assert reload(right) == context.held
      assert right_revision(right) == context.right_version
      assert_no_delivery(context.p, entry)

      # First recovery is physically fresh; the parent never performs the
      # successful marker write. Later replay crosses the deadline in the
      # child's exact TEST clock and must not write the retained row again.
      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_technical_restart(context, signed, source, "recover")

      preserved = assert_technical_preserved(context)
      revision = technical_row_revision(context.a.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_technical_restart(context, signed, source, "retry")

      assert [^preserved] = rows(Attempt, context.p)
      assert technical_row_revision(context.a.id) == revision
      assert_technical_preserved(context)

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_technical_restart(context, signed, source, "deny_current")

      assert [^preserved] = rows(Attempt, context.p)
      assert technical_row_revision(context.a.id) == revision
      assert_technical_preserved(context)
    end)
  end

  @tag timeout: 480_000
  test "WELL-629 physical lost ACK after external technical preserve retains exact original claim" do
    fixture("af", 2, fn _, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "af")
      signed = technical_proof(context)
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_technical_restart(context, signed, source, "after")

      preserved = assert_technical_preserved(context)
      revision = technical_row_revision(context.a.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_technical_restart(context, signed, source, "retry")

      assert [^preserved] = rows(Attempt, context.p)
      assert technical_row_revision(context.a.id) == revision

      for cut <- ["deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_technical_restart(context, signed, source, cut)

        assert [^preserved] = rows(Attempt, context.p)
        assert technical_row_revision(context.a.id) == revision
        assert_technical_preserved(context)
      end

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_technical_restart(context, signed, source, "deny_current")

      assert rows(Attempt, context.p) == []
      assert reload(right) == context.held
      assert right_revision(right) == context.right_version
      assert_no_delivery(context.p, entry)
    end)
  end

  defp external_technical_restart(context, signed, source, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well629_external_technical_restart.exs"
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

  # WELL-631 uses the actual local staff commercial decision, not a fabricated
  # terminal bit, fake refund receipt or the neutral generic obsolete result.
  defp terminal_fixture(locale, run) do
    P813HoldFixture.with_fixture(fn finance ->
      external_source_fixture(
        locale,
        2,
        fn f, paid, _, binding, entry, right ->
          context = external_submit_expiry_context(paid, binding, entry, right, locale)

          assert {:ok, %{state: :recovery_required}} =
                   timely_technical_preserve(context, technical_proof(context))

          preserved = assert_technical_preserved(context)
          [sibling] = Enum.filter(rows(PlanRight, context.p), &(&1.component == :plan))
          refund = terminal_staff_refund(finance, paid)
          assert refund.state == :owed
          run.(f, binding, context, preserved, sibling, refund)
        end,
        &PaidFixtureBundle.with_paid_bundle/1
      )
    end)
  end

  defp terminal_staff_refund(finance, paid) do
    apply = prepare_terminal_staff_refund(finance, paid)
    assert {:ok, %{refund_id: refund_id}} = apply.()
    Ash.get!(Commerce.FixtureRefund, refund_id, authorize?: false)
  end

  defp prepare_terminal_staff_refund(finance, paid) do
    id = paid.accepted.purchase_id
    payer = paid.payer.account_id
    issuer = P813HoldFixture.factor_member()

    approval =
      Grants.approve(id, payer, issuer, finance.approver, :approve_finance_commercial_grant)

    Grants.step_up!(issuer)
    propose = Grants.issue!(issuer, approval, finance.actor, :finance_correct_propose)
    check = Grants.issue!(issuer, approval, finance.reviewer, :finance_correct_approve)
    apply = Grants.issue!(issuer, approval, finance.actor, :finance_correct_apply)
    maker = Grants.step_up!(finance.actor)
    checker = Grants.step_up!(finance.reviewer)
    :ok = NewYou.Privacy.allow_fixture_commercial_case(payer, id)

    assert {:ok, %{id: decision}} =
             Commerce.propose_fixture_commercial_correction(maker, propose.id, %{
               purchase_id: id,
               payment_id: paid.payment.id,
               allocation: :assessment,
               amount_minor:
                 Commerce.OfferAdmission.accepted_component_minor(
                   paid.accepted.terms,
                   :assessment
                 ),
               reason: :unused_component
             })

    assert {:ok, %{state: :approved}} =
             Commerce.review_fixture_commercial_correction(checker, check.id, decision, :approve)

    fn -> Commerce.apply_fixture_commercial_correction(maker, apply.id, decision) end
  end

  defp terminal_receipt(context, refund) do
    assert {:ok, receipt} =
             Commerce.receive_fixture_commercial_settlement(
               proof(%{
                 scope: :s3_commercial_settlement,
                 refund_id: refund.id,
                 purchase_id: context.paid.accepted.purchase_id,
                 payment_id: context.paid.payment.id,
                 amount_minor: refund.amount_minor,
                 currency: refund.currency,
                 allocation: :assessment,
                 outcome: :processed
               })
             )

    receipt
  end

  defp terminal_fields(context, refund, receipt) do
    context
    |> technical_fields()
    |> Map.delete(:failure_operation)
    |> Map.merge(%{
      scope: :external_assessment_terminal_reconciliation,
      refund_id: refund.id,
      processed_receipt_id: receipt
    })
  end

  defp terminal_settle!(context, refund) do
    receipt = terminal_receipt(context, refund)
    assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
    assert :ok = Commerce.deliver_fixture_refund(refund.id)
    proof(terminal_fields(context, refund, receipt))
  end

  defp terminal_refund(refund), do: Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)

  defp assert_terminal_unchanged(context, row, right, sibling) do
    assert [^row] = rows(Attempt, context.p)
    assert reload(context.right) == right
    assert reload(sibling) == sibling

    assert Enum.sort_by(rows(PlanRight, context.p), & &1.id) ==
             Enum.sort_by([right, sibling], & &1.id)

    assert is_nil(cutoff(context.paid)) and is_nil(result(context.a))
    assert_no_delivery(context.p, context.entry)
  end

  defp terminal_closed(context, preserved, ended, sibling) do
    closed = %{preserved | state: :closed, recovery_required: false}
    assert_terminal_unchanged(context, closed, ended, sibling)
    assert @denied = Temperament.resume_external_attempt(context.p.credentials, context.a.id)
    assert @denied = Temperament.expire_external_attempt(context.p.credentials, context.a.id)

    assert @denied =
             Temperament.submit_external_attempt(
               context.p.credentials,
               context.a.id,
               context.request
             )

    assert @denied = Attempts.reconcile(context.a.id)

    assert @denied =
             Temperament.external_participant_assessment(
               context.p.credentials,
               context.a.locale,
               :home
             )

    assert @denied =
             Temperament.external_participant_assessment(
               context.p.credentials,
               context.a.locale,
               {:screen, context.a.id}
             )

    assert @denied =
             Temperament.external_participant_review(
               context.p.credentials,
               context.a.locale,
               context.a.id,
               context.active.revision
             )

    assert @denied =
             Temperament.external_participant_pending(
               context.p.credentials,
               context.a.locale,
               {:screen, context.a.id}
             )

    closed
  end

  for locale <- ~w(en af) do
    test "WELL-631 exact acknowledged local terminal settlement only (#{locale})" do
      terminal_fixture(unquote(locale), fn f, binding, context, preserved, sibling, refund ->
        receipt = terminal_receipt(context, refund)
        fields = terminal_fields(context, refund, receipt)
        signed = proof(fields)
        old_revision = technical_row_revision(context.a.id)
        assert @denied = Temperament.reconcile_external_attempt(signed)
        assert_terminal_unchanged(context, preserved, context.held, sibling)
        assert :ok = Commerce.apply_fixture_refund_receipt(receipt)

        assert %{state: :processed, acknowledged_at: nil, processed_receipt_id: ^receipt} =
                 terminal_refund(refund)

        assert @denied = Temperament.reconcile_external_attempt(signed)
        assert_terminal_unchanged(context, preserved, context.held, sibling)
        assert :ok = NewYou.Entitlements.apply_fixture_refund(refund.id)
        ended = reload(context.right)
        assert ended == %{context.held | state: :ended}
        assert is_nil(terminal_refund(refund).acknowledged_at)
        assert @denied = Temperament.reconcile_external_attempt(signed)
        assert_terminal_unchanged(context, preserved, ended, sibling)
        assert technical_row_revision(context.a.id) == old_revision
        assert :ok = Commerce.deliver_fixture_refund(refund.id)
        assert %DateTime{} = terminal_refund(refund).acknowledged_at
        assert_qualified_terminal_dispute_split(context, refund, receipt)
        assert_terminal_negative_proofs(context, fields, signed)
        version = right_revision(context.right)
        assert {:ok, :closed} = Temperament.reconcile_external_attempt(signed)
        closed = terminal_closed(context, preserved, ended, sibling)
        closed_version = technical_row_revision(context.a.id)
        assert {:ok, :closed} = Temperament.reconcile_external_attempt(signed)
        assert technical_row_revision(context.a.id) == closed_version
        assert right_revision(context.right) == version
        assert_terminal_unchanged(context, closed, ended, sibling)
        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Temperament.reconcile_external_attempt(signed)
        assert_terminal_unchanged(context, closed, ended, sibling)
      end)
    end
  end

  defp assert_qualified_terminal_dispute_split(context, refund, receipt) do
    payment = context.entry.payment_id
    purchase = context.entry.purchase_id

    assert {:ok, :verified} =
             Ash.transact(Commerce.Purchase, fn ->
               assert {:ok, _} = Commerce.FixtureCorrectionSource.lock_purchase(purchase)
               # The aggregate grant fence includes this already processed refund and
               # must report :end. That is not evidence of a disputed source.
               assert {:ok, :end} =
                        Commerce.paystack_dispute_right_effect_locked(payment, :assessment)

               assert {:ok, :available} =
                        Commerce.PaystackDisputeCase.right_effect_locked(payment)

               assert {:ok, true} = Commerce.PaystackDisputeFence.refund_clear_locked?(payment)

               assert {:ok,
                       %{
                         refund_id: refund_id,
                         receipt_id: receipt_id,
                         acknowledged_at: %DateTime{}
                       }} =
                        Commerce.FixtureRefunds.terminal_assessment_receipt_locked(
                          purchase,
                          payment,
                          refund.id,
                          receipt
                        )

               assert refund_id == refund.id and receipt_id == receipt
               :verified
             end)
  end

  defp assert_terminal_negative_proofs(context, fields, signed) do
    assert @denied = Temperament.reconcile_external_attempt(fields)
    assert @denied = Temperament.reconcile_external_attempt(%{signed | signature: <<0::256>>})
    assert @denied = Temperament.preserve_external_attempt(signed)

    for wrong <- [
          %{fields | scope: :external_assessment_technical_failure},
          %{fields | refund_id: uuid()},
          %{fields | processed_receipt_id: uuid()},
          %{fields | claim_id: uuid()},
          %{fields | attempt_id: uuid()},
          %{fields | attempt_operation_id: uuid()},
          %{fields | revision: fields.revision + 1},
          %{fields | deadline_us: fields.deadline_us + 1},
          Map.put(fields, :extra, true)
        ],
        do: assert(@denied = Temperament.reconcile_external_attempt(proof(wrong)))

    foreign = verified_party()
    original = Application.fetch_env!(:new_you, @registry)
    foreign_entry = %{context.entry | recipient_id: foreign.account_id}
    Application.put_env(:new_you, @registry, Map.put(original, foreign.account_id, foreign_entry))

    assert @denied =
             Temperament.reconcile_external_attempt(
               proof(%{fields | recipient_receipt: foreign_entry})
             )

    Application.delete_env(:new_you, @registry)
    assert @denied = Temperament.reconcile_external_attempt(signed)
    Application.put_env(:new_you, @registry, original)
    source = Application.fetch_env!(:new_you, @source)
    Application.delete_env(:new_you, @source)
    assert @denied = Temperament.reconcile_external_attempt(signed)
    Application.put_env(:new_you, @source, source)
  end

  test "WELL-631 reserved ordinary or bare ended claim cannot close preserved external work" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "en")

      assert {:ok, %{state: :recovery_required}} =
               timely_technical_preserve(context, technical_proof(context))

      preserved = assert_technical_preserved(context)
      reserved = ordinary_refund(paid)
      assert reserved.state == :reserved

      assert @denied =
               Temperament.reconcile_external_attempt(
                 proof(terminal_fields(context, reserved, uuid()))
               )

      # Deliberate inert storage-only end is not a Commerce terminal receipt.
      ended = Ash.update!(context.held, %{}, action: :end_component, authorize?: false)
      assert ended.state == :ended

      assert @denied =
               Temperament.reconcile_external_attempt(
                 proof(terminal_fields(context, reserved, uuid()))
               )

      assert [^preserved] = rows(Attempt, context.p)
      assert reload(right) == %{context.held | state: :ended}
      assert_no_delivery(context.p, entry)
    end)
  end

  test "WELL-631 actual pending and known local dispute prevent terminal reconciliation" do
    terminal_fixture("en", fn _, _, context, preserved, sibling, refund ->
      signed = terminal_settle!(context, refund)
      ended = reload(context.right)
      payment = context.paid.payment

      payment_receipt =
        Ash.get!(Commerce.HostedPaymentReceipt, payment.fixture_receipt_id, authorize?: false)

      data = %{
        "scope" => "newyou_dispute_fixture",
        "reference" => payment_receipt.reference,
        "transaction" => payment.fixture_transaction_id,
        "id" => NewYou.Commerce.OfferFixtures.large_provider_id(),
        "amount" => context.paid.accepted.terms.amount_minor,
        "currency" => "ZAR",
        "revision" => 1,
        "outcome" => "contested"
      }

      assert {:ok, observation} = Commerce.FixtureDisputeEvidence.normalize_discovery(data)

      assert {:ok, receipt} =
               Commerce.FixtureDisputeEvidence.record_discovery(
                 :crypto.hash(:sha256, Jason.encode!(data)),
                 observation
               )

      assert receipt.state == :pending
      assert @denied = Temperament.reconcile_external_attempt(signed)
      assert_terminal_unchanged(context, preserved, ended, sibling)
      assert :ok = Commerce.apply_fixture_dispute_receipt(receipt.id)

      assert {:ok, {:ok, false}} =
               Ash.transact(Commerce.Purchase, fn ->
                 assert {:ok, _} =
                          Commerce.FixtureCorrectionSource.lock_purchase(
                            context.entry.purchase_id
                          )

                 Commerce.FixtureDisputes.refund_clear?(payment.id)
               end)

      assert @denied = Temperament.reconcile_external_attempt(signed)
      assert_terminal_unchanged(context, preserved, ended, sibling)
    end)
  end

  test "WELL-631 qualified terminal receipt without current purpose never closes or recreates" do
    terminal_fixture("af", fn _, _, context, _, sibling, refund ->
      signed = terminal_settle!(context, refund)
      ended = reload(context.right)

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert rows(Attempt, context.p) == []
      assert @denied = Temperament.reconcile_external_attempt(signed)
      assert rows(Attempt, context.p) == []
      assert reload(context.right) == ended
      assert reload(sibling) == sibling
      assert_no_delivery(context.p, context.entry)
    end)
  end

  test "WELL-631 actual terminal acknowledgement prior to close wins independent purchase order" do
    terminal_fixture("en", fn _, _, context, preserved, sibling, refund ->
      receipt = terminal_receipt(context, refund)
      assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
      assert :ok = NewYou.Entitlements.apply_fixture_refund(refund.id)
      ended = reload(context.right)
      signed = proof(terminal_fields(context, refund, receipt))

      assert {:ok, {:ok, :closed}} =
               contend_at_commit(
                 terminal_ack_holder(refund),
                 fn -> Temperament.reconcile_external_attempt(signed) end,
                 fn ->
                   assert is_nil(terminal_refund(refund).acknowledged_at)
                   assert_terminal_unchanged(context, preserved, ended, sibling)
                 end
               )

      terminal_closed(context, preserved, ended, sibling)
    end)
  end

  defp terminal_ack_holder(refund) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :commerce, :fixture_refund, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.terminal_ack_checkpoint/4, {self(), barrier})

      try do
        Commerce.deliver_fixture_refund(refund.id)
      after
        :telemetry.detach(key)
      end
    end
  end

  def terminal_ack_checkpoint(_, _, %{stage: :component_acknowledged}, {owner, barrier})
      when owner == self(), do: barrier.()

  def terminal_ack_checkpoint(_, _, _, _), do: :ok

  test "WELL-631 actual close before terminal acknowledgement denies while settlement waits" do
    terminal_fixture("af", fn _, _, context, preserved, sibling, refund ->
      receipt = terminal_receipt(context, refund)
      assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
      assert :ok = NewYou.Entitlements.apply_fixture_refund(refund.id)
      ended = reload(context.right)
      signed = proof(terminal_fields(context, refund, receipt))

      assert {@denied, :ok} =
               contend_at_commit(
                 terminal_denial_holder(signed),
                 fn -> Commerce.deliver_fixture_refund(refund.id) end,
                 fn ->
                   assert is_nil(terminal_refund(refund).acknowledged_at)
                   assert_terminal_unchanged(context, preserved, ended, sibling)
                 end
               )

      assert %DateTime{} = terminal_refund(refund).acknowledged_at
      assert_terminal_unchanged(context, preserved, ended, sibling)
      assert {:ok, :closed} = Temperament.reconcile_external_attempt(signed)
      terminal_closed(context, preserved, ended, sibling)
    end)
  end

  defp terminal_denial_holder(signed) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :entitlements, :external_terminal, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.terminal_denial_checkpoint/4, {self(), barrier})

      try do
        Temperament.reconcile_external_attempt(signed)
      after
        :telemetry.detach(key)
      end
    end
  end

  def terminal_denial_checkpoint(_, _, %{stage: :denied_before_rollback}, {owner, barrier})
      when owner == self(), do: barrier.()

  def terminal_denial_checkpoint(_, _, _, _), do: :ok

  test "WELL-631 actual close rollback leaves preserved original while independent retry waits" do
    terminal_fixture("en", fn _, _, context, preserved, sibling, refund ->
      signed = terminal_settle!(context, refund)
      ended = reload(context.right)

      first = fn barrier ->
        Ash.transact(Attempt, fn ->
          assert {:ok, :closed} = Temperament.reconcile_external_attempt(signed)

          assert_terminal_unchanged(
            context,
            %{preserved | state: :closed, recovery_required: false},
            ended,
            sibling
          )

          # Generic denial entry points themselves roll back the enclosing
          # transaction; exercise those only after the committed retry below.
          barrier.()
          Ash.DataLayer.rollback(Attempt, :abort_terminal_close)
        end)
      end

      assert {{:error, _}, {:ok, :closed}} =
               contend_at_commit(
                 first,
                 fn -> Temperament.reconcile_external_attempt(signed) end,
                 fn -> assert_terminal_unchanged(context, preserved, ended, sibling) end
               )

      terminal_closed(context, preserved, ended, sibling)
    end)
  end

  @tag timeout: 480_000
  test "WELL-631 physical precommit terminal close rolls back and fresh first recovery" do
    terminal_fixture("en", fn f, binding, context, preserved, sibling, refund ->
      signed = terminal_settle!(context, refund)
      ended = reload(context.right)
      source = Application.fetch_env!(:new_you, @source)
      right_version = right_revision(context.right)
      refund_fact = terminal_refund(refund)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_terminal_restart(context, signed, source, "before")

      assert_terminal_unchanged(context, preserved, ended, sibling)
      assert terminal_refund(refund) == refund_fact

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_terminal_restart(context, signed, source, "recover")

      closed = terminal_closed(context, preserved, ended, sibling)
      revision = technical_row_revision(context.a.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_terminal_restart(context, signed, source, "retry")

      assert_terminal_unchanged(context, closed, ended, sibling)
      assert technical_row_revision(context.a.id) == revision
      assert right_revision(context.right) == right_version
      assert terminal_refund(refund) == refund_fact
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_terminal_restart(context, signed, source, "deny_current")

      assert_terminal_unchanged(context, closed, ended, sibling)
    end)
  end

  @tag timeout: 480_000
  test "WELL-631 physical committed terminal close lost ACK exact original read-only replay" do
    terminal_fixture("af", fn _, _, context, preserved, sibling, refund ->
      signed = terminal_settle!(context, refund)
      ended = reload(context.right)
      source = Application.fetch_env!(:new_you, @source)
      right_version = right_revision(context.right)
      refund_fact = terminal_refund(refund)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_terminal_restart(context, signed, source, "after")

      closed = terminal_closed(context, preserved, ended, sibling)
      revision = technical_row_revision(context.a.id)

      for cut <- ["retry", "deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_terminal_restart(context, signed, source, cut)

        assert_terminal_unchanged(context, closed, ended, sibling)
        assert technical_row_revision(context.a.id) == revision
        assert right_revision(context.right) == right_version
        assert terminal_refund(refund) == refund_fact
      end

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_terminal_restart(context, signed, source, "deny_current")

      assert rows(Attempt, context.p) == []
      assert reload(context.right) == ended
      assert reload(sibling) == sibling
      assert right_revision(context.right) == right_version
      assert terminal_refund(refund) == refund_fact
      assert_no_delivery(context.p, context.entry)
    end)
  end

  defp external_terminal_restart(context, signed, source, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well631_external_terminal_restart.exs"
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

  defp owed_fixture(locale, run) do
    P813HoldFixture.with_fixture(fn finance ->
      external_source_fixture(
        locale,
        2,
        fn f, paid, _, binding, entry, right ->
          context = external_submit_expiry_context(paid, binding, entry, right, locale)
          [sibling] = Enum.filter(rows(PlanRight, context.p), &(&1.component == :plan))
          apply = prepare_terminal_staff_refund(finance, paid)
          run.(f, binding, context, sibling, apply)
        end,
        &PaidFixtureBundle.with_paid_bundle/1
      )
    end)
  end

  defp owed_refund(apply) do
    assert {:ok, %{refund_id: refund_id}} = apply.()
    Ash.get!(Commerce.FixtureRefund, refund_id, authorize?: false)
  end

  defp owed_fields(context, refund_id) do
    context
    |> technical_fields()
    |> Map.merge(%{scope: :external_assessment_owed_technical_failure, refund_id: refund_id})
  end

  defp timely_owed_preserve(context, signed),
    do: at_attempt(context.a, -1, fn -> Temperament.preserve_external_owed_attempt(signed) end)

  defp assert_owed_preserved(context, sibling, refund) do
    preserved = assert_technical_preserved(context)
    assert reload(sibling) == sibling

    assert Enum.sort_by(rows(PlanRight, context.p), & &1.id) ==
             Enum.sort_by([context.held, sibling], & &1.id)

    assert terminal_refund(refund) == refund
    preserved
  end

  defp assert_positive_owed(context, refund) do
    assert {:ok, :verified} =
             Ash.transact(Commerce.Purchase, fn ->
               assert {:ok, _} =
                        Commerce.FixtureCorrectionSource.lock_purchase(context.entry.purchase_id)

               assert {:ok, %{status: :owed}} =
                        Commerce.FixtureRefunds.assessment_exercise_correction(
                          context.entry.payment_id
                        )

               assert {:error, :rights_unavailable} =
                        NewYou.Entitlements.locked_attempt_source(context.entry.purchase_id)

               expected =
                 {context.entry.recipient_id, context.entry.right_id, context.held.claim_id,
                  context.entry.payment_id}

               assert {:ok, current, %{id: refund_id}} =
                        NewYou.Entitlements.locked_external_owed_claim(
                          context.entry.purchase_id,
                          expected,
                          refund.id
                        )

               assert current == context.held and refund_id == refund.id
               :verified
             end)
  end

  for locale <- ~w(en af) do
    test "WELL-634 positive local staff owed technical custody only (#{locale})" do
      owed_fixture(unquote(locale), fn f, binding, context, sibling, apply ->
        assert @denied = timely_owed_preserve(context, proof(owed_fields(context, uuid())))
        refund = owed_refund(apply)
        fields = owed_fields(context, refund.id)
        signed = proof(fields)
        assert_positive_owed(context, refund)
        # Actual positive restriction independently denies ordinary exercise,
        # before any technical marker is established.
        at_attempt(context.a, -1, fn ->
          assert_technical_access_denied(
            context,
            proof(warning_fields(context.active, context.entry))
          )
        end)

        at_attempt(context.a, 0, fn ->
          assert @denied =
                   Temperament.expire_external_attempt(context.p.credentials, context.a.id)
        end)

        assert [context.active] == rows(Attempt, context.p)
        assert @denied = timely_technical_preserve(context, technical_proof(context))

        assert @denied =
                 Temperament.preserve_external_owed_attempt(%{signed | signature: <<0::256>>})

        assert @denied = Temperament.preserve_external_owed_attempt(fields)
        assert @denied = Temperament.preserve_external_attempt(signed)
        assert @denied = Temperament.preserve_attempt(signed)
        assert_owed_negative_proofs(context, fields, signed)

        for offset <- [0, 1] do
          assert @denied =
                   at_attempt(context.a, offset, fn ->
                     Temperament.preserve_external_owed_attempt(signed)
                   end)
        end

        assert [context.active] == rows(Attempt, context.p)
        assert {:ok, %{state: :recovery_required}} = timely_owed_preserve(context, signed)
        preserved = assert_owed_preserved(context, sibling, refund)
        revision = technical_row_revision(context.a.id)

        for offset <- [-1, 0, 1] do
          at_attempt(context.a, offset, fn ->
            assert {:ok, %{state: :recovery_required}} =
                     Temperament.preserve_external_owed_attempt(signed)

            assert_technical_access_denied(
              context,
              proof(warning_fields(context.active, context.entry))
            )
          end)

          assert [^preserved] = rows(Attempt, context.p)
          assert technical_row_revision(context.a.id) == revision
          assert_owed_preserved(context, sibling, refund)
        end

        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Temperament.preserve_external_owed_attempt(signed)
        assert_owed_preserved(context, sibling, refund)
      end)
    end
  end

  defp assert_owed_negative_proofs(context, fields, signed) do
    for wrong <- [
          %{fields | scope: :external_assessment_technical_failure},
          %{fields | refund_id: uuid()},
          %{fields | claim_id: uuid()},
          %{fields | attempt_id: uuid()},
          %{fields | attempt_operation_id: uuid()},
          %{fields | revision: fields.revision + 1},
          %{fields | deadline_us: fields.deadline_us + 1},
          Map.put(fields, :extra, true)
        ],
        do: assert(@denied = timely_owed_preserve(context, proof(wrong)))

    foreign = verified_party()
    old = Application.fetch_env!(:new_you, @registry)
    entry = %{context.entry | recipient_id: foreign.account_id}
    Application.put_env(:new_you, @registry, Map.put(old, foreign.account_id, entry))
    assert @denied = timely_owed_preserve(context, proof(%{fields | recipient_receipt: entry}))
    Application.delete_env(:new_you, @registry)
    assert @denied = timely_owed_preserve(context, signed)
    Application.put_env(:new_you, @registry, old)
    source = Application.fetch_env!(:new_you, @source)
    Application.delete_env(:new_you, @source)
    assert @denied = timely_owed_preserve(context, signed)
    Application.put_env(:new_you, @source, source)
  end

  test "WELL-634 reserved ordinary and actual accepted freeze cannot qualify owed custody" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "en")
      reserved = ordinary_refund(paid)
      assert reserved.state == :reserved
      assert @denied = timely_owed_preserve(context, proof(owed_fields(context, reserved.id)))
      assert [context.active] == rows(Attempt, context.p)
      # An uncommitted ordinary reservation is not the recognized staff
      # restriction and does not imply accepted or technical custody.
      assert {:ok, %{state: :accepted_pending}} = timely_external_submit(context)
      [accepted] = rows(Attempt, context.p)
      assert %DateTime{} = accepted.accepted_at
      assert @denied = timely_owed_preserve(context, proof(owed_fields(context, reserved.id)))
      assert [^accepted] = rows(Attempt, context.p)
      assert reload(right) == context.held
      assert cutoff(paid) == accepted.accepted_at
    end)
  end

  test "WELL-634 actual local staff owed with another pending or known dispute is not the recognized sole cause" do
    owed_fixture("af", fn _, _, context, sibling, apply ->
      refund = owed_refund(apply)
      signed = proof(owed_fields(context, refund.id))
      payment = context.paid.payment

      payment_receipt =
        Ash.get!(Commerce.HostedPaymentReceipt, payment.fixture_receipt_id, authorize?: false)

      data = %{
        "scope" => "newyou_dispute_fixture",
        "reference" => payment_receipt.reference,
        "transaction" => payment.fixture_transaction_id,
        "id" => NewYou.Commerce.OfferFixtures.large_provider_id(),
        "amount" => context.paid.accepted.terms.amount_minor,
        "currency" => "ZAR",
        "revision" => 1,
        "outcome" => "contested"
      }

      assert {:ok, observation} = Commerce.FixtureDisputeEvidence.normalize_discovery(data)

      assert {:ok, receipt} =
               Commerce.FixtureDisputeEvidence.record_discovery(
                 :crypto.hash(:sha256, Jason.encode!(data)),
                 observation
               )

      assert receipt.state == :pending
      assert @denied = timely_owed_preserve(context, signed)
      assert_terminal_unchanged(context, context.active, context.held, sibling)
      assert :ok = Commerce.apply_fixture_dispute_receipt(receipt.id)
      assert @denied = timely_owed_preserve(context, signed)
      assert_terminal_unchanged(context, context.active, context.held, sibling)
      assert terminal_refund(refund) == refund
    end)
  end

  test "WELL-634 actual unclaimed original owed credit cannot manufacture technical custody" do
    P813HoldFixture.with_fixture(fn finance ->
      external_source_fixture(
        "en",
        2,
        fn _, paid, _, _, entry, right ->
          p = paid.recipient
          grant_external(p, entry)
          assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
          [unclaimed] = rows(Attempt, p)
          refund = terminal_staff_refund(finance, paid)

          signed =
            proof(%{
              scope: :external_assessment_owed_technical_failure,
              failure_operation: :external_progress_unavailable,
              attempt_id: a.id,
              claim_id: uuid(),
              attempt_operation_id: unclaimed.operation_id,
              revision: 1,
              deadline_us: DateTime.to_unix(unclaimed.deadline, :microsecond),
              recipient_receipt: entry,
              refund_id: refund.id
            })

          assert @denied = Temperament.preserve_external_owed_attempt(signed)
          assert [^unclaimed] = rows(Attempt, p)
          assert reload(right) == right
          assert_no_delivery(p, entry)
        end,
        &PaidFixtureBundle.with_paid_bundle/1
      )
    end)
  end

  test "WELL-634 actual staff owed commits before ordinary technical preserve" do
    owed_fixture("en", fn _, _, context, sibling, apply ->
      assert {{:ok, %{refund_id: refund_id}}, @denied} =
               contend_at_commit(owed_staff_holder(apply), fn ->
                 timely_technical_preserve(context, technical_proof(context))
               end)

      refund = Ash.get!(Commerce.FixtureRefund, refund_id, authorize?: false)
      assert [context.active] == rows(Attempt, context.p)
      signed = proof(owed_fields(context, refund.id))
      assert {:ok, %{state: :recovery_required}} = timely_owed_preserve(context, signed)
      assert_owed_preserved(context, sibling, refund)
    end)
  end

  defp owed_staff_holder(apply) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :commerce, :fixture_commercial_decision, :checkpoint]
      :ok = :telemetry.attach(key, event, &__MODULE__.owed_staff_checkpoint/4, {self(), barrier})

      try do
        apply.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def owed_staff_checkpoint(_, _, %{stage: :obligation_written}, {owner, barrier})
      when owner == self(), do: barrier.()

  def owed_staff_checkpoint(_, _, _, _), do: :ok

  test "WELL-634 ordinary technical preserve commits before actual staff owed" do
    owed_fixture("af", fn _, _, context, sibling, apply ->
      assert {{:ok, %{state: :recovery_required}}, {:ok, %{refund_id: refund_id}}} =
               contend(
                 fn -> timely_technical_preserve(context, technical_proof(context)) end,
                 apply,
                 fn ->
                   assert [context.active] == rows(Attempt, context.p)
                   assert reload(context.right) == context.held
                 end
               )

      refund = Ash.get!(Commerce.FixtureRefund, refund_id, authorize?: false)
      preserved = assert_owed_preserved(context, sibling, refund)
      revision = technical_row_revision(context.a.id)
      assert @denied = timely_technical_preserve(context, technical_proof(context))

      assert {:ok, %{state: :recovery_required}} =
               timely_owed_preserve(context, proof(owed_fields(context, refund.id)))

      assert [^preserved] = rows(Attempt, context.p)
      assert technical_row_revision(context.a.id) == revision
      assert_owed_preserved(context, sibling, refund)
    end)
  end

  test "WELL-634 pending settlement then processed and ended ack deny owed custody; W631 only closes" do
    owed_fixture("en", fn _, _, context, sibling, apply ->
      refund = owed_refund(apply)
      signed = proof(owed_fields(context, refund.id))
      assert {:ok, %{state: :recovery_required}} = timely_owed_preserve(context, signed)
      preserved = assert_owed_preserved(context, sibling, refund)
      revision = technical_row_revision(context.a.id)
      receipt = terminal_receipt(context, refund)
      assert @denied = timely_owed_preserve(context, signed)
      assert [^preserved] = rows(Attempt, context.p)
      assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
      assert @denied = timely_owed_preserve(context, signed)
      assert :ok = NewYou.Entitlements.apply_fixture_refund(refund.id)
      ended = reload(context.right)
      assert @denied = timely_owed_preserve(context, signed)
      assert :ok = Commerce.deliver_fixture_refund(refund.id)
      assert @denied = timely_owed_preserve(context, signed)
      assert technical_row_revision(context.a.id) == revision
      assert_terminal_unchanged(context, preserved, ended, sibling)

      assert {:ok, :closed} =
               Temperament.reconcile_external_attempt(
                 proof(terminal_fields(context, refund, receipt))
               )

      terminal_closed(context, preserved, ended, sibling)
    end)
  end

  test "WELL-634 actual owed custody outer rollback keeps original first admission unpreserved" do
    owed_fixture("af", fn _, _, context, sibling, apply ->
      refund = owed_refund(apply)
      signed = proof(owed_fields(context, refund.id))

      first = fn barrier ->
        Ash.transact(Attempt, fn ->
          assert {:ok, %{state: :recovery_required}} = timely_owed_preserve(context, signed)
          assert_owed_preserved(context, sibling, refund)
          barrier.()
          Ash.DataLayer.rollback(Attempt, :abort_owed_preservation)
        end)
      end

      assert {{:error, _}, {:ok, %{state: :recovery_required}}} =
               contend_at_commit(first, fn -> timely_owed_preserve(context, signed) end, fn ->
                 assert [context.active] == rows(Attempt, context.p)
                 assert reload(context.right) == context.held
                 assert reload(sibling) == sibling
                 assert terminal_refund(refund) == refund
               end)

      assert_owed_preserved(context, sibling, refund)
    end)
  end

  for boundary <- [:owner_lock, :marker_write_lock] do
    test "WELL-634 initial owed custody rolls back at natural #{boundary} deadline" do
      boundary = unquote(boundary)

      owed_fixture("en", fn _, _, context, sibling, apply ->
        refund = owed_refund(apply)
        deadline = DateTime.add(DateTime.utc_now(), 3, :second)
        shift_warning_deadline(context.a.id, deadline)
        [active] = rows(Attempt, context.p)
        context = %{context | active: active, a: %{context.a | deadline: deadline}}
        signed = proof(owed_fields(context, refund.id))
        revision = technical_row_revision(context.a.id)
        lock = fn -> hold_technical_boundary(boundary, context.p.account_id) end

        assert {_, @denied} =
                 contend(lock, fn -> Temperament.preserve_external_owed_attempt(signed) end, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 20)
                 end)

        assert [^active] = rows(Attempt, context.p)
        assert technical_row_revision(context.a.id) == revision
        assert reload(context.right) == context.held
        assert reload(sibling) == sibling
        assert terminal_refund(refund) == refund
        assert_no_delivery(context.p, context.entry)
      end)
    end
  end

  @tag timeout: 480_000
  test "WELL-634 actual fresh first owed custody preserve after precommit loss" do
    owed_fixture("en", fn f, binding, context, sibling, apply ->
      refund = owed_refund(apply)
      signed = proof(owed_fields(context, refund.id))
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_owed_restart(context, signed, source, "before")

      assert [context.active] == rows(Attempt, context.p)
      assert reload(context.right) == context.held
      assert reload(sibling) == sibling
      assert terminal_refund(refund) == refund
      assert_no_delivery(context.p, context.entry)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_owed_restart(context, signed, source, "recover")

      preserved = assert_owed_preserved(context, sibling, refund)
      revision = technical_row_revision(context.a.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_owed_restart(context, signed, source, "retry")

      assert [^preserved] = rows(Attempt, context.p)
      assert technical_row_revision(context.a.id) == revision
      assert_owed_preserved(context, sibling, refund)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_owed_restart(context, signed, source, "deny_current")

      assert_owed_preserved(context, sibling, refund)
    end)
  end

  @tag timeout: 480_000
  test "WELL-634 actual lost ACK after committed owed custody preserves exact original" do
    owed_fixture("af", fn _, _, context, sibling, apply ->
      refund = owed_refund(apply)
      signed = proof(owed_fields(context, refund.id))
      source = Application.fetch_env!(:new_you, @source)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_owed_restart(context, signed, source, "after")

      preserved = assert_owed_preserved(context, sibling, refund)
      revision = technical_row_revision(context.a.id)

      for cut <- ["retry", "deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_owed_restart(context, signed, source, cut)

        assert [^preserved] = rows(Attempt, context.p)
        assert technical_row_revision(context.a.id) == revision
        assert_owed_preserved(context, sibling, refund)
      end

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_owed_restart(context, signed, source, "deny_current")

      assert rows(Attempt, context.p) == []
      assert reload(context.right) == context.held
      assert reload(sibling) == sibling
      assert right_revision(context.right) == context.right_version
      assert terminal_refund(refund) == refund
      assert_no_delivery(context.p, context.entry)
    end)
  end

  defp external_owed_restart(context, signed, source, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well634_external_owed_restart.exs"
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
end
