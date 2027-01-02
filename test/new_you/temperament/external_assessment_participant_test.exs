defmodule NewYou.Temperament.ExternalAssessmentParticipantTest do
  use ExUnit.Case, async: false

  alias NewYou.{Commerce, Communications, Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYou.Temperament.{AssessmentResult, Attempt, Attempts, CandidatePackage}

  import NewYou.CandidateFixtures
  import NewYou.ExternalAssessmentFixtures
  import NewYou.Proof.DeclarationFixtures, only: [rows: 2, contend: 2, contend_at_commit: 2]
  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0]

  require Ash.Query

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
    test "receipt-bound actual checkout, same right, isolated selected locale and denied generic routes (#{locale})" do
      locale = unquote(locale)

      fixture(locale, fn f, paid, subject, binding, entry, right ->
        p = paid.recipient
        credentials = p.credentials
        other = verified_party()
        operation = uuid()

        assert @denied = Temperament.start_external_attempt(credentials, locale, operation)
        assert [] == rows(Attempt, p)

        for bad <- [
              %{entry | recipient_id: other.account_id},
              %{entry | purchase_id: uuid()},
              %{entry | payment_id: uuid()},
              %{entry | right_id: uuid()},
              %{entry | author_id: uuid()},
              put_in(entry.binding.digest, String.duplicate("f", 64)),
              put_in(entry.method_pin.digest, String.duplicate("f", 64)),
              %{entry | source_digest: String.duplicate("f", 64)},
              %{entry | locale: opposite(locale)}
            ] do
          register_recipient(p, bad)
          assert @denied = Temperament.start_external_attempt(credentials, locale, operation)
          assert [] == rows(Attempt, p)
        end

        register_recipient(p, entry)
        assert @denied = Temperament.start_external_attempt(credentials, locale, operation)

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: p.account_id})
                 )

        assert @denied = Temperament.start_external_attempt(other.credentials, locale, operation)

        assert @denied =
                 Temperament.start_external_attempt(credentials, opposite(locale), operation)

        assert @denied = Temperament.start_external_attempt(credentials, locale, "bad")
        assert [] == rows(Attempt, p)
        assert reload(right) == right

        request = %{
          purchase_id: entry.purchase_id,
          author_id: f.author.id,
          locale: locale,
          binding: binding,
          operation_id: operation
        }

        assert @denied = Temperament.start_attempt(credentials, request)
        assert @denied = Temperament.start_participant_assessment(credentials, locale, operation)
        assert @denied = Temperament.eligible_version(f.author.id, locale)
        assert @denied = NewYou.Temperament.PresentedQuestions.render(subject, binding, locale)

        assert {:ok, %{state: :active, binding: ^binding, locale: ^locale} = attempt} =
                 Temperament.start_external_attempt(credentials, locale, operation)

        assert DateTime.diff(attempt.deadline, attempt.started_at) == 720 * 3600

        assert {:ok, ^attempt} =
                 Temperament.start_external_attempt(credentials, locale, operation)

        assert @denied = Temperament.start_external_attempt(credentials, locale, uuid())
        assert reload(right) == right

        assert {:ok,
                %{
                  questions: [%{id: "q1", label: label, options: choices}],
                  revision: 0,
                  answers: %{}
                }} =
                 Temperament.external_assessment_screen(credentials, attempt.id)

        assert label == subject[locale]["q1"]["text"]
        assert length(choices) == 4
        assert @denied = Temperament.external_assessment_screen(other.credentials, attempt.id)
        assert @denied = Temperament.attempt_status(credentials, attempt.id)
        assert @denied = Temperament.resume_attempt(credentials, attempt.id)

        assert @denied =
                 Temperament.participant_assessment(credentials, locale, {:screen, attempt.id})

        assert @denied = Temperament.participant_assessment(credentials, locale, :screen)
        assert @denied = Temperament.participant_assessment(credentials, locale, :home)
        assert @denied = Temperament.start_attempt(credentials, request)

        input = %{binding: binding, locale: locale, revision: 0, change: %{"q1" => "o1"}}
        assert @denied = Temperament.save_progress(credentials, attempt.id, input)
        assert @denied = Temperament.save_external_progress(other.credentials, attempt.id, input)

        assert @denied =
                 Temperament.save_external_progress(credentials, attempt.id, %{
                   input
                   | change: %{"q1" => "missing"}
                 })

        assert @denied =
                 Temperament.save_external_progress(credentials, attempt.id, %{
                   input
                   | locale: opposite(locale)
                 })

        assert reload(right) == right

        assert {:ok, %{revision: 1, answers: %{"q1" => "o1"}} = saved} =
                 Temperament.save_external_progress(credentials, attempt.id, input)

        assert {:ok, ^saved} = Temperament.save_external_progress(credentials, attempt.id, input)

        assert [
                 %{
                   id: id,
                   right_id: right_id,
                   claim_id: claim,
                   started_scoring_at: started,
                   revision: 1
                 }
               ] = rows(Attempt, p)

        assert (id == attempt.id and right_id == right.id and claim) && started
        assert reload(right) == %{right | claim_id: claim}

        # WELL-609's generic neutral acceptance and recovery cannot be used
        # through a valid W610 external progress receipt, even when complete.
        external_before = Ash.get!(Attempt, attempt.id, authorize?: false)

        assert %{accepted_at: nil, submission_operation_id: nil, frozen_method_id: nil} =
                 external_before

        submission = %{binding: binding, locale: locale, revision: 1, operation_id: uuid()}
        assert @denied = Temperament.submit_attempt(credentials, attempt.id, submission)
        assert @denied = Temperament.recover_submission(credentials, attempt.id)
        assert external_before == Ash.get!(Attempt, attempt.id, authorize?: false)

        assert %{ordinary_refund_cutoff_at: nil} =
                 Ash.get!(NewYou.Commerce.AssessmentAdmission, entry.purchase_id,
                   authorize?: false
                 )

        assert [] ==
                 NewYou.Temperament.AssessmentResult
                 |> Ash.Query.filter(attempt_id == ^attempt.id)
                 |> Ash.read!(authorize?: false)

        assert reload(right) == %{right | claim_id: claim}
        assert {:ok, ^saved} = Temperament.resume_external_attempt(credentials, attempt.id)

        proof_of_failure =
          proof(%{scope: :assessment_technical_failure, attempt_id: attempt.id, claim_id: claim})

        assert @denied = Temperament.preserve_attempt(proof_of_failure)
        assert [%{recovery_required: false}] = rows(Attempt, p)

        assert {:ok, ^saved} =
                 P805.independent_fixture_task(fn ->
                   Temperament.resume_external_attempt(credentials, attempt.id)
                 end)
                 |> Task.await(15_000)

        # Generic inbox/batch and expiry cannot discover or mutate an external attempt,
        # even after its natural deadline and even with the registry present.
        neutral = with_publisher(parties())
        neutral_binding = approved(neutral, package())

        assert {:ok, ^neutral_binding} =
                 Temperament.publish_candidate(neutral.publisher, neutral_binding)

        neutral_request = %{
          request
          | author_id: neutral.author.id,
            binding: neutral_binding,
            operation_id: uuid()
        }

        Process.put({Attempts, :clock}, DateTime.add(attempt.deadline, 1, :second))

        try do
          assert @denied = Temperament.external_attempt_status(credentials, attempt.id)
          assert @denied = Temperament.start_external_attempt(credentials, locale, uuid())
          Application.delete_env(:new_you, @registry)
          assert @denied = Temperament.start_attempt(credentials, neutral_request)
          register_recipient(p, entry)
          assert [%{state: :active, claim_id: ^claim}] = rows(Attempt, p)
          assert reload(right) == %{right | claim_id: claim}
          # Unknown/orphan candidate rows must still be paginated and denied;
          # only known non-neutral source is excluded from the generic sweep.
          orphan =
            Ash.create!(
              Attempt,
              %{
                recipient_id: other.account_id,
                purchase_id: uuid(),
                right_id: uuid(),
                author_id: uuid(),
                candidate_id: uuid(),
                operation_id: uuid(),
                locale: locale,
                started_at: attempt.started_at,
                warning_at: DateTime.add(attempt.started_at, 672, :hour),
                deadline: attempt.deadline
              },
              action: :start,
              authorize?: false
            )

          assert {:ok, due} = Attempts.due(nil)
          assert Enum.any?(due, &(&1.id == orphan.id))
          assert @denied = Communications.execute_assessment_warning(orphan.id)
          refute Enum.any?(due, &(&1.id == attempt.id))
          assert @denied = Attempts.expire(attempt.id)
          assert @denied = Communications.execute_assessment_warning(attempt.id)
          assert @denied = Communications.assessment_warning(credentials, attempt.id)
        after
          Process.delete({Attempts, :clock})
        end

        assert {:ok, ^attempt} = Temperament.external_attempt_status(credentials, attempt.id)

        Application.delete_env(:new_you, @registry)
        assert @denied = Temperament.resume_external_attempt(credentials, attempt.id)
        register_recipient(p, entry)

        assert {:ok, held} =
                 Ash.update(reload(right), %{}, action: :suspend_component, authorize?: false)

        assert @denied = Temperament.resume_external_attempt(credentials, attempt.id)
        assert {:ok, _} = Ash.update(held, %{}, action: :restore_component, authorize?: false)
        assert {:ok, ^saved} = Temperament.resume_external_attempt(credentials, attempt.id)

        assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)

        assert {:ok, ^attempt} =
                 Temperament.start_external_attempt(credentials, locale, operation)

        assert @denied = Temperament.start_external_attempt(credentials, locale, uuid())
        assert {:ok, ^saved} = Temperament.resume_external_attempt(credentials, attempt.id)
        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
        assert @denied = Temperament.resume_external_attempt(credentials, attempt.id)
        assert @denied = Temperament.external_assessment_screen(credentials, attempt.id)
        assert @denied = Communications.execute_assessment_warning(attempt.id)

        assert {:ok, nil} =
                 Ash.get(NewYou.Communications.AssessmentReminder, attempt.id,
                   authorize?: false,
                   error?: false
                 )

        assert reload(right) == %{right | claim_id: claim}
      end)
    end
  end

  test "external start cannot settle a neutral attempt on the same original purchase" do
    fixture("en", fn _, paid, _, _, entry, right ->
      p = paid.recipient
      neutral = with_publisher(parties())
      neutral_binding = approved(neutral, package())

      assert {:ok, ^neutral_binding} =
               Temperament.publish_candidate(neutral.publisher, neutral_binding)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      request = %{
        purchase_id: right.purchase_id,
        author_id: neutral.author.id,
        locale: "en",
        binding: neutral_binding,
        operation_id: uuid()
      }

      assert {:ok, previous} = Temperament.start_attempt(p.credentials, request)
      register_recipient(p, entry)
      Process.put({Attempts, :clock}, DateTime.add(previous.deadline, 1, :second))

      try do
        assert @denied = Temperament.start_external_attempt(p.credentials, "en", uuid())
        assert [%{state: :active, id: id}] = rows(Attempt, p)
        assert id == previous.id
        assert reload(right) == right
      after
        Process.delete({Attempts, :clock})
      end
    end)
  end

  test "withdrawn purpose and revoked session cannot reopen a registered source" do
    fixture("en", fn _, paid, _, _, entry, _ ->
      p = paid.recipient
      register_recipient(p, entry)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, "en", uuid())
      assert :ok = Identity.revoke_session(p.credentials)
      assert @denied = Temperament.resume_external_attempt(p.credentials, attempt.id)
      assert @denied = Temperament.start_external_attempt(p.credentials, "en", uuid())

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
               )

      assert [] == rows(Attempt, p)
    end)
  end

  for locale <- ~w(en af) do
    test "WELL-615 exact external acceptance, original cutoff, immutable result and private erasure (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn f, paid, _subject, binding, entry, right ->
        p = paid.recipient
        credentials = p.credentials
        other = verified_party()
        refund = ordinary_refund(paid)
        register_recipient(p, entry)

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: p.account_id})
                 )

        assert {:ok, attempt} = Temperament.start_external_attempt(credentials, locale, uuid())
        request = %{binding: binding, locale: locale, revision: 0, operation_id: uuid()}

        edit = fn revision, change ->
          %{binding: binding, locale: locale, revision: revision, change: change}
        end

        assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)
        assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
        assert is_nil(cutoff(paid)) and is_nil(result(attempt))

        assert {:ok, _} =
                 Temperament.save_external_progress(
                   credentials,
                   attempt.id,
                   edit.(0, %{"q1" => "o1"})
                 )

        assert @denied =
                 Temperament.submit_external_attempt(credentials, attempt.id, %{
                   request
                   | revision: 1
                 })

        assert {:ok, _} =
                 Temperament.save_external_progress(
                   credentials,
                   attempt.id,
                   edit.(1, %{"q2" => "o2"})
                 )

        request = %{request | revision: 2}
        claimed = reload(right)

        assert @denied = Temperament.submit_attempt(credentials, attempt.id, request)
        assert @denied = Temperament.recover_submission(credentials, attempt.id)

        assert @denied =
                 Temperament.submit_external_attempt(other.credentials, attempt.id, request)

        assert @denied =
                 Temperament.submit_external_attempt(credentials, attempt.id, %{
                   request
                   | revision: 1
                 })

        assert @denied =
                 Temperament.submit_external_attempt(credentials, attempt.id, %{
                   request
                   | locale: opposite(locale)
                 })

        assert @denied =
                 Temperament.submit_external_attempt(
                   credentials,
                   attempt.id,
                   Map.put(request, :answers, %{"q1" => "o2"})
                 )

        Application.delete_env(:new_you, @registry)
        assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)
        register_recipient(p, entry)

        assert {:ok, blocked} =
                 Ash.update(reload(right), %{}, action: :suspend_component, authorize?: false)

        assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)
        assert is_nil(cutoff(paid))
        assert {:ok, _} = Ash.update(blocked, %{}, action: :restore_component, authorize?: false)

        # Existing owner transaction must roll back both source freeze and Commerce cutoff.
        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   assert {:ok, receipt} =
                            Temperament.submit_external_attempt(credentials, attempt.id, request)

                   assert cutoff(paid) == receipt.accepted_at
                   Ash.DataLayer.rollback(Attempt, :external_accept_abort)
                 end)

        assert [%{accepted_at: nil, frozen_revision: nil}] = rows(Attempt, p)
        assert is_nil(cutoff(paid)) and is_nil(result(attempt))

        assert {:ok, receipt} =
                 Temperament.submit_external_attempt(credentials, attempt.id, request)

        assert receipt.state == :accepted_pending and receipt.operation_id == request.operation_id
        assert cutoff(paid) == receipt.accepted_at

        assert {:ok, ^receipt} =
                 Temperament.submit_external_attempt(credentials, attempt.id, request)

        assert @denied =
                 Temperament.submit_external_attempt(credentials, attempt.id, %{
                   request
                   | operation_id: uuid()
                 })

        assert @denied =
                 Temperament.save_external_progress(
                   credentials,
                   attempt.id,
                   edit.(2, %{"q1" => "o2"})
                 )

        assert @denied = Temperament.resume_external_attempt(credentials, attempt.id)
        assert @denied = Temperament.external_assessment_screen(credentials, attempt.id)
        assert @denied = Temperament.external_attempt_status(credentials, attempt.id)
        assert @denied = Temperament.submit_attempt(credentials, attempt.id, request)
        assert @denied = Temperament.recover_submission(credentials, attempt.id)
        assert @denied = Temperament.start_external_attempt(credentials, locale, uuid())
        assert is_nil(result(attempt))
        assert reload(right) == claimed

        assert {:error, :refund_unavailable} =
                 Commerce.dispatch_fixture_refund(credentials, refund.id)

        assert %{state: :reserved, claim_id: nil} =
                 Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)

        tag = paid.tag
        refute_receive {^tag, "POST", "/refund", _, _}

        Process.put({Attempts, :clock}, attempt.deadline)

        try do
          assert {:ok, ^receipt} =
                   Temperament.submit_external_attempt(credentials, attempt.id, request)

          assert @denied = Attempts.expire(attempt.id)

          assert {:error, _} =
                   Ash.transact(Attempt, fn ->
                     assert {:ok, %{state: :result_prepared}} =
                              Temperament.recover_external_submission(credentials, attempt.id)

                     assert result(attempt)
                     Ash.DataLayer.rollback(Attempt, :external_result_abort)
                   end)

          assert is_nil(result(attempt))

          assert {:ok, %{state: :result_prepared, id: id}} =
                   Temperament.recover_external_submission(credentials, attempt.id)

          assert id == attempt.id
          actual = result(attempt)
          assert actual.frozen_revision == 2 and actual.candidate_id == binding.id

          assert actual.candidate_digest == binding.digest and
                   actual.candidate_version == binding.version

          assert actual.submission_operation_id == request.operation_id

          assert actual.method_id == entry.method_pin.id and
                   actual.method_version == entry.method_pin.version

          assert actual.method_digest == entry.method_pin.digest and
                   actual.source_digest == entry.source_digest

          assert actual.locale == locale and actual.accepted_at == receipt.accepted_at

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
                   Temperament.recover_external_submission(credentials, attempt.id)

          assert result(attempt) == actual

          # WELL-613 is the neutral fictional report owner only. Even an
          # accepted external result with a current receipt cannot invoke it.
          original_history =
            Ash.get!(NewYou.Temperament.AssessmentDeliveryEvidence, p.account_id,
              authorize?: false
            )

          assert @denied = Temperament.recover_report(credentials, attempt.id)

          assert [] ==
                   NewYou.Temperament.AssessmentReport
                   |> Ash.Query.filter(result_id == ^actual.id)
                   |> Ash.read!(authorize?: false)

          assert result(attempt) == actual
          assert cutoff(paid) == receipt.accepted_at and reload(right) == claimed

          assert original_history ==
                   Ash.get!(NewYou.Temperament.AssessmentDeliveryEvidence, p.account_id,
                     authorize?: false
                   )

          assert @denied = Temperament.recover_external_submission(other.credentials, attempt.id)
          Application.delete_env(:new_you, @registry)
          assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
          register_recipient(p, %{entry | source_digest: String.duplicate("f", 64)})
          assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
          assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)
          register_recipient(p, entry)

          assert {:ok, blocked} =
                   Ash.update(reload(right), %{}, action: :suspend_component, authorize?: false)

          assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
          assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)

          assert {:ok, _} =
                   Ash.update(blocked, %{}, action: :restore_component, authorize?: false)

          assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)

          assert {:ok, %{state: :result_prepared}} =
                   Temperament.recover_external_submission(credentials, attempt.id)

          assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
          assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
          assert @denied = Temperament.submit_external_attempt(credentials, attempt.id, request)
          assert result(attempt) == actual
          assert reload(right) == claimed
        after
          Process.delete({Attempts, :clock})
        end

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert [] == rows(Attempt, p)
        assert is_nil(result(attempt))
        assert @denied = Temperament.recover_external_submission(credentials, attempt.id)
        assert cutoff(paid) == receipt.accepted_at
      end)
    end
  end

  test "WELL-615 revoked current session denies exact accepted replay and result recovery" do
    fixture("en", fn _, paid, _, binding, entry, right ->
      p = paid.recipient
      register_recipient(p, entry)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, "en", uuid())

      assert {:ok, _} =
               Temperament.save_external_progress(p.credentials, attempt.id, %{
                 binding: binding,
                 locale: "en",
                 revision: 0,
                 change: %{"q1" => "o1"}
               })

      request = %{binding: binding, locale: "en", revision: 1, operation_id: uuid()}

      assert {:ok, receipt} =
               Temperament.submit_external_attempt(p.credentials, attempt.id, request)

      claimed = reload(right)
      assert :ok = Identity.revoke_session(p.credentials)
      assert @denied = Temperament.submit_external_attempt(p.credentials, attempt.id, request)
      assert @denied = Temperament.recover_external_submission(p.credentials, attempt.id)
      assert is_nil(result(attempt))
      assert cutoff(paid) == receipt.accepted_at and reload(right) == claimed
    end)
  end

  for winner <- [:submit, :ordinary] do
    test "WELL-615 exact original external submit and ordinary refund commit ordering #{winner}" do
      winner = unquote(winner)

      fixture("en", fn _, paid, _, binding, entry, _right ->
        p = paid.recipient
        refund = ordinary_refund(paid)
        register_recipient(p, entry)

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: p.account_id})
                 )

        assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, "en", uuid())

        assert {:ok, _} =
                 Temperament.save_external_progress(p.credentials, attempt.id, %{
                   binding: binding,
                   locale: "en",
                   revision: 0,
                   change: %{"q1" => "o1"}
                 })

        request = %{binding: binding, locale: "en", revision: 1, operation_id: uuid()}
        submit = fn -> Temperament.submit_external_attempt(p.credentials, attempt.id, request) end
        dispatch = fn -> Commerce.dispatch_fixture_refund(p.credentials, refund.id) end

        assert_refund_order(winner, submit, dispatch, paid, refund, attempt)
      end)
    end
  end

  defp assert_refund_order(:submit, submit, dispatch, paid, refund, _attempt) do
    assert {{:ok, receipt}, {:error, :refund_unavailable}} = contend(submit, dispatch)
    assert cutoff(paid) == receipt.accepted_at
    assert %{claim_id: nil} = Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)
  end

  defp assert_refund_order(:ordinary, submit, dispatch, paid, _refund, attempt) do
    assert {{:ok, %{claim_id: claim}}, @denied} =
             contend_at_commit(ordinary_claim_holder(dispatch), submit)

    assert is_binary(claim) and is_nil(cutoff(paid))
    assert [%{accepted_at: nil}] = rows(Attempt, paid.recipient)

    assert @denied =
             Temperament.recover_external_submission(paid.recipient.credentials, attempt.id)

    assert is_nil(result(attempt))
  end

  defp ordinary_claim_holder(dispatch) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :commerce, :fixture_refund, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.ordinary_claim_checkpoint/4, {self(), barrier})

      try do
        dispatch.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def ordinary_claim_checkpoint(_, _, %{stage: :claim_written}, {owner, barrier})
      when owner == self(), do: barrier.()

  def ordinary_claim_checkpoint(_, _, _, _), do: :ok

  defp ordinary_refund(paid) do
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

  defp cutoff(paid),
    do:
      Ash.get!(Commerce.AssessmentAdmission, paid.accepted.purchase_id, authorize?: false).ordinary_refund_cutoff_at

  defp result(attempt),
    do:
      AssessmentResult
      |> Ash.Query.filter(attempt_id == ^attempt.id)
      |> Ash.read_one!(authorize?: false)

  defp fixture(locale, run), do: fixture(locale, 1, run)

  defp fixture(locale, count, run) do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      {subject, _} = external_fixture(count)
      register(subject, f.author.id)
      binding = approved(f, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
      Application.put_env(:new_you, :synthetic_participant_assessment_publisher, f.author.id)

      PaidFixtureBundle.with_checkout_bundle(locale, fn paid ->
        p = paid.recipient
        assert p == paid.payer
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
    end)
  end

  defp opposite("en"), do: "af"
  defp opposite("af"), do: "en"

  defp register_recipient(p, entry),
    do: Application.put_env(:new_you, @registry, %{p.account_id => entry})

  defp reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)
  defp uuid, do: Ecto.UUID.generate()
end
