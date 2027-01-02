defmodule NewYou.Temperament.ExternalAssessmentOrdinaryLifecycleTest do
  use ExUnit.Case, async: false

  alias NewYou.{Commerce, Communications, Identity, Temperament}
  alias NewYou.Communications.AssessmentReminder
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYou.Temperament.{Attempt, Attempts}

  import NewYou.ExternalInterpretationFixtures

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
    test "WELL-625 exact no-answer expiry never writes the original right (#{locale})" do
      locale = unquote(locale)

      fixture(locale, fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, locale, uuid())
        before = right_revision(right)

        at_attempt(a, -1, fn ->
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
          assert reload(right) == right
          assert [%{state: :active, claim_id: nil}] = rows(Attempt, p)
        end)

        at_attempt(a, 0, fn ->
          assert @denied = Attempts.expire(a.id)
          assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, a.id)
          assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, a.id)
          Application.delete_env(:new_you, @registry)
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
          register_recipient(p, entry)
          assert :ok = Identity.revoke_session(p.credentials)
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
        end)

        assert [%{state: :expired, claim_id: nil, answers: %{}}] = rows(Attempt, p)
        assert reload(right) == right
        assert right_revision(right) == before
        assert_no_delivery(p, entry)
      end)
    end

    test "WELL-625 claimed expiry rollback, fresh replay and same X successor (#{locale})" do
      locale = unquote(locale)

      fixture(locale, fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, locale, uuid())
        assert {:ok, saved} = save_external(p, a, 0, "o1")
        [active] = rows(Attempt, p)
        held = reload(right)
        claim = held.claim_id
        assert is_binary(claim) and active.claim_id == claim

        at_attempt(a, 0, fn ->
          P805.with_rejected_attempt_update(:release, fn reached? ->
            assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
            assert reached?.()
          end)
        end)

        assert reload(right) == held
        assert [^active] = rows(Attempt, p)

        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   at_attempt(a, 0, fn ->
                     assert {:ok, :expired} =
                              Temperament.expire_external_attempt(p.credentials, a.id)

                     assert reload(right) == right
                     Ash.DataLayer.rollback(Attempt, :abort_external_expiry)
                   end)
                 end)

        assert reload(right) == held
        assert [^active] = rows(Attempt, p)

        # The first committed return is discarded as an unavailable caller
        # acknowledgement. A different process reads the same durable terminal.
        first =
          P805.independent_fixture_task(fn ->
            at_attempt(a, 0, fn ->
              assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, a.id)
              :discarded_ack
            end)
          end)

        assert :discarded_ack = Task.await(first, 15_000)
        released_revision = right_revision(right)

        assert {:ok, :expired} =
                 P805.independent_fixture_task(fn ->
                   at_attempt(a, 1, fn ->
                     Temperament.expire_external_attempt(p.credentials, a.id)
                   end)
                 end)
                 |> Task.await(15_000)

        assert reload(right) == right
        assert right_revision(right) == released_revision

        assert [%{state: :expired, claim_id: ^claim, answers: answers, revision: revision}] =
                 rows(Attempt, p)

        assert answers == saved.answers and revision == saved.revision

        at_attempt(a, 1, fn ->
          assert {:ok, b} = Temperament.start_external_attempt(p.credentials, locale, uuid())
          assert b.id != a.id
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
          assert {:ok, _} = save_external(p, b, 0, "o2")
          next = reload(right)
          assert (next.id == right.id and next.claim_id) && next.claim_id != claim
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
          assert reload(right) == next
          assert @denied = Temperament.resume_external_attempt(p.credentials, a.id)

          at_attempt(b, 0, fn ->
            assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, b.id)
            final_revision = right_revision(right)
            assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, b.id)
            assert {:ok, :expired} = Temperament.expire_external_attempt(p.credentials, a.id)
            assert reload(right) == right
            assert right_revision(right) == final_revision
          end)
        end)

        assert length(rows(PlanRight, p)) == 2
        assert Enum.all?(rows(Attempt, p), &(&1.state == :expired))
        assert_no_delivery(p, entry)
      end)
    end
  end

  for order <- [:save_first, :expiry_first] do
    test "WELL-625 independent PostgreSQL save/expiry order #{order}" do
      order = unquote(order)

      fixture("en", fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())

        save = fn -> at_attempt(a, -1, fn -> save_external(p, a, 0, "o1") end) end

        expire = fn ->
          at_attempt(a, 0, fn ->
            Temperament.expire_external_attempt(p.credentials, a.id)
          end)
        end

        assert_save_expiry_order(order, save, expire, p)

        assert reload(right) == right
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp assert_save_expiry_order(:save_first, save, expire, p) do
    assert {{:ok, %{revision: 1}}, {:ok, :expired}} = contend(save, expire)
    assert [%{state: :expired, claim_id: claim, revision: 1}] = rows(Attempt, p)
    assert claim
  end

  defp assert_save_expiry_order(:expiry_first, save, expire, p) do
    assert {{:ok, :expired}, @denied} = contend(expire, save)
    assert [%{state: :expired, claim_id: nil, revision: 0}] = rows(Attempt, p)
  end

  test "WELL-625 denied current receipt, source, restriction or revoked session cannot expire A" do
    fixture("en", fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
      assert {:ok, _} = save_external(p, a, 0, "o1")
      [active] = rows(Attempt, p)
      held = reload(right)
      foreign = verified_party()

      at_attempt(a, 0, fn ->
        assert @denied = Temperament.expire_external_attempt(foreign.credentials, a.id)
        assert @denied = Temperament.expire_external_attempt(p.credentials, "bad")
        Application.delete_env(:new_you, @registry)
        assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
        register_recipient(p, entry)

        assert {:ok, suspended} =
                 Ash.update(held, %{}, action: :suspend_component, authorize?: false)

        assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)

        assert {:ok, _} =
                 Ash.update(suspended, %{}, action: :restore_component, authorize?: false)

        assert [^active] = rows(Attempt, p)
        assert reload(right) == held

        assert :ok = Identity.revoke_session(p.credentials)
        assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, fresh} = Identity.PasswordSession.issue_current(account)
        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Temperament.expire_external_attempt(fresh, a.id)
      end)

      assert [^active] = rows(Attempt, p)
      assert reload(right) == held
      assert_no_delivery(p, entry)
    end)
  end

  test "WELL-625 actual purpose withdrawal denies the erased attempt without new release" do
    fixture("af", fn _, paid, _, _, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "af", uuid())
      assert {:ok, _} = save_external(p, a, 0, "o1")

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
               )

      before = reload(right)
      assert [] == rows(Attempt, p)

      at_attempt(a, 0, fn ->
        assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
      end)

      assert reload(right) == before
      assert [] == rows(Attempt, p)
    end)
  end

  for order <- [:correction_first, :expiry_first] do
    test "WELL-625 ordinary expiry and actual refund commitment order #{order}" do
      order = unquote(order)

      expiry_distinct_payer_fixture(fn _, paid, _, _, entry, right ->
        p = paid.recipient
        refund = expiry_refund(paid)
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
        assert {:ok, _} = save_external(p, a, 0, "o1")
        first = reload(right).claim_id

        expire = fn ->
          at_attempt(a, 0, fn ->
            Temperament.expire_external_attempt(p.credentials, a.id)
          end)
        end

        assert {:error, :refund_unavailable} =
                 Commerce.dispatch_fixture_refund(p.credentials, refund.id)

        at_attempt(a, 0, fn ->
          assert @denied = Temperament.expire_external_attempt(paid.payer.credentials, a.id)
        end)

        dispatch = fn -> Commerce.dispatch_fixture_refund(paid.payer.credentials, refund.id) end

        assert_refund_expiry_order(order, dispatch, expire, p, right, first)

        assert reload(right).id == right.id
        assert @denied = expire.()
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp assert_refund_expiry_order(:correction_first, dispatch, expire, p, right, first) do
    assert {{:ok, %{claim_id: refund_claim}}, @denied} =
             contend_at_commit(expiry_refund_holder(dispatch), expire)

    assert is_binary(refund_claim)
    assert [%{state: :active, claim_id: ^first}] = rows(Attempt, p)
    assert reload(right).claim_id == first
  end

  defp assert_refund_expiry_order(:expiry_first, dispatch, expire, p, right, first) do
    assert {{:ok, :expired}, {:ok, %{claim_id: refund_claim}}} = contend(expire, dispatch)

    assert is_binary(refund_claim)
    assert [%{state: :expired, claim_id: ^first}] = rows(Attempt, p)
    assert is_nil(reload(right).claim_id)
  end

  defp expiry_refund(paid) do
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

  defp expiry_refund_holder(dispatch) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :commerce, :fixture_refund, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.expiry_refund_checkpoint/4, {self(), barrier})

      try do
        dispatch.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def expiry_refund_checkpoint(_, _, %{stage: :claim_written}, {owner, barrier})
      when owner == self(),
      do: barrier.()

  def expiry_refund_checkpoint(_, _, _, _), do: :ok

  for protected_state <- [:technical_storage, :accepted_storage] do
    test "WELL-625 inert #{protected_state} fence denies ordinary expiry without acceptance claim" do
      protected_state = unquote(protected_state)

      fixture("af", fn _, paid, _, binding, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "af", uuid())
        assert {:ok, _} = save_external(p, a, 0, "o1")
        [active] = rows(Attempt, p)
        held = reload(right)

        # Direct private storage fixtures only, not real external technical or
        # accepted-submit authority. Verify the immutable existing fences.
        protect_expiry_storage(protected_state, active, binding)

        [protected] = rows(Attempt, p)

        at_attempt(a, 1, fn ->
          assert @denied = Temperament.expire_external_attempt(p.credentials, a.id)
          assert @denied = Attempts.expire(a.id)
        end)

        assert [^protected] = rows(Attempt, p)
        assert reload(right) == held
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp protect_expiry_storage(:technical_storage, active, _binding) do
    assert {:ok, _} = Ash.update(active, %{}, action: :preserve, authorize?: false)
  end

  defp protect_expiry_storage(:accepted_storage, active, binding) do
    assert {:ok, _} =
             Ash.update(
               active,
               %{
                 accepted_at: DateTime.utc_now(),
                 submission_operation_id: uuid(),
                 expected_candidate_digest: binding.digest,
                 expected_revision: active.revision,
                 expected_claim_id: active.claim_id,
                 expected_candidate_id: active.candidate_id
               },
               action: :freeze_storage,
               authorize?: false
             )
  end

  for locale <- ~w(en af), order <- [:submit_first, :expiry_first] do
    test "WELL-625 integrated actual external submit/expiry #{order} (#{locale})" do
      locale = unquote(locale)
      order = unquote(order)

      fixture(locale, 2, fn _, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        submit = fn -> timely_external_submit(context) end
        expire = fn -> boundary_external_expire(context) end
        assert_integrated_submit_expiry(order, submit, expire, context)
      end)
    end
  end

  test "WELL-625 actual accepted freeze and cutoff rollback while original expiry waits" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      context = external_submit_expiry_context(paid, binding, entry, right, "en")

      holder = fn barrier ->
        Ash.transact(Attempt, fn ->
          assert {:ok, receipt} = timely_external_submit(context)
          assert cutoff(paid) == receipt.accepted_at
          assert [%{accepted_at: accepted}] = rows(Attempt, context.p)
          assert accepted == receipt.accepted_at
          assert reload(right) == context.held
          barrier.()
          Ash.DataLayer.rollback(Attempt, :abort_real_external_acceptance)
        end)
      end

      assert {{:error, _}, {:ok, :expired}} =
               contend_at_commit(
                 holder,
                 fn -> boundary_external_expire(context) end,
                 fn ->
                   # This third, independent observer must still see the
                   # committed unfinished state while the waiter is blocked.
                   assert [context.active] == rows(Attempt, context.p)
                   assert reload(right) == context.held
                   assert is_nil(cutoff(paid)) and is_nil(result(context.a))
                 end
               )

      assert_expired_without_acceptance(context)
      assert_no_delivery(context.p, entry)
    end)
  end

  for locale <- ~w(en af) do
    test "WELL-626 exact due warning proof and current same attempt while claimed (#{locale})" do
      locale = unquote(locale)

      fixture(locale, fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, locale, uuid())
        [row] = rows(Attempt, p)
        fields = warning_fields(row, entry)
        signed = proof(fields)
        before_right = right_revision(right)
        foreign = verified_party()

        at_warning(row, -1, fn ->
          assert @denied = Communications.execute_external_assessment_warning(signed)
          assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
          assert is_nil(warning_receipt(a.id))
        end)

        at_warning(row, 0, fn ->
          assert @denied = Communications.execute_assessment_warning(a.id)

          for invalid <- [
                proof(Map.put(fields, :unexpected, true)),
                proof(%{fields | scope: :assessment_technical_failure}),
                proof(%{fields | attempt_id: uuid()}),
                proof(%{fields | claim_id: uuid()}),
                proof(%{fields | warning_at_us: fields.warning_at_us - 1}),
                proof(%{fields | deadline_us: fields.deadline_us + 1}),
                proof(%{fields | warning_at_us: -1, deadline_us: 172_800_000_000 - 1}),
                proof(%{
                  fields
                  | warning_at_us: 253_402_300_799_999_999,
                    deadline_us: 253_402_300_799_999_999 + 172_800_000_000
                }),
                proof(put_in(fields.recipient_receipt.right_id, uuid())),
                proof(put_in(fields.recipient_receipt.binding.digest, String.duplicate("f", 64))),
                proof(
                  put_in(fields.recipient_receipt.source_digest, String.duplicate("f", 4096))
                ),
                proof(put_in(fields.recipient_receipt.locale, opposite(locale))),
                %{signed | signature: <<0::256>>},
                %{fields: fields}
              ] do
            assert @denied = Communications.execute_external_assessment_warning(invalid)
            assert is_nil(warning_receipt(a.id))
          end

          assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
          assert %{outcome: :posted} = warning_receipt(a.id)
          receipt_version = warning_receipt_revision(a.id)
          assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
          assert warning_receipt_revision(a.id) == receipt_version
          assert {:ok, message} = Communications.external_assessment_warning(p.credentials, a.id)
          assert message == exact_warning_copy(locale, row.deadline)
          assert @denied = Communications.external_assessment_warning(foreign.credentials, a.id)
          assert @denied = Communications.assessment_warning(p.credentials, a.id)
          assert reload(right) == right and right_revision(right) == before_right
          assert [^row] = rows(Attempt, p)

          assert {:ok, _} = save_external(p, a, 0, "o1")
          [claimed] = rows(Attempt, p)
          held = reload(right)
          held_version = right_revision(right)
          assert held.claim_id == claimed.claim_id and is_binary(held.claim_id)
          assert @denied = Communications.execute_external_assessment_warning(signed)

          assert {:ok, :posted} =
                   Communications.execute_external_assessment_warning(
                     proof(warning_fields(claimed, entry))
                   )

          assert warning_receipt_revision(a.id) == receipt_version
          assert {:ok, ^message} = Communications.external_assessment_warning(p.credentials, a.id)
          assert reload(right) == held and right_revision(right) == held_version
          assert [^claimed] = rows(Attempt, p)

          at_attempt(a, 0, fn ->
            assert @denied =
                     Communications.execute_external_assessment_warning(
                       proof(warning_fields(claimed, entry))
                     )

            assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
          end)

          assert warning_receipt_revision(a.id) == receipt_version
          assert reload(right) == held and right_revision(right) == held_version
          assert [^claimed] = rows(Attempt, p)
        end)

        assert_no_delivery(p, entry)
      end)
    end

    test "WELL-626 committed-only warning read and exact rollback/lost ACK (#{locale})" do
      locale = unquote(locale)

      fixture(locale, fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, locale, uuid())
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))
        version = right_revision(right)

        at_warning(row, 0, fn ->
          P805.with_rejected_insert("communications_assessment_reminders", fn reached? ->
            assert @denied = Communications.execute_external_assessment_warning(signed)
            assert reached?.()
          end)

          assert is_nil(warning_receipt(a.id))

          assert {:error, _} =
                   Ash.transact(AssessmentReminder, fn ->
                     assert {:ok, :posted} =
                              Communications.execute_external_assessment_warning(signed)

                     assert %{outcome: :posted} = warning_receipt(a.id)

                     assert @denied =
                              Communications.external_assessment_warning(p.credentials, a.id)

                     Ash.DataLayer.rollback(AssessmentReminder, :abort_external_warning)
                   end)

          assert is_nil(warning_receipt(a.id))
        end)

        first =
          P805.independent_fixture_task(fn ->
            at_warning(row, 0, fn ->
              assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
              :discarded_warning_ack
            end)
          end)

        assert :discarded_warning_ack = Task.await(first, 15_000)
        receipt_version = warning_receipt_revision(a.id)

        assert {:ok, message} =
                 P805.independent_fixture_task(fn ->
                   at_warning(row, 1, fn ->
                     assert {:ok, :posted} =
                              Communications.execute_external_assessment_warning(signed)

                     Communications.external_assessment_warning(p.credentials, a.id)
                   end)
                 end)
                 |> Task.await(15_000)

        assert message == exact_warning_copy(locale, row.deadline)
        assert warning_receipt_revision(a.id) == receipt_version
        assert reload(right) == right and right_revision(right) == version
        assert [^row] = rows(Attempt, p)
        assert_no_delivery(p, entry)
      end)
    end
  end

  for order <- [:post_first, :claim_first] do
    test "WELL-626 independent original warning/claim order #{order}" do
      order = unquote(order)

      fixture("en", fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))

        post = fn ->
          at_warning(row, 0, fn -> Communications.execute_external_assessment_warning(signed) end)
        end

        save = fn -> at_warning(row, 0, fn -> save_external(p, a, 0, "o1") end) end

        assert_warning_claim_order(order, post, save, a)
        [claimed] = rows(Attempt, p)
        held = reload(right)
        assert is_binary(held.claim_id) and held.claim_id == claimed.claim_id
        version = right_revision(right)

        at_warning(row, 1, fn ->
          assert @denied = Communications.execute_external_assessment_warning(signed)

          assert {:ok, :posted} =
                   Communications.execute_external_assessment_warning(
                     proof(warning_fields(claimed, entry))
                   )

          assert {:ok, message} = Communications.external_assessment_warning(p.credentials, a.id)
          assert message == exact_warning_copy("en", row.deadline)
        end)

        assert %{outcome: :posted} = warning_receipt(a.id)
        assert reload(right) == held and right_revision(right) == version
        assert [^claimed] = rows(Attempt, p)
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp assert_warning_claim_order(:post_first, post, save, a) do
    assert {{:ok, :posted}, {:ok, %{revision: 1}}} = contend(post, save)
    assert %{outcome: :posted} = warning_receipt(a.id)
  end

  defp assert_warning_claim_order(:claim_first, post, save, a) do
    assert {{:ok, %{revision: 1}}, @denied} = contend(save, post)
    assert is_nil(warning_receipt(a.id))
  end

  for order <- [:post_first, :expiry_first] do
    test "WELL-626 independent warning versus exact ordinary expiry #{order}" do
      order = unquote(order)

      fixture("af", fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "af", uuid())
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))
        version = right_revision(right)

        post = fn ->
          at_attempt(a, -1, fn -> Communications.execute_external_assessment_warning(signed) end)
        end

        expire = fn ->
          at_attempt(a, 0, fn -> Temperament.expire_external_attempt(p.credentials, a.id) end)
        end

        assert_warning_expiry_order(order, post, expire, a)
        assert @denied = post.()

        at_attempt(a, -1, fn ->
          assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        end)

        assert [%{state: :expired, deadline: deadline, claim_id: nil}] = rows(Attempt, p)
        assert deadline == row.deadline
        assert reload(right) == right and right_revision(right) == version
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp assert_warning_expiry_order(:post_first, post, expire, a) do
    assert {{:ok, :posted}, {:ok, :expired}} = contend(post, expire)
    assert %{outcome: :posted} = warning_receipt(a.id)
  end

  defp assert_warning_expiry_order(:expiry_first, post, expire, a) do
    assert {{:ok, :expired}, @denied} = contend(expire, post)
    assert is_nil(warning_receipt(a.id))
  end

  for order <- [:post_first, :correction_first] do
    test "WELL-626 independent warning versus distinct payer refund commitment #{order}" do
      order = unquote(order)

      expiry_distinct_payer_fixture(fn _, paid, _, _, entry, right ->
        p = paid.recipient
        refund = expiry_refund(paid)
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))

        post = fn ->
          at_warning(row, 0, fn -> Communications.execute_external_assessment_warning(signed) end)
        end

        dispatch = fn -> Commerce.dispatch_fixture_refund(paid.payer.credentials, refund.id) end

        at_warning(row, 0, fn ->
          assert @denied =
                   Communications.external_assessment_warning(paid.payer.credentials, a.id)
        end)

        assert_warning_correction_order(order, post, dispatch, a)
        assert @denied = post.()

        at_warning(row, 1, fn ->
          assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        end)

        assert [^row] = rows(Attempt, p)
        assert reload(right).id == right.id and is_nil(reload(right).claim_id)
        assert_no_delivery(p, entry)
      end)
    end
  end

  defp assert_warning_correction_order(:post_first, post, dispatch, a) do
    assert {{:ok, :posted}, {:ok, %{claim_id: claim}}} = contend(post, dispatch)
    assert is_binary(claim)
    assert %{outcome: :posted} = warning_receipt(a.id)
  end

  defp assert_warning_correction_order(:correction_first, post, dispatch, a) do
    assert {{:ok, %{claim_id: claim}}, @denied} =
             contend_at_commit(expiry_refund_holder(dispatch), post)

    assert is_binary(claim)
    assert is_nil(warning_receipt(a.id))
  end

  test "WELL-626 revoked reader, missing source/receipt, suspension and withdrawal hide warning" do
    fixture("en", fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
      [row] = rows(Attempt, p)
      signed = proof(warning_fields(row, entry))

      at_warning(row, 0, fn ->
        assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
        version = warning_receipt_revision(a.id)
        Application.delete_env(:new_you, @registry)
        assert @denied = Communications.execute_external_assessment_warning(signed)
        assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        register_recipient(p, entry)
        source_registry = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        assert @denied = Communications.execute_external_assessment_warning(signed)
        assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        Application.put_env(:new_you, @source, source_registry)

        assert {:ok, suspended} =
                 Ash.update(right, %{}, action: :suspend_component, authorize?: false)

        assert @denied = Communications.execute_external_assessment_warning(signed)
        assert @denied = Communications.external_assessment_warning(p.credentials, a.id)

        assert {:ok, _} =
                 Ash.update(suspended, %{}, action: :restore_component, authorize?: false)

        assert :ok = Identity.revoke_session(p.credentials)
        assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        # The signed owner fixture does not borrow one user session. Current
        # synthetic subject/source authority still permits an idempotent ACK.
        assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, fresh} = Identity.PasswordSession.issue_current(account)
        assert {:ok, _} = Communications.external_assessment_warning(fresh, a.id)

        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Communications.execute_external_assessment_warning(signed)
        assert @denied = Communications.external_assessment_warning(fresh, a.id)
        assert warning_receipt_revision(a.id) == version
      end)

      assert [^row] = rows(Attempt, p)
      assert reload(right) == right
      assert_no_delivery(p, entry)
    end)
  end

  test "WELL-626 current purpose erasure removes committed warning and denies old proof" do
    fixture("af", fn _, paid, _, _, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "af", uuid())
      [row] = rows(Attempt, p)
      signed = proof(warning_fields(row, entry))

      at_warning(row, 0, fn ->
        assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
        assert {:ok, _} = Communications.external_assessment_warning(p.credentials, a.id)

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert [] == rows(Attempt, p)
        assert is_nil(warning_receipt(a.id))
        assert @denied = Communications.execute_external_assessment_warning(signed)
        assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
      end)

      assert reload(right) == right
    end)
  end

  for state <- [:technical_storage, :accepted_storage] do
    test "WELL-626 inert #{state} fence hides already posted warning" do
      state = unquote(state)

      fixture("af", fn _, paid, _, binding, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "af", uuid())
        assert {:ok, _} = save_external(p, a, 0, "o1")
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))
        held = reload(right)

        at_warning(row, 0, fn ->
          assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
          assert {:ok, _} = Communications.external_assessment_warning(p.credentials, a.id)
        end)

        version = warning_receipt_revision(a.id)
        protect_expiry_storage(state, row, binding)
        [protected] = rows(Attempt, p)

        at_warning(row, 1, fn ->
          assert @denied = Communications.execute_external_assessment_warning(signed)
          assert @denied = Communications.external_assessment_warning(p.credentials, a.id)
        end)

        assert warning_receipt_revision(a.id) == version
        assert [^protected] = rows(Attempt, p)
        assert reload(right) == held
        assert_no_delivery(p, entry)
      end)
    end
  end

  for boundary <- [:owner_lock, :receipt_write_lock] do
    test "WELL-626 actual deadline passes during #{boundary}" do
      boundary = unquote(boundary)

      fixture("en", fn _, paid, _, _, entry, right ->
        p = paid.recipient
        grant_external(p, entry)
        assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
        deadline = DateTime.add(DateTime.utc_now(), 3, :second)
        shift_warning_deadline(a.id, deadline)
        [row] = rows(Attempt, p)
        signed = proof(warning_fields(row, entry))
        version = right_revision(right)
        lock = fn -> hold_warning_boundary(boundary, p.account_id) end
        post = fn -> Communications.execute_external_assessment_warning(signed) end

        assert {_, @denied} =
                 contend(lock, post, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 20)
                 end)

        assert is_nil(warning_receipt(a.id))
        assert [^row] = rows(Attempt, p)
        assert reload(right) == right and right_revision(right) == version
        assert_no_delivery(p, entry)
      end)
    end
  end

  test "WELL-626 committed inbox becomes stale while the receipt read waits past deadline" do
    fixture("en", fn _, paid, _, _, entry, right ->
      p = paid.recipient
      grant_external(p, entry)
      assert {:ok, a} = Temperament.start_external_attempt(p.credentials, "en", uuid())
      deadline = DateTime.add(DateTime.utc_now(), 3, :second)
      shift_warning_deadline(a.id, deadline)
      [row] = rows(Attempt, p)
      signed = proof(warning_fields(row, entry))
      version = right_revision(right)
      assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)
      receipt_version = warning_receipt_revision(a.id)
      lock = fn -> hold_warning_boundary(:receipt_read_lock, p.account_id) end
      read = fn -> Communications.external_assessment_warning(p.credentials, a.id) end

      assert {_, @denied} =
               contend(lock, read, fn ->
                 now = DateTime.utc_now()
                 assert DateTime.before?(now, deadline)
                 Process.sleep(DateTime.diff(deadline, now, :millisecond) + 20)
               end)

      assert %{outcome: :posted} = warning_receipt(a.id)
      assert warning_receipt_revision(a.id) == receipt_version
      assert [^row] = rows(Attempt, p)
      assert reload(right) == right and right_revision(right) == version
      assert_no_delivery(p, entry)
    end)
  end

  defp exact_warning_copy("en", deadline) do
    time = deadline |> DateTime.add(2, :hour) |> Calendar.strftime("%d/%m/%Y %H:%M:%S.%f SAST")

    %{
      subject: "Assessment reminder",
      body:
        "Your unfinished assessment expires at #{time}. Complete and submit it before this deadline."
    }
  end

  defp exact_warning_copy("af", deadline) do
    time = deadline |> DateTime.add(2, :hour) |> Calendar.strftime("%Y-%m-%d %H:%M:%S.%f SAST")

    %{
      subject: "Herinnering aan jou assessering",
      body:
        "Jou onvoltooide assessering verval op #{time}. Voltooi en dien dit voor hierdie sperdatum in."
    }
  end

  for locale <- ~w(en af), order <- [:submit_first, :post_first] do
    test "WELL-626 actual external accepted submit versus warning #{locale} #{order}" do
      locale = unquote(locale)
      order = unquote(order)

      fixture(locale, 2, fn _, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        signed = proof(warning_fields(context.active, entry))

        post = fn ->
          at_attempt(context.a, -1, fn ->
            Communications.execute_external_assessment_warning(signed)
          end)
        end

        submit = fn -> timely_external_submit(context) end
        {receipt, warning} = assert_warning_submit_order(order, post, submit, context.a)
        assert receipt.state == :accepted_pending
        assert receipt.operation_id == context.request.operation_id
        assert receipt.accepted_at == DateTime.add(context.a.deadline, -1, :microsecond)
        assert cutoff(paid) == receipt.accepted_at
        assert [frozen] = rows(Attempt, context.p)
        assert frozen.accepted_at == receipt.accepted_at
        assert frozen.claim_id == context.held.claim_id
        assert frozen.frozen_revision == 2
        assert frozen.frozen_candidate_digest == binding.digest
        assert frozen.frozen_method_digest == entry.method_pin.digest
        assert frozen.frozen_source_digest == entry.source_digest
        assert frozen.answers == context.active.answers
        assert frozen.deadline == context.active.deadline
        warning_version = warning_revision(warning, context.a.id)
        assert is_nil(result(context.a))

        at_attempt(context.a, -1, fn ->
          assert @denied = Communications.execute_external_assessment_warning(signed)

          assert @denied =
                   Communications.external_assessment_warning(context.p.credentials, context.a.id)

          assert @denied = Communications.execute_assessment_warning(context.a.id)
          assert @denied = Communications.assessment_warning(context.p.credentials, context.a.id)
        end)

        at_attempt(context.a, 1, fn ->
          assert {:ok, ^receipt} =
                   Temperament.submit_external_attempt(
                     context.p.credentials,
                     context.a.id,
                     context.request
                   )

          assert {:ok, %{state: :result_prepared}} =
                   Temperament.recover_external_submission(context.p.credentials, context.a.id)

          actual = result(context.a)
          assert actual.submission_operation_id == receipt.operation_id
          assert actual.method_digest == entry.method_pin.digest
          assert actual.source_digest == entry.source_digest

          assert actual.projection["raw"] == %{
                   "axis_w" => 1,
                   "axis_x" => 1,
                   "axis_y" => 0,
                   "axis_z" => 0
                 }

          assert is_nil(stored_external_report(actual.id))
          assert @denied = Communications.execute_external_assessment_warning(signed)

          assert @denied =
                   Communications.external_assessment_warning(context.p.credentials, context.a.id)
        end)

        assert_warning_unchanged(warning, context.a.id, warning_version)
        assert [^frozen] = rows(Attempt, context.p)
        assert reload(right) == context.held
        assert right_revision(right) == context.right_version
        assert cutoff(paid) == receipt.accepted_at
        assert %{status: :none} = external_report_history(context.p)
        assert_warning_no_native_delivery(context.p, entry)
      end)
    end
  end

  for locale <- ~w(en af) do
    test "WELL-626 posted warning remains immutable and hidden after actual external delivery #{locale}" do
      locale = unquote(locale)

      fixture(locale, 2, fn f, paid, _, binding, entry, right ->
        context = external_submit_expiry_context(paid, binding, entry, right, locale)
        signed = proof(warning_fields(context.active, entry))

        at_warning(context.active, 0, fn ->
          assert {:ok, :posted} = Communications.execute_external_assessment_warning(signed)

          assert {:ok, message} =
                   Communications.external_assessment_warning(context.p.credentials, context.a.id)

          assert message == exact_warning_copy(locale, context.active.deadline)
        end)

        assert %{outcome: :posted} = warning = warning_receipt(context.a.id)
        warning_version = warning_receipt_revision(context.a.id)
        assert_warning_no_native_delivery(context.p, entry)
        assert {:ok, accepted} = timely_external_submit(context)
        assert accepted.accepted_at == DateTime.add(context.a.deadline, -1, :microsecond)
        assert cutoff(paid) == accepted.accepted_at

        at_attempt(context.a, -1, fn ->
          assert_hidden_warning(context, signed)
        end)

        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        at = DateTime.add(context.a.deadline, 1, :microsecond)

        with_warning_delivery_clock(at, fn ->
          at_attempt(context.a, 1, fn ->
            assert_actual_warning_delivery(context, signed, warning, warning_version, at)
          end)
        end)
      end)
    end
  end

  defp with_warning_delivery_clock(at, run) do
    key = {NewYou.Temperament.Deliveries, :clock}
    previous = Process.get(key)
    Process.put(key, at)

    try do
      run.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
  end

  defp assert_actual_warning_delivery(context, signed, warning, warning_version, at) do
    assert {:ok, %{state: :result_prepared}} =
             Temperament.recover_external_submission(context.p.credentials, context.a.id)

    raw = result(context.a)

    assert {:ok, %{state: :report_prepared}} =
             Temperament.recover_external_report(context.p.credentials, context.a.id)

    report = stored_external_report(raw.id)
    operation = uuid()

    authority =
      proof(
        external_delivery_fields(
          context.p,
          context.a,
          context.request.binding,
          raw,
          report,
          context.held,
          operation
        )
      )

    deliver = fn ->
      Temperament.deliver_external_report(
        context.p.credentials,
        context.a.id,
        operation,
        authority
      )
    end

    assert {:ok, receipt} = deliver.()
    id = receipt.delivery_ref
    assert receipt.successful_at == at

    {history, delivered, consumed, right_version} =
      assert_warning_delivery_facts(context, id, at)

    assert [availability] = warning_delivery_availabilities(context)
    assert availability.id == id and availability.report_id == report.id
    assert availability.operation_id == operation

    assert {:ok, read} = Temperament.read_external_delivered_report(context.p.credentials, id)
    assert read.sections == report.sections and read.report_ref == report.id
    assert {:ok, ^receipt} = P805.independent_fixture_task(deliver) |> Task.await(15_000)
    assert {:ok, ^read} = Temperament.read_external_delivered_report(context.p.credentials, id)

    # Deny even at the original still-due pre-deadline clock: the actual
    # consumed/accepted state, not merely elapsed time, bars warning access.
    at_attempt(context.a, -1, fn -> assert_hidden_warning(context, signed) end)
    assert_hidden_warning(context, signed)
    assert_warning_unchanged(warning, context.a.id, warning_version)
    assert reload(context.right) == consumed and right_revision(context.right) == right_version
    assert [^history] = delivery_history(context.p.account_id)
    assert [^availability] = warning_delivery_availabilities(context)
    assert [^delivered] = rows(Attempt, context.p)
    assert cutoff(context.paid) == raw.accepted_at
    assert result(context.a) == raw
    assert stored_external_report(raw.id) == report
  end

  defp assert_warning_delivery_facts(context, id, at) do
    assert [history] = delivery_history(context.p.account_id)
    assert history.id == id and history.successful_at == at
    assert history.right_id == context.held.id and history.claim_id == context.held.claim_id
    assert [delivered] = rows(Attempt, context.p)
    assert delivered.state == :delivered and delivered.delivery_id == id
    consumed = reload(context.right)
    assert consumed.state == :consumed and consumed.id == context.held.id
    assert consumed.claim_id == context.held.claim_id and consumed.consumed_delivery_id == id
    assert consumed.consumed_at == at
    right_version = right_revision(context.right)
    {history, delivered, consumed, right_version}
  end

  defp warning_revision(nil, _id), do: nil

  defp warning_revision(%AssessmentReminder{}, id), do: warning_receipt_revision(id)

  defp assert_warning_unchanged(nil, id, nil), do: assert(is_nil(warning_receipt(id)))

  defp assert_warning_unchanged(%AssessmentReminder{} = warning, id, revision) do
    assert warning_receipt(id) == warning
    assert warning_receipt_revision(id) == revision
  end

  defp assert_warning_submit_order(:submit_first, post, submit, attempt) do
    assert {{:ok, receipt}, @denied} = contend(submit, post)
    assert is_nil(warning_receipt(attempt.id))
    {receipt, nil}
  end

  defp assert_warning_submit_order(:post_first, post, submit, attempt) do
    assert {{:ok, :posted}, {:ok, receipt}} = contend(post, submit)
    assert %{outcome: :posted} = warning = warning_receipt(attempt.id)
    {receipt, warning}
  end
end
