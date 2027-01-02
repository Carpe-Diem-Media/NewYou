defmodule NewYou.Temperament.ExternalAssessmentParticipantTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  @endpoint NewYouWeb.Endpoint
  alias NewYou.{Commerce, Communications, Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Communications.AssessmentReminder
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, P813HoldFixture}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants

  alias NewYou.Temperament.{
    AssessmentAvailability,
    AssessmentDeliveryHistory,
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

  import NewYou.Proof.DeclarationFixtures,
    only: [rows: 2, contend: 2, contend: 3, contend_at_commit: 2, contend_at_commit: 3]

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

  for locale <- ~w(en af) do
    test "WELL-621 actual external availability consumes exact original claim once and retains minimal history (#{locale})" do
      locale = unquote(locale)

      fixture(locale, 2, fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = complete_external_result(p, binding, entry, locale, 2)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        held = reload(right)
        operation = uuid()
        fields = external_delivery_fields(p, attempt, binding, raw, report, held, operation)
        authority = proof(fields)

        deliver = fn ->
          Temperament.deliver_external_report(p.credentials, attempt.id, operation, authority)
        end

        assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
        # External source acceptance never authorizes the generic neutral UI.
        assert @denied = Temperament.participant_pending(p.credentials, locale, :home)

        assert @denied =
                 Temperament.participant_pending(p.credentials, locale, {:screen, attempt.id})

        assert @denied = Temperament.participant_review(p.credentials, locale, attempt.id, 2)
        assert [] == delivery_history(p.account_id)

        assert @denied =
                 Temperament.deliver_report(p.credentials, attempt.id, operation, authority)

        assert @denied = Temperament.read_external_delivered_report(p.credentials, uuid())

        assert @denied =
                 Temperament.deliver_external_report(
                   verified_party().credentials,
                   attempt.id,
                   operation,
                   authority
                 )

        for wrong <- [
              %{fields | scope: :assessment_native_delivery_initial},
              %{fields | retention_class: :unknown},
              %{fields | payment_id: uuid()},
              %{fields | candidate_reviews: %{}},
              %{fields | locale: opposite(locale)},
              %{fields | report_id: uuid()},
              %{fields | operation_id: uuid()}
            ] do
          assert @denied =
                   Temperament.deliver_external_report(
                     p.credentials,
                     attempt.id,
                     operation,
                     proof(wrong)
                   )
        end

        Application.delete_env(:new_you, @registry)
        assert @denied = deliver.()
        register_recipient(p, entry)

        P805.with_rejected_insert("temperament_assessment_delivery_history", fn reached? ->
          assert @denied = deliver.()
          assert reached?.()
        end)

        P805.with_rejected_attempt_update(:deliver, fn reached? ->
          assert @denied = deliver.()
          assert reached?.()
        end)

        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   assert {:ok, %{state: :delivered, delivery_ref: id}} = deliver.()
                   assert reload(right).consumed_delivery_id == id
                   assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
                   Ash.DataLayer.rollback(Attempt, :external_delivery_abort)
                 end)

        assert reload(right) == held and delivery_history(p.account_id) == []
        assert [%{state: :active, delivery_id: nil}] = rows(Attempt, p)
        assert {:ok, receipt} = deliver.()
        id = receipt.delivery_ref
        at = receipt.successful_at
        consumed = reload(right)
        assert consumed.state == :consumed and consumed.claim_id == held.claim_id
        assert consumed.consumed_delivery_id == id and consumed.consumed_at == at
        assert @denied = Temperament.participant_pending(p.credentials, locale, :home)

        assert @denied =
                 Temperament.participant_pending(p.credentials, locale, {:screen, attempt.id})

        assert @denied = Temperament.participant_review(p.credentials, locale, attempt.id, 2)

        assert [%{id: ^id, successful_at: ^at}] = delivery_history(p.account_id)
        assert {:ok, ^receipt} = P805.independent_fixture_task(deliver) |> Task.await(15_000)

        assert @denied =
                 Temperament.deliver_external_report(p.credentials, attempt.id, uuid(), authority)

        assert @denied = Temperament.read_delivered_report(p.credentials, id)
        assert @denied = Temperament.read_delivered_answers(p.credentials, id)

        # WELL-630 neutral-only metadata cannot silently turn a genuinely
        # committed external delivery inventory into an authorized empty page.
        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: nil
                 })

        assert @denied =
                 Temperament.read_external_delivered_report(verified_party().credentials, id)

        assert {:ok, read} = Temperament.read_external_delivered_report(p.credentials, id)

        assert read.sections == report.sections and read.report_ref == report.id and
                 read.successful_at == at

        assert @denied = Temperament.recover_external_report(p.credentials, attempt.id)
        assert @denied = Temperament.recover_external_submission(p.credentials, attempt.id)
        assert @denied = Temperament.start_external_attempt(p.credentials, locale, uuid())
        Application.delete_env(:new_you, @registry)
        assert @denied = deliver.()
        assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
        register_recipient(p, entry)
        assert {:ok, ^read} = Temperament.read_external_delivered_report(p.credentials, id)
        source_registry = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
        assert @denied = deliver.()
        Application.put_env(:new_you, @source, source_registry)
        assert {:ok, ^read} = Temperament.read_external_delivered_report(p.credentials, id)

        assert {:ok, :withdrawn} =
                 AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

        assert @denied = deliver.()
        assert @denied = Temperament.read_external_delivered_report(p.credentials, id)

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert [] == rows(Attempt, p)
        assert is_nil(stored_external_report(raw.id)) and is_nil(result(attempt))
        assert is_nil(Ash.get!(AssessmentAvailability, id, authorize?: false, error?: false))
        assert [%{id: ^id, successful_at: ^at}] = delivery_history(p.account_id)
        assert reload(right) == consumed and cutoff(paid)
        assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
      end)
    end
  end

  @tag timeout: 420_000
  test "WELL-621 physical external delivery before commit rolls back and first fresh owner recovers" do
    fixture("en", 2, fn f, paid, _, binding, entry, right ->
      context = external_delivery_restart_context(f, paid.recipient, binding, entry, right)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_delivery_restart(context, "before")

      assert_external_delivery_pending(context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_delivery_restart(context, "recover")

      assert [availability] = warning_delivery_availabilities(context)
      committed = external_delivery_committed(context, availability.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_delivery_restart(context, "retry", availability.id)

      assert external_delivery_committed(context, availability.id) == committed

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_delivery_restart(context, "deny_current", availability.id)

      assert_external_delivery_retained(context, committed)
      assert warning_delivery_availabilities(context) == [committed.availability]
      assert rows(Attempt, context.p) == [committed.row]
      assert_external_delivery_original(context)
    end)
  end

  @tag timeout: 720_000
  test "WELL-621 physical external lost ACK after commit preserves consumption and current denial" do
    external_dispute_fixture("af", 2, fn f, p, binding, entry, right ->
      context = external_delivery_restart_context(f, p, binding, entry, right)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               external_delivery_restart(context, "after")

      [availability] = warning_delivery_availabilities(context)
      id = availability.id
      committed = external_delivery_committed(context, id)
      assert_external_delivery_retries(context, committed, id)
      assert_external_delivery_restriction(context, committed, id)
      assert_external_delivery_withdrawal(f, context, committed, id)
    end)
  end

  defp external_delivery_restart_context(f, p, binding, entry, right) do
    attempt = complete_external_result(p, binding, entry, entry.locale, 2)
    raw = result(attempt)
    {item, reviews} = external_interpretation_review(f, binding)
    approve_external_interpretation(f, item, reviews)
    assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
    report = stored_external_report(raw.id)
    held = reload(right)
    operation = uuid()
    authority = proof(external_delivery_fields(p, attempt, binding, raw, report, held, operation))

    context = %{
      p: p,
      attempt: attempt,
      raw: raw,
      item: item,
      report: report,
      right: held,
      row: Ash.get!(Attempt, attempt.id, authorize?: false),
      operation: operation,
      authority: authority,
      source: Application.fetch_env!(:new_you, @source),
      entry: entry,
      cutoff: raw.accepted_at,
      other_rights: Enum.reject(rows(PlanRight, p), &(&1.component == :assessment))
    }

    assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
    assert context.row.claim_id == held.claim_id
    assert_external_delivery_pending(context)
    context
  end

  defp external_delivery_restart(context, cut, delivery \\ nil) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well621_external_delivery_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        id: context.attempt.id,
        cut: cut,
        operation: context.operation,
        delivery_ref: delivery,
        credentials: Map.take(context.p.credentials, [:session_id, :token]),
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret)),
        source_registration: context.source,
        recipient_receipt: context.entry,
        authority: %{
          fields: context.authority.fields,
          signature: Base.encode64(context.authority.signature)
        }
      })

    assert byte_size(payload) < 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp assert_external_delivery_pending(context) do
    assert rows(Attempt, context.p) == [context.row]
    assert reload(context.right) == context.right
    assert warning_delivery_availabilities(context) == []
    assert delivery_history(context.p.account_id) == []
    assert external_report_history(context.p).status == :none
    assert external_delivery_annual(context.p) == :none
    assert_external_delivery_original(context)
  end

  defp assert_external_delivery_original(context) do
    assert result(context.attempt) == context.raw
    assert stored_external_report(context.raw.id) == context.report
    assert_external_delivery_financial(context)
  end

  defp assert_external_delivery_financial(context) do
    assert Enum.reject(rows(PlanRight, context.p), &(&1.component == :assessment)) ==
             context.other_rights

    assert Ash.get!(Commerce.AssessmentAdmission, context.row.purchase_id, authorize?: false).ordinary_refund_cutoff_at ==
             context.cutoff
  end

  defp external_delivery_committed(context, id) do
    assert [availability] = warning_delivery_availabilities(context)
    assert [history] = delivery_history(context.p.account_id)
    assert [row] = rows(Attempt, context.p)
    right = reload(context.right)
    assert_external_delivery_committed_facts(context, id, availability, history)
    assert_external_delivery_consumption(context, id, history, row, right)
    assert_external_delivery_original(context)

    assert {:ok, projection} =
             Temperament.read_external_delivered_report(context.p.credentials, id)

    assert projection.state == :available and projection.delivery_ref == id

    assert projection.sections == context.report.sections and
             projection.report_ref == context.report.id

    assert projection.successful_at == history.successful_at
    annual = external_delivery_annual(context.p)
    assert annual.delivered_at == history.successful_at

    %{
      availability: availability,
      history: history,
      row: row,
      right: right,
      projection: projection,
      annual: annual
    }
  end

  defp assert_external_delivery_committed_facts(context, id, availability, history) do
    assert availability.id == id and availability.report_id == context.report.id
    assert availability.operation_id == context.operation
    assert history.id == id and history.successful_at == availability.successful_at
    assert history.retention_class == :synthetic_minimum_history
    assert history.right_id == context.right.id and history.claim_id == context.right.claim_id

    assert history.purchase_id == context.row.purchase_id and
             history.recipient_id == context.p.account_id

    assert history.authority_receipt_digest == availability.authority_receipt_digest
  end

  defp assert_external_delivery_consumption(context, id, history, row, right) do
    assert row.state == :delivered and row.delivery_id == id
    assert row.accepted_at == context.row.accepted_at and row.claim_id == context.right.claim_id

    assert right.state == :consumed and right.id == context.right.id and
             right.claim_id == context.right.claim_id

    assert right.consumed_delivery_id == id and right.consumed_at == history.successful_at
  end

  defp assert_external_delivery_retries(context, committed, id) do
    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(context, "retry", id)

    assert external_delivery_committed(context, id) == committed

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(%{context | p: verified_party()}, "deny_current", id)

    assert external_delivery_committed(context, id) == committed

    for cut <- ["deny_source", "deny_recipient"] do
      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               external_delivery_restart(context, cut, id)

      assert external_delivery_committed(context, id) == committed
    end

    assert {:ok, :checked} =
             Ash.transact(Attempt, fn ->
               assert @denied =
                        Temperament.read_external_delivered_report(context.p.credentials, id)

               :checked
             end)

    assert external_delivery_committed(context, id) == committed
  end

  defp assert_external_delivery_restriction(context, committed, id) do
    payment = Ash.get!(Commerce.VerifiedPayment, context.right.payment_id, authorize?: false)
    provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()

    assert {:ok, dispute} =
             Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(context, "deny_current", id)

    assert_external_delivery_retained(context, committed)
    assert warning_delivery_availabilities(context) == [committed.availability]
    qualify_delivery_dispute(dispute, payment, provider_id, :restored)

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(context, "retry", id)

    assert external_delivery_committed(context, id) == committed
  end

  defp external_delivery_annual(p) do
    assert {:ok, {:ok, evidence}} =
             Ash.transact(Attempt, fn ->
               Temperament.latest_paid_assessment_delivery(p.account_id)
             end)

    evidence
  end

  defp assert_external_delivery_retained(context, committed) do
    assert delivery_history(context.p.account_id) == [committed.history]
    assert external_delivery_annual(context.p) == committed.annual
    assert reload(context.right) == committed.right
    assert_external_delivery_financial(context)
  end

  defp assert_external_delivery_withdrawal(f, context, committed, id) do
    assert {:ok, :withdrawn} =
             AssessmentInterpretations.withdraw_external(
               f.publisher,
               context.item.id,
               context.item.digest
             )

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(context, "deny_current", id)

    assert_external_delivery_retained(context, committed)
    assert warning_delivery_availabilities(context) == [committed.availability]
    assert_external_delivery_original(context)

    assert :ok =
             SyntheticSuppression.withdraw_attempts(
               proof(%{scope: :withdraw_attempts, subject_id: context.p.account_id})
             )

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             external_delivery_restart(context, "deny_current", id)

    assert rows(Attempt, context.p) == [] and warning_delivery_availabilities(context) == []
    assert is_nil(result(context.attempt)) and is_nil(stored_external_report(context.raw.id))
    assert_external_delivery_retained(context, committed)
  end

  test "WELL-621 revoked recipient session denies both historical read and exact replay" do
    fixture("en", fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      attempt = complete_external_result(p, binding, entry, "en", 1)
      raw = result(attempt)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
      report = stored_external_report(raw.id)
      operation = uuid()

      authority =
        proof(
          external_delivery_fields(p, attempt, binding, raw, report, reload(right), operation)
        )

      assert {:ok, delivery} =
               Temperament.deliver_external_report(
                 p.credentials,
                 attempt.id,
                 operation,
                 authority
               )

      consumed = reload(right)
      assert :ok = Identity.revoke_session(p.credentials)

      assert @denied =
               Temperament.read_external_delivered_report(p.credentials, delivery.delivery_ref)

      assert @denied =
               Temperament.deliver_external_report(
                 p.credentials,
                 attempt.id,
                 operation,
                 authority
               )

      assert reload(right) == consumed
      assert [%{id: id}] = delivery_history(p.account_id)
      assert id == delivery.delivery_ref
    end)
  end

  for first <- [:delivery, :withdrawal] do
    test "WELL-621 independent external delivery versus purpose withdrawal #{first} first" do
      fixture("en", fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = complete_external_result(p, binding, entry, "en", 1)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        operation = uuid()

        authority =
          proof(
            external_delivery_fields(p, attempt, binding, raw, report, reload(right), operation)
          )

        deliver = fn ->
          Temperament.deliver_external_report(p.credentials, attempt.id, operation, authority)
        end

        erase = fn ->
          SyntheticSuppression.withdraw_attempts(
            proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
          )
        end

        assert_external_delivery_order(unquote(first), deliver, erase, p, right)
        assert is_nil(result(attempt)) and is_nil(stored_external_report(raw.id))
        assert cutoff(paid)
      end)
    end
  end

  for first <- [:delivery, :interpretation] do
    test "WELL-621 independent external delivery versus interpretation withdrawal #{first} first" do
      fixture("en", fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = complete_external_result(p, binding, entry, "en", 1)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        operation = uuid()

        authority =
          proof(
            external_delivery_fields(p, attempt, binding, raw, report, reload(right), operation)
          )

        deliver = fn ->
          Temperament.deliver_external_report(p.credentials, attempt.id, operation, authority)
        end

        withdraw = fn ->
          AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)
        end

        assert_external_interpretation_order(unquote(first), deliver, withdraw, p, right)
        assert stored_external_report(raw.id).id == report.id and cutoff(paid)
      end)
    end
  end

  defp assert_external_interpretation_order(:delivery, deliver, withdraw, p, right) do
    assert {{:ok, receipt}, {:ok, :withdrawn}} = contend(deliver, withdraw)
    assert [%{id: id, successful_at: at}] = delivery_history(p.account_id)
    assert id == receipt.delivery_ref and at == receipt.successful_at
    assert reload(right).state == :consumed
    assert @denied = deliver.()
    assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
  end

  defp assert_external_interpretation_order(:interpretation, deliver, withdraw, p, right) do
    assert {{:ok, :withdrawn}, @denied} = contend(withdraw, deliver)
    assert [] == delivery_history(p.account_id)
    assert reload(right).state == :held_unconsumed and is_nil(reload(right).consumed_delivery_id)
  end

  defp assert_external_delivery_order(:delivery, deliver, erase, p, right) do
    assert {{:ok, receipt}, :ok} = contend(deliver, erase)
    assert [%{id: id, successful_at: at}] = delivery_history(p.account_id)
    assert id == receipt.delivery_ref and at == receipt.successful_at
    assert reload(right).state == :consumed
    assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
  end

  defp assert_external_delivery_order(:withdrawal, deliver, erase, p, right) do
    assert {:ok, @denied} = contend(erase, deliver)
    assert [] == delivery_history(p.account_id)
    assert is_nil(reload(right).consumed_delivery_id)
  end

  for mode <- [:correction_first, :restore_after_delivery, :end_after_delivery] do
    test "WELL-621 exact external original provider restriction #{mode}" do
      external_dispute_fixture(fn f, p, binding, entry, right ->
        attempt = complete_external_result(p, binding, entry, "en", 1)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        held = reload(right)
        operation = uuid()

        authority =
          proof(external_delivery_fields(p, attempt, binding, raw, report, held, operation))

        payment = Ash.get!(Commerce.VerifiedPayment, held.payment_id, authorize?: false)
        provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()

        restrict_source = fn ->
          Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)
        end

        deliver = fn ->
          Temperament.deliver_external_report(p.credentials, attempt.id, operation, authority)
        end

        assert_external_correction(
          unquote(mode),
          deliver,
          restrict_source,
          p,
          right,
          report,
          payment,
          provider_id
        )
      end)
    end
  end

  defp assert_external_correction(
         :correction_first,
         deliver,
         restrict,
         p,
         right,
         _report,
         payment,
         provider_id
       ) do
    held = reload(right)
    assert {{:ok, dispute}, @denied} = contend(restrict, deliver)
    assert [] == delivery_history(p.account_id) and reload(right) == held
    qualify_delivery_dispute(dispute, payment, provider_id, :lost)
    assert reload(right).state == :ended and is_nil(reload(right).consumed_delivery_id)
    assert @denied = deliver.()
  end

  defp assert_external_correction(mode, deliver, restrict, p, right, report, payment, provider_id) do
    assert {{:ok, receipt}, {:ok, dispute}} = contend(deliver, restrict)
    consumed = reload(right)
    id = receipt.delivery_ref
    assert consumed.state == :consumed and consumed.consumed_delivery_id == id
    assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
    outcome = if mode == :restore_after_delivery, do: :restored, else: :lost
    qualify_delivery_dispute(dispute, payment, provider_id, outcome)
    final = reload(right)

    assert final.claim_id == consumed.claim_id and final.consumed_delivery_id == id and
             final.consumed_at == consumed.consumed_at

    assert [%{id: ^id, successful_at: at}] = delivery_history(p.account_id)
    assert at == receipt.successful_at

    if outcome == :restored do
      assert final.state == :consumed
      assert {:ok, read} = Temperament.read_external_delivered_report(p.credentials, id)
      assert read.report_ref == report.id
      assert {:ok, ^receipt} = deliver.()
    else
      assert final.state == :ended
      assert @denied = Temperament.read_external_delivered_report(p.credentials, id)
      assert @denied = deliver.()
    end
  end

  defp external_dispute_fixture(run), do: external_dispute_fixture("en", 1, run)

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

  defp qualify_delivery_dispute(dispute_id, payment, provider_id, outcome) do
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

  defp delivery_history(recipient) do
    AssessmentDeliveryHistory
    |> Ash.Query.filter(recipient_id == ^recipient)
    |> Ash.read!(authorize?: false)
  end

  defp external_delivery_fields(p, attempt, binding, raw, report, held, operation) do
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

  defp timely_external_submit(context) do
    at_attempt(context.a, -1, fn ->
      Temperament.submit_external_attempt(
        context.p.credentials,
        context.a.id,
        context.request
      )
    end)
  end

  defp boundary_external_expire(context) do
    at_attempt(context.a, 0, fn ->
      Temperament.expire_external_attempt(context.p.credentials, context.a.id)
    end)
  end

  defp assert_integrated_submit_expiry(:submit_first, submit, expire, context) do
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

  defp assert_integrated_submit_expiry(:expiry_first, submit, expire, context) do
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

  defp assert_expired_without_acceptance(context) do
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

  defp hold_warning_boundary(:owner_lock, recipient) do
    Ash.get!(NewYou.Privacy.SyntheticDeletionScope, recipient,
      lock: :for_update,
      authorize?: false
    )
  end

  defp hold_warning_boundary(:receipt_write_lock, _recipient) do
    # SHARE ROW EXCLUSIVE allows the existing receipt lookup (AccessShare),
    # but blocks the subsequent insert until after the authoritative deadline.
    NewYou.Repo.query!(
      "LOCK TABLE communications_assessment_reminders IN SHARE ROW EXCLUSIVE MODE"
    )
  end

  defp hold_warning_boundary(:receipt_read_lock, _recipient) do
    NewYou.Repo.query!("LOCK TABLE communications_assessment_reminders IN ACCESS EXCLUSIVE MODE")
  end

  defp shift_warning_deadline(id, deadline) do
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

  defp warning_fields(row, entry) do
    %{
      scope: :external_assessment_warning,
      attempt_id: row.id,
      claim_id: row.claim_id,
      warning_at_us: DateTime.to_unix(row.warning_at, :microsecond),
      deadline_us: DateTime.to_unix(row.deadline, :microsecond),
      recipient_receipt: entry
    }
  end

  defp warning_receipt(id),
    do: Ash.get!(AssessmentReminder, id, authorize?: false, error?: false)

  defp warning_receipt_revision(id) do
    P805.scalar(
      "SELECT xmin::text FROM communications_assessment_reminders WHERE attempt_id = $1",
      [
        Ecto.UUID.dump!(id)
      ]
    )
  end

  defp at_warning(row, offset, run) do
    key = {Attempts, :clock}
    previous = Process.get(key)
    Process.put(key, DateTime.add(row.warning_at, offset, :microsecond))

    try do
      run.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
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

  defp assert_warning_no_native_delivery(p, entry) do
    assert delivery_history(p.account_id) == []
    right = Ash.get!(PlanRight, entry.right_id, authorize?: false)
    assert is_nil(right.consumed_delivery_id) and is_nil(right.consumed_at)

    refute AssessmentAvailability
           |> Ash.Query.filter(recipient_id == ^p.account_id)
           |> Ash.exists?(authorize?: false)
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

  defp assert_hidden_warning(context, signed) do
    assert @denied = Communications.execute_external_assessment_warning(signed)

    assert @denied =
             Communications.external_assessment_warning(context.p.credentials, context.a.id)

    assert @denied = Communications.execute_assessment_warning(context.a.id)
    assert @denied = Communications.assessment_warning(context.p.credentials, context.a.id)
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

  defp warning_delivery_availabilities(context) do
    AssessmentAvailability
    |> Ash.Query.filter(recipient_id == ^context.p.account_id)
    |> Ash.read!(authorize?: false)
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

  for {locale, count, distribution} <- [{"en", 25, [10, 10, 4, 1]}, {"af", 37, [12, 12, 8, 5]}] do
    @journey_locale locale
    @journey_count count
    @journey_distribution distribution

    @tag timeout: 240_000
    test "WELL-627 external exact #{@journey_count}-question #{@journey_locale} owner-backed deliberate browser review and committed report" do
      locale = @journey_locale
      count = @journey_count
      distribution = @journey_distribution

      fixture(locale, count, fn f, paid, _, binding, entry, original_right ->
        p = paid.recipient
        register_recipient(p, entry)

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: p.account_id})
                 )

        path = "/participant-external/#{locale}"
        {:ok, home, _} = live(journey_conn(p, locale), path)
        assert has_element?(home, "#assessment-start")

        assert has_element?(
                 home,
                 ~s(main[phx-hook="NewYouWeb.AssessmentJourneyLive.ExternalAssessmentGuard"])
               )

        assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()
        {:ok, page, _} = live(journey_conn(p, locale), path <> "/assessment")
        [attempt] = rows(Attempt, p)
        assert attempt.right_id == original_right.id and attempt.locale == locale

        choices =
          distribution
          |> Enum.with_index()
          |> Enum.flat_map(fn {n, i} -> List.duplicate(i, n) end)

        Enum.with_index(choices, 1)
        |> Enum.each(fn {choice, index} ->
          assert has_element?(page, "#assessment-question-heading")
          token = journey_choice(page, choice)
          page |> form("#assessment-question", choice: token) |> render_submit()
          if index < count, do: page |> element("button[phx-click=next]") |> render_click()
        end)

        assert [%{revision: ^count, accepted_at: nil}] = rows(Attempt, p)
        assert has_element?(page, "#assessment-review-final")
        page |> element("#assessment-review-final") |> render_click()
        assert has_element?(page, "#assessment-final-submit")

        [intent] =
          render(page)
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#assessment-final-submit input[name=intent]")
          |> LazyHTML.attribute("value")

        assert :error =
                 NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                   p.credentials,
                   locale,
                   intent
                 )

        assert {:ok, _, _} =
                 NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                   p.credentials,
                   locale,
                   intent,
                   :external
                 )

        assert @denied = Temperament.participant_review(p.credentials, locale, attempt.id, count)
        assert is_nil(cutoff(paid))
        # Multiple malformed/oversized/foreign-scope events cannot freeze or
        # create a cutoff. Each new review refreshes the exact current intent.
        for forged <- [
              "wrong",
              String.duplicate("x", 4097),
              NewYouWeb.AssessmentJourneyTransport.choice({:other, 1}, "o1")
            ] do
          render_submit(page, "confirm_final", %{"intent" => forged})
          assert is_nil(cutoff(paid))
          assert reload(original_right).state == :held_unconsumed
          assert is_nil(result(attempt))
          page |> element("#assessment-review-final") |> render_click()
        end

        page |> form("#assessment-final-submit") |> render_submit()
        assert has_element?(page, "#assessment-accepted-pending")
        assert cutoff(paid)
        assert reload(original_right).state == :held_unconsumed
        assert is_nil(result(attempt)) and delivery_history(p.account_id) == []
        {:ok, recovered, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(recovered, "#assessment-accepted-pending")
        refute has_element?(recovered, "#assessment-final-submit")
        {:ok, neutral, _} = live(journey_conn(p, locale), "/participant/#{locale}/assessment")
        refute has_element?(neutral, "#assessment-accepted-pending")

        refute has_element?(
                 neutral,
                 ~s(main[phx-hook="NewYouWeb.AssessmentJourneyLive.ExternalAssessmentGuard"])
               )

        refute has_element?(neutral, "#assessment-committed-report")

        # Only the separately authorized owners may generate and commit delivery.
        assert {:ok, _} = Temperament.recover_external_submission(p.credentials, attempt.id)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        recovered |> element("#assessment-pending-check") |> render_click()
        assert has_element?(recovered, "#assessment-accepted-pending")
        assert reload(original_right).state == :held_unconsumed
        assert delivery_history(p.account_id) == []
        held = reload(original_right)
        operation = uuid()

        authority =
          proof(external_delivery_fields(p, attempt, binding, raw, report, held, operation))

        assert {:ok, receipt} =
                 Temperament.deliver_external_report(
                   p.credentials,
                   attempt.id,
                   operation,
                   authority
                 )

        consumed = reload(original_right)
        assert consumed.consumed_delivery_id == receipt.delivery_ref
        recovered |> element("#assessment-pending-check") |> render_click()
        assert has_element?(recovered, "#assessment-committed-report")
        html = render(recovered)

        assert Enum.count(LazyHTML.query(LazyHTML.from_fragment(html), "[data-report-section]")) ==
                 12

        assert Enum.count(
                 LazyHTML.query(
                   LazyHTML.from_fragment(html),
                   "[data-report-section=exact_score_breakdown] dd"
                 )
               ) == 4

        Enum.each(distribution, &assert(html =~ "#{&1} / #{count}"))

        assert has_element?(
                 recovered,
                 "[data-report-section=primary_temperament] p",
                 NewYouWeb.AssessmentReportPreview.wording(locale, :ambiguous)
               )

        refute html =~ attempt.id
        refute html =~ report.id
        refute html =~ receipt.delivery_ref
        assert has_element?(recovered, "[data-report-test-structural-labels]", "TEST")

        expected_labels =
          if locale == "af",
            do: ~w(W X Y Z) |> Enum.map(&("TEST-groep " <> &1)),
            else: ~w(W X Y Z) |> Enum.map(&("TEST group " <> &1))

        Enum.each(expected_labels, fn label ->
          assert has_element?(recovered, "[data-report-section=exact_score_breakdown] dt", label)
        end)

        assert reload(original_right) == consumed
        assert [%{id: history}] = delivery_history(p.account_id)
        assert history == receipt.delivery_ref

        {:ok, other, _} = live(journey_conn(verified_party(), locale), path <> "/assessment")
        refute has_element?(other, "#assessment-committed-report")

        {:ok, wrong_language, _} =
          live(
            journey_conn(p, opposite(locale)),
            "/participant-external/#{opposite(locale)}/assessment"
          )

        refute has_element?(wrong_language, "#assessment-committed-report")
        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, revoked_credentials} = Identity.PasswordSession.issue_current(account)
        revoked = %{p | credentials: revoked_credentials}
        {:ok, revoked_page, _} = live(journey_conn(revoked, locale), path <> "/assessment")
        assert has_element?(revoked_page, "#assessment-committed-report")
        assert :ok = Identity.PasswordSession.logout(revoked_credentials)
        render_click(revoked_page, "check", %{})
        refute has_element?(revoked_page, "#assessment-committed-report")

        registered_source = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        render_click(recovered, "check", %{})
        refute has_element?(recovered, "#assessment-committed-report")
        Application.put_env(:new_you, @source, registered_source)
        {:ok, recovered, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(recovered, "#assessment-committed-report")
        Application.delete_env(:new_you, @registry)
        render_click(recovered, "check", %{})
        refute has_element?(recovered, "#assessment-committed-report")
        register_recipient(p, entry)
        {:ok, current, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(current, "#assessment-committed-report")

        assert {:ok, :withdrawn} =
                 AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

        render_click(current, "check", %{})
        refute has_element?(current, "#assessment-committed-report")

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert [] == rows(Attempt, p)
        assert is_nil(result(attempt)) and is_nil(stored_external_report(raw.id))
        assert reload(original_right) == consumed
        assert [%{id: ^history}] = delivery_history(p.account_id)
      end)
    end
  end

  test "WELL-627 fixed external transport rejects malformed path/query/body, payer and scope-token replay" do
    expiry_distinct_payer_fixture(fn _, paid, _, binding, entry, _ ->
      p = paid.recipient
      register_recipient(p, entry)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      path = "/participant-external/en"
      assert 404 == get(journey_conn(p, "en"), path <> "?source=external").status
      assert 404 == get(journey_conn(p, "en"), path <> "/bad").status
      assert 404 == post(journey_conn(p, "en"), path, %{"candidate" => binding.id}).status
      {:ok, outsider, _} = live(journey_conn(paid.payer, "en"), path)
      refute has_element?(outsider, "#assessment-start")
      assert [] == rows(Attempt, p)
      alias NewYouWeb.AssessmentJourneyTransport, as: Transport
      token = Transport.choice({:fictional, 1}, "o1", :external)
      assert :error == Transport.read_choice({:fictional, 1}, token)
      assert {:ok, "o1"} == Transport.read_choice({:fictional, 1}, token, :external)

      assert :error ==
               Transport.read_choice({:fictional, 1}, String.duplicate("x", 1025), :external)
    end)
  end

  defp accepted_attention_attempt(p, binding, entry, locale) do
    grant_external(p, entry)
    assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, locale, uuid())
    assert {:ok, %{revision: 1}} = save_external(p, attempt, 0, "o1")

    assert {:ok, %{state: :accepted_pending}} =
             Temperament.submit_external_attempt(p.credentials, attempt.id, %{
               binding: binding,
               locale: locale,
               revision: 1,
               operation_id: uuid()
             })

    attempt
  end

  defp assert_attention_pending(view, locale) do
    assert has_element?(
             view,
             "#assessment-accepted-pending",
             NewYouWeb.AssessmentReportPreview.wording(locale, :pending)
           )

    refute has_element?(view, "#assessment-report-unavailable")

    refute has_element?(
             view,
             "#assessment-final-submit,#assessment-committed-report,#assessment-question"
           )
  end

  defp assert_report_attention(view, locale) do
    assert has_element?(
             view,
             "#assessment-report-unavailable",
             NewYouWeb.AssessmentReportPreview.wording(locale, :unavailable)
           )

    assert has_element?(view, "#assessment-report-unavailable-check")

    refute has_element?(
             view,
             "#assessment-accepted-pending,#assessment-final-submit,#assessment-committed-report,#assessment-question,#assessment-start,#assessment-continue"
           )
  end

  defp assert_attention_denied(view) do
    refute has_element?(
             view,
             "#assessment-report-unavailable,#assessment-accepted-pending,#assessment-final-submit,#assessment-committed-report,#assessment-question"
           )
  end

  defp attention_facts(p, right, attempt, raw, paid) do
    %{
      attempt: Ash.get!(Attempt, attempt.id, authorize?: false),
      result: result(attempt),
      report: stored_external_report(raw.id),
      right: reload(right),
      cutoff: cutoff(paid),
      history: delivery_history(p.account_id)
    }
  end

  defp attention_distinct_fixture(locale, run) do
    w625_source_fixture(locale, 1, run, fn next ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        refute paid.recipient.account_id == paid.payer.account_id
        next.(paid)
      end)
    end)
  end

  for {locale, suppression} <- [{"en", :purpose}, {"af", :deletion}] do
    @attention_locale locale
    @attention_suppression suppression
    test "WELL-632 mounted #{@attention_locale} accepted pending changes only after exact Content withdrawal and currently denied scope" do
      locale = @attention_locale

      attention_distinct_fixture(locale, fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = accepted_attention_attempt(p, binding, entry, locale)
        id = attempt.id
        path = "/participant-external/#{locale}/assessment"

        read = fn ->
          Temperament.external_participant_pending(p.credentials, locale, {:screen, id})
        end

        assert {:ok, %{state: :accepted_pending, id: ^id}} = read.()
        assert is_nil(result(attempt))
        {:ok, page, _} = live(journey_conn(p, locale), path)
        assert_attention_pending(page, locale)
        page |> element("#assessment-pending-check") |> render_click()
        assert is_nil(result(attempt)) and [] == delivery_history(p.account_id)

        assert {:ok, %{state: :result_prepared}} =
                 Temperament.recover_external_submission(p.credentials, id)

        raw = result(attempt)
        assert is_nil(stored_external_report(raw.id))
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        {item, reviews} = external_interpretation_review(f, binding)
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        assert is_nil(stored_external_report(raw.id))
        approve_external_interpretation(f, item, reviews)
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        assert is_nil(stored_external_report(raw.id))

        assert {:ok, %{state: :report_prepared}} =
                 Temperament.recover_external_report(p.credentials, id)

        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        before = attention_facts(p, right, attempt, raw, paid)

        assert not is_nil(before.cutoff) and before.right.state == :held_unconsumed and
                 before.history == []

        assert before.report
        assert is_nil(before.right.consumed_delivery_id)

        assert {:ok, :withdrawn} =
                 P805.independent_fixture_task(fn ->
                   AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)
                 end)
                 |> Task.await(15_000)

        page |> element("#assessment-pending-check") |> render_click()
        assert_report_attention(page, locale)
        assert {:ok, %{state: :report_unavailable, id: ^id}} = read.()

        assert has_element?(
                 page,
                 "#assessment-report-unavailable",
                 NewYouWeb.AssessmentReportPreview.wording(locale, :unavailable)
               )

        page |> element("#assessment-report-unavailable-check") |> render_click()
        assert_report_attention(page, locale)
        render_submit(page, "confirm_final", %{"intent" => "wrong"})
        assert_report_attention(page, locale)
        assert attention_facts(p, right, attempt, raw, paid) == before

        assert @denied =
                 Temperament.external_participant_pending(
                   paid.payer.credentials,
                   locale,
                   {:screen, id}
                 )

        assert @denied =
                 Temperament.external_participant_pending(
                   verified_party().credentials,
                   locale,
                   {:screen, id}
                 )

        assert @denied = Temperament.participant_pending(p.credentials, locale, {:screen, id})

        assert {:ok, :nested_checked} =
                 Ash.transact(Attempt, fn ->
                   assert @denied = read.()
                   :nested_checked
                 end)

        {:ok, payer, _} = live(journey_conn(paid.payer, locale), path)
        assert_attention_denied(payer)

        registered_source = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        render_click(page, "check", %{})
        assert_attention_denied(page)
        assert @denied = read.()
        Application.put_env(:new_you, @source, registered_source)
        {:ok, page, _} = live(journey_conn(p, locale), path)
        assert_report_attention(page, locale)

        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, revoked_credentials} = Identity.PasswordSession.issue_current(account)
        revoked = %{p | credentials: revoked_credentials}
        {:ok, revoked_page, _} = live(journey_conn(revoked, locale), path)
        assert_report_attention(revoked_page, locale)
        assert :ok = Identity.PasswordSession.logout(revoked_credentials)
        render_click(revoked_page, "check", %{})
        assert_attention_denied(revoked_page)
        assert attention_facts(p, right, attempt, raw, paid) == before

        assert :ok = suppress_attention(@attention_suppression, p)
        render_click(page, "check", %{})
        assert_attention_denied(page)
        assert @denied = read.()
        assert [] == rows(Attempt, p)
        assert is_nil(result(attempt)) and is_nil(stored_external_report(raw.id))
        assert cutoff(paid) == before.cutoff
        assert is_nil(reload(right).consumed_delivery_id) and [] == delivery_history(p.account_id)
      end)
    end
  end

  defp suppress_attention(:purpose, p),
    do:
      SyntheticSuppression.withdraw_attempts(
        proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
      )

  defp suppress_attention(:deletion, p),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: p.account_id})
      )

  test "WELL-632 actual mounted provider correction cannot become report attention or consume" do
    external_dispute_fixture(fn f, p, binding, entry, right ->
      locale = "en"
      attempt = accepted_attention_attempt(p, binding, entry, locale)
      id = attempt.id
      assert {:ok, _} = Temperament.recover_external_submission(p.credentials, id)
      raw = result(attempt)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      assert {:ok, _} = Temperament.recover_external_report(p.credentials, id)
      report = stored_external_report(raw.id)

      assert {:ok, :withdrawn} =
               AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

      {:ok, page, _} = live(journey_conn(p, locale), "/participant-external/en/assessment")
      assert_report_attention(page, locale)
      original = reload(right)
      payment = Ash.get!(Commerce.VerifiedPayment, right.payment_id, authorize?: false)
      provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()

      assert {:ok, _} =
               Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

      render_click(page, "check", %{})
      assert_attention_denied(page)

      assert @denied =
               Temperament.external_participant_pending(p.credentials, locale, {:screen, id})

      assert result(attempt) == raw and stored_external_report(raw.id) == report
      assert reload(right).claim_id == original.claim_id
      assert is_nil(reload(right).consumed_delivery_id) and [] == delivery_history(p.account_id)
    end)
  end

  test "WELL-632 inconsistent persisted Content withdrawal evidence denies instead of classifying attention" do
    attention_distinct_fixture("en", fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      attempt = accepted_attention_attempt(p, binding, entry, "en")
      id = attempt.id
      assert {:ok, _} = Temperament.recover_external_submission(p.credentials, id)
      raw = result(attempt)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      {:ok, page, _} = live(journey_conn(p, "en"), "/participant-external/en/assessment")
      assert_attention_pending(page, "en")
      before = attention_facts(p, right, attempt, raw, paid)

      # Isolated corruption control: a direct low-level TEST write is not
      # owner approval. The exact positive history check must deny even a
      # persisted withdrawal stage whose decision map differs from publication.
      published =
        NewYou.Content.AssessmentInterpretationPublication
        |> Ash.Query.filter(interpretation_id == ^item.id and stage == :published)
        |> Ash.read_one!(authorize?: false)

      attrs =
        Map.take(published, [
          :author_id,
          :actor_id,
          :grant_id,
          :grant_version,
          :digest,
          :reviews,
          :interpretation_id
        ])

      malformed =
        attrs |> Map.put(:stage, :withdrawn) |> put_in([:reviews, "methodology"], uuid())

      assert {:ok, _} =
               Ash.create(NewYou.Content.AssessmentInterpretationPublication, malformed,
                 action: :record,
                 authorize?: false
               )

      assert @denied =
               Temperament.external_participant_pending(p.credentials, "en", {:screen, id})

      render_click(page, "check", %{})
      assert_attention_denied(page)
      assert attention_facts(p, right, attempt, raw, paid) == before
    end)
  end

  defp journey_conn(p, locale) do
    Plug.Test.init_test_session(build_conn(), %{
      identity_session_id: p.credentials.session_id,
      identity_token: p.credentials.token,
      identity_locale: locale
    })
  end

  defp journey_choice(view, index) do
    matches = Regex.scan(~r/name="choice" value="([^"]+)"/, render(view))
    [_, token] = Enum.fetch!(matches, index)
    token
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

  defp external_labels_fixture(locale, run) do
    w625_source_fixture(locale, 2, run, fn next ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        refute paid.recipient.account_id == paid.payer.account_id
        next.(paid)
      end)
    end)
  end

  defp external_labels_delivery(context) do
    Temperament.deliver_external_report(
      context.p.credentials,
      context.attempt.id,
      context.operation,
      context.authority
    )
  end

  defp external_labels_expected("en"),
    do: %{
      locale: "en",
      rows: [
        {"Fictional external prompt EN", "Fictional external prompt EN o1"},
        {"Fictional external prompt EN", "Fictional external prompt EN o2"}
      ]
    }

  defp external_labels_expected("af"),
    do: %{
      locale: "af",
      rows: [
        {"Fictional external prompt AF", "Fictional external prompt AF o1"},
        {"Fictional external prompt AF", "Fictional external prompt AF o2"}
      ]
    }

  for {locale, withdrawal} <- [{"en", :interpretation}, {"af", :candidate}] do
    @retained_external_locale locale
    @retained_external_withdrawal withdrawal
    test "WELL-633 exact own original committed #{@retained_external_locale} external labels only, current receipt and no annual re-gate" do
      locale = @retained_external_locale

      external_labels_fixture(locale, fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        context = external_delivery_restart_context(f, p, binding, entry, right)
        expected = external_labels_expected(locale)
        assert @denied = Temperament.read_external_delivered_answers(p.credentials, uuid())

        assert @denied =
                 Temperament.read_external_delivered_answers(p.credentials, context.attempt.id)

        # A genuinely provisional delivery acknowledgement must not disclose its
        # labels in the same enclosing transaction. Rollback leaves no availability.
        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   assert {:ok, %{delivery_ref: id}} = external_labels_delivery(context)
                   assert @denied = Temperament.read_external_delivered_answers(p.credentials, id)
                   send(self(), :external_labels_rollback)
                   Ash.DataLayer.rollback(Attempt, :external_labels_cut)
                 end)

        assert_receive :external_labels_rollback
        assert_external_delivery_pending(context)
        assert {:ok, receipt} = external_labels_delivery(context)
        id = receipt.delivery_ref
        committed = external_delivery_committed(context, id)
        assert committed.row.revision == 2 and committed.row.frozen_revision == 2
        read = fn -> Temperament.read_external_delivered_answers(p.credentials, id) end
        assert {:ok, ^expected} = read.()
        assert {:ok, ^expected} = P805.independent_fixture_task(read) |> Task.await(15_000)

        assert {:ok, {:denied, :annual_interval}} =
                 Ash.transact(Commerce.Purchase, fn ->
                   Commerce.AssessmentAdmissions.eligible?(p.account_id)
                 end)

        assert {:ok, ^expected} = read.()
        assert @denied = Temperament.read_delivered_answers(p.credentials, id)

        for other <- [
              paid.payer.credentials,
              f.methodology.credentials,
              verified_party().credentials
            ] do
          assert @denied = Temperament.read_external_delivered_answers(other, id)
        end

        assert {:ok, :nested_checked} =
                 Ash.transact(Attempt, fn ->
                   assert @denied = read.()
                   :nested_checked
                 end)

        # Retiring the original version closes new admission, not the current
        # original consumed source. A changed registry is not a successor grant.
        assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)
        assert {:ok, ^expected} = read.()
        registry = Application.fetch_env!(:new_you, @registry)

        for bad <- [
              nil,
              %{entry | source_digest: String.duplicate("f", 64)},
              %{entry | right_id: uuid()}
            ] do
          if is_nil(bad),
            do: Application.delete_env(:new_you, @registry),
            else: register_recipient(p, bad)

          assert @denied = read.()
        end

        Application.put_env(:new_you, @registry, registry)
        assert {:ok, ^expected} = read.()

        source = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        assert @denied = read.()
        Application.put_env(:new_you, @source, source)
        assert {:ok, ^expected} = read.()

        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, revoked} = Identity.PasswordSession.issue_current(account)
        assert {:ok, ^expected} = Temperament.read_external_delivered_answers(revoked, id)
        assert :ok = Identity.PasswordSession.logout(revoked)
        assert @denied = Temperament.read_external_delivered_answers(revoked, id)
        assert {:ok, ^expected} = read.()
        assert external_delivery_committed(context, id) == committed

        assert {:ok, :withdrawn} =
                 withdraw_external_label_source(
                   @retained_external_withdrawal,
                   f,
                   binding,
                   context.item
                 )

        assert @denied = read.()
        assert_external_delivery_retained(context, committed)
        assert_external_delivery_original(context)
        assert warning_delivery_availabilities(context) == [committed.availability]
        assert rows(Attempt, p) == [committed.row]
      end)
    end
  end

  defp withdraw_external_label_source(:interpretation, f, _, item),
    do: AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

  defp withdraw_external_label_source(:candidate, f, binding, _),
    do: Temperament.withdraw_candidate(f.publisher, binding)

  test "WELL-633 natural expiry after exact external label derivation denies current disclosure" do
    fixture("en", 2, fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      context = external_delivery_restart_context(f, p, binding, entry, right)
      assert {:ok, receipt} = external_labels_delivery(context)
      id = receipt.delivery_ref
      committed = external_delivery_committed(context, id)
      expected = external_labels_expected("en")
      read = fn -> Temperament.read_external_delivered_answers(p.credentials, id) end
      assert {:ok, ^expected} = read.()
      deadline = DateTime.add(DateTime.utc_now(:second), 5)

      assert %{num_rows: 1} =
               NewYou.Repo.query!("UPDATE sessions SET expires_at = $1 WHERE id = $2", [
                 DateTime.to_naive(deadline),
                 Ecto.UUID.dump!(p.credentials.session_id)
               ])

      holder = external_labels_holder(read)

      assert @denied =
               holder.(fn ->
                 current = DateTime.utc_now()
                 assert DateTime.before?(current, deadline)
                 send(self(), :external_labels_before_expiry)
                 Process.sleep(DateTime.diff(deadline, current, :millisecond) + 1)
                 refute DateTime.before?(DateTime.utc_now(), deadline)
                 send(self(), :external_labels_after_expiry)
               end)

      assert_receive :external_labels_before_expiry
      assert_receive :external_labels_after_expiry
      assert @denied = read.()
      assert_external_delivery_retained(context, committed)
      assert_external_delivery_original(context)
      assert warning_delivery_availabilities(context) == [committed.availability]
      assert rows(Attempt, p) == [committed.row]
    end)
  end

  defp external_labels_holder(read) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :temperament, :retained_answers, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.external_labels_checkpoint/4, {self(), barrier})

      try do
        read.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def external_labels_checkpoint(_, _, %{stage: :projection_ready}, {owner, barrier})
      when owner == self(), do: barrier.()

  def external_labels_checkpoint(_, _, _, _), do: :ok

  for kind <- [:correction, :deletion], winner <- [:read, :restriction] do
    @external_labels_kind kind
    @external_labels_winner winner
    test "WELL-633 actual independent external label read vs #{@external_labels_kind} #{@external_labels_winner} first" do
      external_dispute_fixture("en", 2, fn f, p, binding, entry, right ->
        context = external_delivery_restart_context(f, p, binding, entry, right)
        assert {:ok, receipt} = external_labels_delivery(context)
        id = receipt.delivery_ref
        committed = external_delivery_committed(context, id)
        expected = external_labels_expected("en")
        read = fn -> Temperament.read_external_delivered_answers(p.credentials, id) end
        payment = Ash.get!(Commerce.VerifiedPayment, right.payment_id, authorize?: false)
        provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()
        restriction = external_label_restriction(@external_labels_kind, p, payment, provider_id)
        outcome = external_label_order(@external_labels_winner, read, restriction, expected)
        assert @denied = read.()
        assert delivery_history(p.account_id) == [committed.history]
        current = reload(right)
        assert current.consumed_delivery_id == id and current.consumed_at == receipt.successful_at
        assert current.claim_id == committed.right.claim_id
        assert_external_delivery_financial(context)

        verify_external_label_restriction(
          {@external_labels_kind, @external_labels_winner},
          outcome,
          context,
          committed,
          payment,
          provider_id,
          read,
          expected
        )
      end)
    end
  end

  defp external_label_restriction(:correction, _, payment, provider_id),
    do: fn -> Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id) end

  defp external_label_restriction(:deletion, p, _, _),
    do: fn -> suppress_attention(:deletion, p) end

  defp external_label_order(:read, read, restriction, expected) do
    assert {{:ok, ^expected}, outcome} =
             contend_at_commit(external_labels_holder(read), restriction)

    outcome
  end

  defp external_label_order(:restriction, read, restriction, _) do
    assert {outcome, @denied} = contend(restriction, read)
    outcome
  end

  defp verify_external_label_restriction(
         {:correction, :read},
         {:ok, dispute},
         context,
         committed,
         payment,
         provider_id,
         read,
         expected
       ) do
    qualify_delivery_dispute(dispute, payment, provider_id, :restored)
    assert {:ok, ^expected} = read.()
    final = reload(context.right)
    assert final.state == :consumed and final.consumed_delivery_id == committed.history.id

    assert final.consumed_at == committed.history.successful_at and
             final.claim_id == committed.right.claim_id

    assert_external_delivery_original(context)
    assert delivery_history(context.p.account_id) == [committed.history]
    assert warning_delivery_availabilities(context) == [committed.availability]
    assert rows(Attempt, context.p) == [committed.row]
  end

  defp verify_external_label_restriction(
         {:correction, :restriction},
         {:ok, dispute},
         context,
         committed,
         payment,
         provider_id,
         read,
         _
       ) do
    qualify_delivery_dispute(dispute, payment, provider_id, :lost)
    assert @denied = read.()
    final = reload(context.right)
    assert final.state == :ended and final.consumed_delivery_id == committed.history.id

    assert final.consumed_at == committed.history.successful_at and
             final.claim_id == committed.right.claim_id

    assert_external_delivery_original(context)
    assert delivery_history(context.p.account_id) == [committed.history]
    assert warning_delivery_availabilities(context) == [committed.availability]
    assert rows(Attempt, context.p) == [committed.row]
  end

  defp verify_external_label_restriction({:deletion, _}, :ok, context, committed, _, _, read, _) do
    assert @denied = read.()
    assert [] == rows(Attempt, context.p)
    assert is_nil(result(context.attempt)) and is_nil(stored_external_report(context.raw.id))
    assert [] == warning_delivery_availabilities(context)
    assert delivery_history(context.p.account_id) == [committed.history]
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

  defp fixture(locale, run), do: fixture(locale, 1, run)

  defp fixture(locale, count, run) do
    w625_source_fixture(locale, count, run, fn next ->
      PaidFixtureBundle.with_checkout_bundle(locale, fn paid ->
        assert paid.recipient == paid.payer
        next.(paid)
      end)
    end)
  end

  defp expiry_distinct_payer_fixture(run) do
    w625_source_fixture("en", 1, run, fn next ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        refute paid.recipient.account_id == paid.payer.account_id
        next.(paid)
      end)
    end)
  end

  defp w625_source_fixture(locale, count, run, with_payment) do
    P805.with_credential_fixture(fn ->
      external_source_fixture(locale, count, run, with_payment)
    end)
  end

  defp external_source_fixture(locale, count, run, with_payment) do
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

  defp opposite("en"), do: "af"
  defp opposite("af"), do: "en"

  defp register_recipient(p, entry),
    do: Application.put_env(:new_you, @registry, %{p.account_id => entry})

  defp reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)
  defp uuid, do: Ecto.UUID.generate()
end
