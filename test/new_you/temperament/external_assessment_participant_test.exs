defmodule NewYou.Temperament.ExternalAssessmentParticipantTest do
  use ExUnit.Case, async: false

  alias NewYou.{Commerce, Communications, Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805

  alias NewYou.Temperament.{
    AssessmentReport,
    AssessmentResult,
    Attempt,
    Attempts,
    CandidatePackage
  }

  alias NewYou.Content.{AssessmentInterpretationPackage, AssessmentInterpretations}

  import NewYou.CandidateFixtures
  import NewYou.ExternalAssessmentFixtures
  import NewYou.ExternalInterpretationFixtures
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

  for locale <- ~w(en af) do
    test "WELL-618 external owner separate interpretation approvals and exact fictional immutable report (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn f, paid, subject, binding, entry, right ->
        p = paid.recipient
        credentials = p.credentials
        other = verified_party()
        attempt = complete_external_result(p, binding, entry, locale, 2)
        raw = result(attempt)
        original = reload(right)

        history =
          Ash.get!(Temperament.AssessmentDeliveryEvidence, p.account_id, authorize?: false)

        assert @denied = Temperament.recover_external_report(credentials, attempt.id)
        assert @denied = Temperament.recover_report(credentials, attempt.id)
        assert is_nil(stored_external_report(raw.id))

        package = AssessmentInterpretationPackage.neutral()
        id = uuid()
        fields = external_interpretation_fields(f, binding, id, package)
        assert fields.questionnaire_source_digests == subject["receipt"]["locale_digests"]

        assert @denied =
                 AssessmentInterpretations.create(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(%{fields | scope: :assessment_interpretation_initial})
                 )

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(
                     put_in(
                       fields.questionnaire_source_digests[locale],
                       String.duplicate("f", 64)
                     )
                   )
                 )

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(put_in(fields.locale_digests[locale], String.duplicate("f", 64)))
                 )

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(put_in(fields.method_pin.digest, String.duplicate("f", 64)))
                 )

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.methodology,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        source_registry = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)

        assert @denied =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        Application.put_env(:new_you, @source, source_registry)

        assert {:ok, item} =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        assert {:ok, ^item} =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        assert @denied =
                 AssessmentInterpretations.review(
                   f.methodology,
                   :methodology,
                   item.id,
                   item.digest,
                   uuid()
                 )

        # An original questionnaire Audit UUID must not be borrowed by this separate owner.
        original_review = binding.reviews["methodology"]

        assert @denied =
                 AssessmentInterpretations.review_external(
                   f.methodology,
                   :methodology,
                   item.id,
                   item.digest,
                   original_review
                 )

        assert {:ok, nil} =
                 Ash.get(NewYou.Content.AssessmentInterpretationReview, original_review,
                   authorize?: false,
                   error?: false
                 )

        reviews =
          for scope <- [:methodology, :content, :en, :af, :editorial], into: %{} do
            request = uuid()

            assert {:ok, %{id: ^request}} =
                     AssessmentInterpretations.review_external(
                       Map.fetch!(f, scope),
                       scope,
                       item.id,
                       item.digest,
                       request
                     )

            {Atom.to_string(scope), request}
          end

        assert @denied =
                 AssessmentInterpretations.publish_external(
                   f.publisher,
                   item.id,
                   item.digest,
                   binding.reviews
                 )

        assert @denied =
                 AssessmentInterpretations.publish_external(
                   f.publisher,
                   item.id,
                   item.digest,
                   reviews
                 )

        assert @denied =
                 AssessmentInterpretations.approve_external(f.en, :af, reviews["af"], item.digest)

        assert @denied = AssessmentInterpretations.approve(f.en, :en, reviews["en"], item.digest)
        assert @denied = Temperament.recover_external_report(credentials, attempt.id)

        approve_external_interpretation(f, item, reviews)

        assert @denied =
                 AssessmentInterpretations.publish(f.publisher, item.id, item.digest, reviews)

        assert @denied = AssessmentInterpretations.withdraw(f.publisher, item.id, item.digest)
        assert @denied = Temperament.recover_external_report(other.credentials, attempt.id)
        assert @denied = Temperament.recover_report(credentials, attempt.id)

        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   assert {:ok, %{state: :report_prepared}} =
                            Temperament.recover_external_report(credentials, attempt.id)

                   assert stored_external_report(raw.id)
                   Ash.DataLayer.rollback(Attempt, :external_report_abort)
                 end)

        assert is_nil(stored_external_report(raw.id))
        assert {:ok, receipt} = Temperament.recover_external_report(credentials, attempt.id)
        report = stored_external_report(raw.id)
        assert receipt == %{state: :report_prepared, id: attempt.id, report_ref: report.id}
        assert report.result_id == raw.id and report.interpretation_id == item.id

        assert report.interpretation_digest == item.digest and
                 report.source_digest == raw.source_digest

        source = package[locale]
        assert report.locale == locale and report.language_version == source["language_version"]

        assert report.language_digest == source["digest"] and
                 report.generated_on == Date.utc_today()

        assert map_size(report.sections) == 12
        assert report.sections["primary_temperament"] == %{"state" => "unresolved"}
        assert report.sections["secondary_temperament"] == %{"state" => "unresolved"}
        assert report.sections["exact_score_breakdown"] == raw.projection

        for {name, section} <- source["sections"] do
          assert report.sections[name]["text"] == section["text"]
          assert report.sections[name]["reference"]["digest"] == section["digest"]
          assert report.sections[name]["reference"]["locale"] == locale

          assert report.sections[name]["reference"]["interpretation_content_version"] ==
                   item.id <> "/1"
        end

        assert {:ok, ^receipt} =
                 P805.independent_fixture_task(fn ->
                   Temperament.recover_external_report(credentials, attempt.id)
                 end)
                 |> Task.await(15_000)

        assert stored_external_report(raw.id) == report
        assert reload(right) == original and result(attempt) == raw

        assert Ash.get!(Temperament.AssessmentDeliveryEvidence, p.account_id, authorize?: false) ==
                 history

        Application.delete_env(:new_you, @registry)
        assert @denied = Temperament.recover_external_report(credentials, attempt.id)
        register_recipient(p, entry)

        assert {:ok, blocked} =
                 Ash.update(reload(right), %{}, action: :suspend_component, authorize?: false)

        assert @denied = Temperament.recover_external_report(credentials, attempt.id)
        assert {:ok, _} = Ash.update(blocked, %{}, action: :restore_component, authorize?: false)
        assert @denied = Temperament.recover_report(credentials, attempt.id)

        # Missing current questionnaire receipt denies positive owner/report use,
        # but exact original publisher can still withdraw to narrow permission.
        Application.delete_env(:new_you, @source)
        assert @denied = Temperament.recover_external_report(credentials, attempt.id)

        assert @denied =
                 AssessmentInterpretations.publish_external(
                   f.publisher,
                   item.id,
                   item.digest,
                   reviews
                 )

        assert {:ok, :withdrawn} =
                 AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

        Application.put_env(:new_you, @source, source_registry)
        assert @denied = Temperament.recover_external_report(credentials, attempt.id)
        assert stored_external_report(raw.id) == report
        assert reload(right) == original

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert is_nil(stored_external_report(raw.id)) and is_nil(result(attempt))
        assert [] == rows(Attempt, p)
        assert @denied = Temperament.recover_external_report(credentials, attempt.id)
        assert cutoff(paid)
      end)
    end
  end

  # The child reconstructs only the fixture's known public-fictional N2
  # source, exact source/recipient registration and bounded private auth input.
  defp external_report_restart(context, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well618_external_report_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        id: context.attempt.id,
        cut: cut,
        credentials: Map.take(context.p.credentials, [:session_id, :token]),
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret)),
        source_registration: context.source,
        recipient_receipt: context.entry
      })

    assert byte_size(payload) <= 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp external_report_history(p),
    do: Ash.get!(Temperament.AssessmentDeliveryEvidence, p.account_id, authorize?: false)

  defp external_report_restart_context(f, paid, binding, entry, right, locale) do
    p = paid.recipient
    attempt = complete_external_result(p, binding, entry, locale, 2)
    raw = result(attempt)
    {item, reviews} = external_interpretation_review(f, binding)
    approve_external_interpretation(f, item, reviews)
    assert is_nil(stored_external_report(raw.id))

    %{
      p: p,
      paid: paid,
      attempt: attempt,
      raw: raw,
      item: item,
      right: reload(right),
      attempt_row: Ash.get!(Attempt, attempt.id, authorize?: false),
      cutoff: cutoff(paid),
      history: external_report_history(p),
      source: Application.fetch_env!(:new_you, @source),
      entry: entry,
      locale: locale
    }
  end

  defp assert_external_report_unchanged(context) do
    assert result(context.attempt) == context.raw
    assert Ash.get!(Attempt, context.attempt.id, authorize?: false) == context.attempt_row
    assert reload(context.right) == context.right
    assert cutoff(context.paid) == context.cutoff
    assert context.history.status == :none
    assert external_report_history(context.p) == context.history
  end

  defp assert_external_restart_report(context) do
    assert_external_report_unchanged(context)
    assert context.cutoff == context.raw.accepted_at

    assert context.raw.projection == %{
             "raw" => %{"axis_w" => 1, "axis_x" => 1, "axis_y" => 0, "axis_z" => 0},
             "fractions" => %{
               "axis_w" => [1, 2],
               "axis_x" => [1, 2],
               "axis_y" => [0, 2],
               "axis_z" => [0, 2]
             },
             "rank_groups" => [["axis_w", "axis_x"], ["axis_y", "axis_z"]]
           }

    report = stored_external_report(context.raw.id)
    assert report.result_id == context.raw.id and report.interpretation_id == context.item.id

    assert report.interpretation_digest == context.item.digest and
             report.source_digest == context.raw.source_digest

    source = AssessmentInterpretationPackage.neutral()[context.locale]

    assert report.locale == context.locale and
             report.language_version == source["language_version"]

    assert report.language_digest == source["digest"] and report.generated_on == Date.utc_today()
    assert map_size(report.sections) == 12
    assert report.sections["primary_temperament"] == %{"state" => "unresolved"}
    assert report.sections["secondary_temperament"] == %{"state" => "unresolved"}
    assert report.sections["exact_score_breakdown"] == context.raw.projection

    for {name, section} <- source["sections"] do
      actual = report.sections[name]
      assert actual["text"] == section["text"]
      assert actual["reference"]["digest"] == section["digest"]
      assert actual["reference"]["locale"] == context.locale
      assert actual["reference"]["interpretation_content_version"] == context.item.id <> "/1"
    end

    assert @denied = Temperament.recover_report(context.p.credentials, context.attempt.id)
    report
  end

  @tag timeout: 240_000
  test "WELL-618 actual BEAM loss before external report commit preserves raw result and fresh recovery" do
    fixture("en", 2, fn f, paid, _, binding, entry, right ->
      context = external_report_restart_context(f, paid, binding, entry, right, "en")

      assert %{status: :interrupted, checkpoint?: true, cleanup: :confirmed} =
               external_report_restart(context, "before")

      assert is_nil(stored_external_report(context.raw.id))
      assert_external_report_unchanged(context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(context, "retry")

      report = assert_external_restart_report(context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(context, "retry")

      assert stored_external_report(context.raw.id) == report
    end)
  end

  @tag timeout: 480_000
  test "WELL-618 actual BEAM lost acknowledgement after external report commit preserves exact current authority" do
    fixture("af", 2, fn f, paid, _, binding, entry, right ->
      context = external_report_restart_context(f, paid, binding, entry, right, "af")

      assert %{status: :interrupted, checkpoint?: true, cleanup: :confirmed} =
               external_report_restart(context, "after")

      report = assert_external_restart_report(context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(context, "retry")

      assert stored_external_report(context.raw.id) == report
      foreign = verified_party()

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(%{context | p: foreign}, "deny_current")

      assert stored_external_report(context.raw.id) == report
      assert_external_report_unchanged(context)

      for cut <- ["deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_report_restart(context, cut)

        assert stored_external_report(context.raw.id) == report
        assert_external_report_unchanged(context)
      end

      assert {:ok, :withdrawn} =
               AssessmentInterpretations.withdraw_external(
                 f.publisher,
                 context.item.id,
                 context.item.digest
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(context, "deny_current")

      assert stored_external_report(context.raw.id) == report
      assert_external_report_unchanged(context)

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert is_nil(stored_external_report(context.raw.id)) and is_nil(result(context.attempt))
      assert [] == rows(Attempt, context.p)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_report_restart(context, "deny_current")

      assert is_nil(stored_external_report(context.raw.id)) and is_nil(result(context.attempt))
      assert cutoff(context.paid) == context.cutoff and reload(context.right) == context.right
      assert external_report_history(context.p) == context.history
    end)
  end

  for winner <- [:report, :withdraw, :duplicate] do
    test "WELL-618 exact external report and separate interpretation withdrawal order #{winner}" do
      fixture("en", fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = complete_external_result(p, binding, entry, "en", 1)
        raw = result(attempt)
        original = reload(right)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        report = fn -> Temperament.recover_external_report(p.credentials, attempt.id) end

        withdraw = fn ->
          AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)
        end

        assert_external_report_order(unquote(winner), report, withdraw, raw)
        assert reload(right) == original and result(attempt) == raw
        assert cutoff(paid)
      end)
    end
  end

  test "WELL-618 current original interpretation reviewer revocation denies retained external report" do
    fixture("en", fn f, paid, _, binding, entry, _ ->
      p = paid.recipient
      attempt = complete_external_result(p, binding, entry, "en", 1)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      assert {:ok, receipt} = Temperament.recover_external_report(p.credentials, attempt.id)

      Ash.get!(NewYou.Identity.IdentityGrant, f.en.grant_id, authorize?: false)
      |> Ash.update!(%{actor_id: f.signer.id, reason_code: :security_review},
        action: :revoke,
        authorize?: false
      )

      assert @denied = Temperament.recover_external_report(p.credentials, attempt.id)
      assert stored_external_report(result(attempt).id).id == receipt.report_ref
    end)
  end

  for winner <- [:interpretation, :questionnaire] do
    test "WELL-618 external interpretation versus questionnaire global Audit UUID atomic #{winner}" do
      fixture("en", fn f, _, _, binding, _, _ ->
        package = AssessmentInterpretationPackage.neutral()
        id = uuid()
        fields = external_interpretation_fields(f, binding, id, package)

        assert {:ok, item} =
                 AssessmentInterpretations.create_external(
                   f.writer,
                   binding.id,
                   package,
                   id,
                   proof(fields)
                 )

        successor = package(2)
        assert {:ok, c2} = Temperament.create_candidate(f.writer, successor, uuid())
        request = uuid()

        interpretation = fn ->
          AssessmentInterpretations.review_external(
            f.methodology,
            :methodology,
            item.id,
            item.digest,
            request
          )
        end

        questionnaire = fn ->
          Temperament.review_candidate(f.methodology, c2.id, successor, request)
        end

        assert_external_audit_order(unquote(winner), interpretation, questionnaire, request)

        assert [_] =
                 NewYou.Audit.CandidateEvent
                 |> Ash.Query.filter(review_id == ^request)
                 |> Ash.read!(authorize?: false)
      end)
    end
  end

  defp assert_external_audit_order(:interpretation, interpretation, questionnaire, request) do
    assert {{:ok, _}, @denied} =
             contend_at_commit(external_audit_holder(interpretation), questionnaire)

    assert {:ok, nil} =
             Ash.get(NewYou.Temperament.CandidateReview, request,
               authorize?: false,
               error?: false
             )
  end

  defp assert_external_audit_order(:questionnaire, interpretation, questionnaire, request) do
    assert {{:ok, _}, @denied} =
             contend_at_commit(external_audit_holder(questionnaire), interpretation)

    assert {:ok, nil} =
             Ash.get(NewYou.Content.AssessmentInterpretationReview, request,
               authorize?: false,
               error?: false
             )
  end

  defp external_audit_holder(action) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :audit, :candidate_event, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.external_audit_checkpoint/4, {self(), barrier})

      try do
        action.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def external_audit_checkpoint(_, _, %{stage: :reviewed}, {owner, barrier}) when owner == self(),
    do: barrier.()

  def external_audit_checkpoint(_, _, _, _), do: :ok

  defp assert_external_report_order(:report, report, withdraw, raw) do
    assert {{:ok, receipt}, {:ok, :withdrawn}} = contend(report, withdraw)
    assert stored_external_report(raw.id).id == receipt.report_ref
    assert @denied = report.()
  end

  defp assert_external_report_order(:withdraw, report, withdraw, raw) do
    assert {{:ok, :withdrawn}, @denied} = contend(withdraw, report)
    assert is_nil(stored_external_report(raw.id))
  end

  defp assert_external_report_order(:duplicate, report, _, raw) do
    assert {{:ok, receipt}, {:ok, duplicate}} = contend(report, report)
    assert receipt == duplicate and stored_external_report(raw.id).id == receipt.report_ref
  end

  defp complete_external_result(p, binding, entry, locale, count) do
    register_recipient(p, entry)

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )

    assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, locale, uuid())

    for n <- 1..count do
      choice = %{("q" <> Integer.to_string(n)) => "o" <> Integer.to_string(n)}

      assert {:ok, _} =
               Temperament.save_external_progress(p.credentials, attempt.id, %{
                 binding: binding,
                 locale: locale,
                 revision: n - 1,
                 change: choice
               })
    end

    assert @denied = Temperament.recover_external_report(p.credentials, attempt.id)

    assert {:ok, _} =
             Temperament.submit_external_attempt(p.credentials, attempt.id, %{
               binding: binding,
               locale: locale,
               revision: count,
               operation_id: uuid()
             })

    assert @denied = Temperament.recover_external_report(p.credentials, attempt.id)

    assert {:ok, %{state: :result_prepared}} =
             Temperament.recover_external_submission(p.credentials, attempt.id)

    attempt
  end

  defp stored_external_report(result_id),
    do:
      AssessmentReport
      |> Ash.Query.filter(result_id == ^result_id)
      |> Ash.read_one!(authorize?: false)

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

  @tag timeout: 300_000
  test "WELL-615 actual external BEAM loss before result commit preserves original accepted obligation" do
    fixture("en", 2, fn _, paid, _, binding, entry, right ->
      context = accepted_external_restart_context(paid, binding, entry, right, "en")

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_result_restart(context, "before")

      assert_external_restart_pending(context)

      for missing <- ["deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_result_restart(context, missing)

        assert_external_restart_pending(context)
      end

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "retry")

      actual = result(context.attempt)
      assert_external_restart_result(context, actual)
    end)
  end

  @tag timeout: 600_000
  test "WELL-615 actual external BEAM lost ACK after result commit preserves exact result and current authority" do
    fixture("af", 2, fn f, paid, _, binding, entry, right ->
      context = accepted_external_restart_context(paid, binding, entry, right, "af")

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_result_restart(context, "after")

      actual = result(context.attempt)
      assert_external_restart_result(context, actual)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "retry")

      assert result(context.attempt) == actual

      foreign = verified_party()

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(%{context | p: foreign}, "deny_current")

      assert result(context.attempt) == actual
      assert_external_restart_result(context, actual)

      for missing <- ["deny_source", "deny_recipient"] do
        assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                 external_result_restart(context, missing)

        assert result(context.attempt) == actual
        assert_external_restart_result(context, actual)
      end

      suspended = Ash.update!(context.held, %{}, action: :suspend_component, authorize?: false)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "deny_current")

      assert result(context.attempt) == actual
      assert reload(right).claim_id == context.held.claim_id
      Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
      assert reload(right) == context.held

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "retry")

      assert result(context.attempt) == actual
      assert_external_restart_result(context, actual)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "deny_current")

      assert result(context.attempt) == actual

      assert :ok =
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
               )

      assert [] == rows(Attempt, context.p)
      assert is_nil(result(context.attempt))
      assert cutoff(paid) == context.accepted.accepted_at
      assert reload(right) == context.held

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_result_restart(context, "deny_current")

      assert is_nil(result(context.attempt))
      assert cutoff(paid) == context.accepted.accepted_at
      assert reload(right) == context.held
      assert context.history == external_restart_history(context.p)
    end)
  end

  defp accepted_external_restart_context(paid, binding, entry, right, locale) do
    p = paid.recipient
    register_recipient(p, entry)

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )

    assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, locale, uuid())

    assert {:ok, %{revision: 1}} =
             Temperament.save_external_progress(p.credentials, attempt.id, %{
               binding: binding,
               locale: locale,
               revision: 0,
               change: %{"q1" => "o1"}
             })

    assert {:ok, %{revision: 2, answers: %{"q1" => "o1", "q2" => "o2"}}} =
             Temperament.save_external_progress(p.credentials, attempt.id, %{
               binding: binding,
               locale: locale,
               revision: 1,
               change: %{"q2" => "o2"}
             })

    request = %{binding: binding, locale: locale, revision: 2, operation_id: uuid()}

    assert {:ok, %{state: :accepted_pending} = accepted} =
             Temperament.submit_external_attempt(p.credentials, attempt.id, request)

    assert [row] = rows(Attempt, p)
    held = reload(right)
    assert is_binary(held.claim_id) and held.claim_id == row.claim_id
    assert cutoff(paid) == accepted.accepted_at
    assert is_nil(result(attempt))
    history = external_restart_history(p)
    assert history.status == :none

    %{
      p: p,
      paid: paid,
      attempt: attempt,
      accepted: accepted,
      request: request,
      row: row,
      right: right,
      held: held,
      history: history,
      entry: entry,
      source: Application.fetch_env!(:new_you, @source)
    }
  end

  # Private fixture authority travels only over the existing child stdin
  # channel. The child reconstructs only the deterministic public fictional
  # package and validates every exact receipt field. No real source text.
  defp external_result_restart(context, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well615_external_result_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        id: context.attempt.id,
        cut: cut,
        credentials: Map.take(context.p.credentials, [:session_id, :token]),
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret)),
        source_registration: context.source,
        recipient_receipt: context.entry
      })

    assert byte_size(payload) <= 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp external_restart_history(p),
    do: Ash.get!(NewYou.Temperament.AssessmentDeliveryEvidence, p.account_id, authorize?: false)

  defp assert_external_restart_pending(context) do
    assert is_nil(result(context.attempt))
    assert [context.row] == rows(Attempt, context.p)
    assert reload(context.right) == context.held
    assert cutoff(context.paid) == context.accepted.accepted_at
    assert context.history == external_restart_history(context.p)

    assert @denied =
             Temperament.start_external_attempt(
               context.p.credentials,
               context.attempt.locale,
               uuid()
             )
  end

  defp assert_external_restart_result(context, actual) do
    assert %AssessmentResult{} = actual
    assert actual.attempt_id == context.attempt.id
    assert actual.submission_operation_id == context.accepted.operation_id
    assert actual.frozen_revision == context.accepted.revision
    assert actual.accepted_at == context.accepted.accepted_at
    assert actual.candidate_id == context.request.binding.id
    assert actual.candidate_version == context.request.binding.version
    assert actual.candidate_digest == context.request.binding.digest
    assert actual.method_id == context.entry.method_pin.id
    assert actual.method_version == context.entry.method_pin.version
    assert actual.method_digest == context.entry.method_pin.digest
    assert actual.source_digest == context.entry.source_digest
    assert actual.locale == context.attempt.locale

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

    assert [context.row] == rows(Attempt, context.p)
    assert reload(context.right) == context.held
    assert cutoff(context.paid) == context.accepted.accepted_at
    assert context.history == external_restart_history(context.p)
    assert context.history.status == :none

    assert @denied =
             Temperament.start_external_attempt(
               context.p.credentials,
               context.attempt.locale,
               uuid()
             )
  end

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
