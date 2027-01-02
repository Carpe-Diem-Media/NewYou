defmodule NewYou.Temperament.SelectedDeclarationDeliveryTest do
  use ExUnit.Case, async: false

  alias NewYou.{Commerce, Temperament}
  alias NewYou.Commerce.{HostedCheckout, HostedCheckoutReceiver, HostedPaymentEvidence}
  alias NewYou.Commerce.{OfferAdmission, OfferFixtures, PaidFixtureBundle, VerifiedPayment}
  alias NewYou.Content.{AssessmentInterpretationPackage, AssessmentInterpretations}
  alias NewYou.Entitlements.{AssessmentCreditEvidence, PlanRight}
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805

  alias NewYou.Temperament.{
    AssessmentAvailability,
    AssessmentDeliveryEvidence,
    AssessmentDeliveryHistory,
    AssessmentReport,
    AssessmentResult,
    Attempt,
    Candidate,
    CandidatePackage,
    Declaration,
    ProfileSelection
  }

  import NewYou.CandidateFixtures, only: [approved: 2, package: 0, parties: 0, with_publisher: 1]
  import NewYou.ExternalAssessmentFixtures, only: [external_fixture: 1, register: 2]

  import NewYou.ExternalInterpretationFixtures,
    only: [external_interpretation_review: 2, approve_external_interpretation: 3]

  import NewYou.Proof.DeclarationFixtures, only: [allow: 1, rows: 2]
  import NewYou.Commerce.OfferFixtures, only: [proof: 1, uuid: 0, verified_party: 0]

  require Ash.Query

  @denied {:error, :profile_unavailable}
  @source :external_assessment_source_receipts
  @registry :external_assessment_participant_receipts
  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
  @review_scopes [:methodology, :content, :en, :af, :editorial]

  setup do
    keys = [@source, @registry]

    previous = Enum.map(keys, &{&1, Application.fetch_env(:new_you, &1)})
    Enum.each([@source, @registry], &Application.delete_env(:new_you, &1))

    on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end)

    :ok
  end

  for origin <- [:self_reported, :book_derived], source <- [:neutral, :external] do
    test "WELL-635 #{origin} original Plan selection unchanged through actual later #{source} digital delivery" do
      P805.with_credential_fixture(fn ->
        p = verified_party()
        assert [] == rows(PlanRight, p)
        assert [] == rows(Declaration, p)
        assert [] == rows(ProfileSelection, p)

        assert is_nil(
                 Ash.get!(AssessmentCreditEvidence, p.account_id,
                   authorize?: false,
                   error?: false
                 )
               )

        assert is_nil(
                 Ash.get!(AssessmentDeliveryEvidence, p.account_id,
                   authorize?: false,
                   error?: false
                 )
               )

        assert :ok = OfferFixtures.establish_clear_eligibility(p)
        baseline = original_clear_basis(p)

        original = PaidFixtureBundle.grant_unrelated_plan!(p)
        assert [%{id: original_id, component: :plan}] = rows(PlanRight, p)
        assert original_id == original.id and original.state == :held_unconsumed
        assert original_clear_basis(p) == baseline

        chosen = declare_and_select(p, original, unquote(origin))
        f = with_publisher(parties())
        locale = if unquote(origin) == :self_reported, do: "en", else: "af"
        candidate = publish_questionnaire(f, unquote(source))

        # The ordinary paid-bundle fixture always re-establishes clear
        # eligibility. Here it already exists, so perform the same actual
        # checkout owner choreography without a second baseline write.
        with_later_bundle(p, fn paid ->
          assert paid.recipient == p
          refute paid.payer.account_id == p.account_id
          refute paid.accepted.purchase_id == original.purchase_id
          assert original_clear_basis(p) == baseline

          rights = rows(PlanRight, p)
          bundle = Enum.filter(rights, &(&1.purchase_id == paid.accepted.purchase_id))
          assert length(rights) == 3 and length(bundle) == 2
          assessment = Enum.find(bundle, &(&1.component == :assessment))
          plan = Enum.find(bundle, &(&1.component == :plan))
          assert assessment.payment_id == paid.payment.id
          assert plan.payment_id == paid.payment.id
          assert assessment.state == :held_unconsumed and is_nil(assessment.claim_id)
          assert is_nil(assessment.consumed_delivery_id) and plan.state == :held_unconsumed

          next = %{
            chosen: chosen,
            paid: paid,
            assessment: assessment,
            plan: plan,
            candidate: candidate,
            locale: locale,
            source: unquote(source)
          }

          assert_chosen(next)
          assert_wrong_source(next)

          assert :ok =
                   SyntheticSuppression.allow_attempts(
                     proof(%{scope: :allow_attempts, subject_id: p.account_id})
                   )

          assert_chosen(next)
          {attempt, raw} = recover_result(next)
          report = prepare_report(next, f, attempt, raw)
          deliver_and_read(next, attempt, raw, report)
        end)
      end)
    end
  end

  for origin <- [:self_reported, :book_derived], source <- [:neutral, :external] do
    test "WELL-636 #{origin} original bundle selection unchanged through its own #{source} digital delivery" do
      P805.with_credential_fixture(fn ->
        p = verified_party()
        assert [] == rows(Commerce.Purchase, p)
        assert [] == rows(PlanRight, p)
        assert [] == rows(Declaration, p)
        assert [] == rows(ProfileSelection, p)

        assert is_nil(
                 Ash.get!(AssessmentCreditEvidence, p.account_id,
                   authorize?: false,
                   error?: false
                 )
               )

        assert is_nil(
                 Ash.get!(AssessmentDeliveryEvidence, p.account_id,
                   authorize?: false,
                   error?: false
                 )
               )

        assert :ok = OfferFixtures.establish_clear_eligibility(p)
        baseline = original_clear_basis(p)

        # One actual paid bundle is both the declaration's Plan source and
        # the only subsequent digital Assessment source. The existing actual
        # checkout choreography preserves the already-established baseline.
        with_later_bundle(p, fn paid ->
          next = prepare_same_bundle(p, paid, baseline, unquote(origin), unquote(source))
          assert_chosen(next)
          assert_wrong_source(next)
          assert_pre_digital_bundle(next, baseline)

          assert :ok =
                   SyntheticSuppression.allow_attempts(
                     proof(%{scope: :allow_attempts, subject_id: p.account_id})
                   )

          assert_pre_digital_bundle(next, baseline)
          assert_chosen(next)
          {attempt, raw} = recover_result(next)
          report = prepare_report(next, next.fixture, attempt, raw)
          deliver_and_read(next, attempt, raw, report)
        end)
      end)
    end
  end

  defp prepare_same_bundle(p, paid, baseline, origin, source) do
    assert paid.recipient == p
    refute paid.payer.account_id == p.account_id
    assert original_clear_basis(p) == baseline
    rights = rows(PlanRight, p)
    assert length(rights) == 2
    assert Enum.all?(rights, &(&1.purchase_id == paid.accepted.purchase_id))

    assert Enum.all?(
             rights,
             &(&1.payment_id == paid.payment.id and &1.recipient_id == p.account_id)
           )

    assessment = Enum.find(rights, &(&1.component == :assessment))
    plan = Enum.find(rights, &(&1.component == :plan))
    assert assessment.state == :held_unconsumed
    assert plan.state == :held_unconsumed
    assert is_nil(assessment.claim_id) and is_nil(assessment.consumed_delivery_id)

    chosen = declare_and_select(p, plan, origin)
    assert Enum.map(rows(PlanRight, p), &persisted/1) == Enum.map(rights, &persisted/1)
    assert original_clear_basis(p) == baseline

    # Both foreign callers have ordinary verified identities and the
    # declaration purpose: the owner still denies the recipient's purchase.
    foreign = verified_party()
    allow(paid.payer)
    allow(foreign)
    assert [] == rows(PlanRight, foreign)

    f = with_publisher(parties())
    locale = if origin == :self_reported, do: "en", else: "af"
    candidate = publish_questionnaire(f, source)

    %{
      same_bundle: true,
      chosen: chosen,
      paid: paid,
      assessment: assessment,
      plan: plan,
      candidate: candidate,
      locale: locale,
      source: source,
      fixture: f,
      foreign: foreign,
      missing_purchase: uuid()
    }
  end

  defp assert_pre_digital_bundle(next, baseline) do
    p = next.chosen.p
    assert original_clear_basis(p) == baseline
    assert persisted(reload(next.assessment)) == persisted(next.assessment)
    assert [] == rows(Attempt, p)
    assert [] == rows(AssessmentAvailability, p)
    assert [] == rows(AssessmentDeliveryHistory, p)
    assert_original_purchase(next)
  end

  defp assert_original_purchase(next) do
    p = next.chosen.p
    assert [purchase] = rows(Commerce.Purchase, p)
    assert purchase.id == next.paid.accepted.purchase_id
    assert purchase.id == next.chosen.original.purchase_id
    assert length(rows(PlanRight, p)) == 2
  end

  defp original_clear_basis(p) do
    credit = Ash.get!(AssessmentCreditEvidence, p.account_id, authorize?: false)
    delivery = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
    assert credit.ordinary_state == :none and is_nil(credit.credit_id)
    assert delivery.status == :none and is_nil(delivery.successful_at)
    {persisted(credit), persisted(delivery)}
  end

  defp declare_and_select(p, original, origin) do
    allow(p)
    credentials = p.credentials
    purchase = original.purchase_id

    selected = %{
      origin: origin,
      primary: :blue,
      secondary: if(origin == :book_derived, do: :green),
      operation_id: uuid()
    }

    assert {:ok, id} = Temperament.declare(credentials, purchase, selected)
    assert @denied = Temperament.selected_profile(credentials, purchase)
    selection_op = uuid()
    assert {:ok, ^id} = Temperament.select_profile(credentials, purchase, id, selection_op)

    other = %{
      origin: if(origin == :self_reported, do: :book_derived, else: :self_reported),
      primary: :red,
      secondary: :yellow,
      operation_id: uuid()
    }

    assert {:ok, unselected} = Temperament.declare(credentials, purchase, other)
    refute id == unselected
    profile = Map.take(selected, [:origin, :primary, :secondary]) |> Map.put(:id, id)
    assert {:ok, ^profile} = Temperament.selected_profile(credentials, purchase)

    declarations = rows(Declaration, p)
    assert Enum.sort(Enum.map(declarations, & &1.id)) == Enum.sort([id, unselected])

    assert Enum.all?(
             declarations,
             &(&1.purchase_id == purchase and &1.recipient_id == p.account_id)
           )

    assert [%{declaration_id: ^id, operation_id: ^selection_op, recipient_id: recipient}] =
             rows(ProfileSelection, p)

    assert recipient == p.account_id

    %{
      p: p,
      profile: profile,
      original: original,
      unselected: unselected,
      snapshot: choice_snapshot(p)
    }
  end

  defp choice_snapshot(p) do
    {Enum.map(rows(Declaration, p), &persisted/1),
     Enum.map(rows(ProfileSelection, p), &persisted/1)}
  end

  defp persisted(%module{} = row) do
    Map.take(row, Enum.map(Ash.Resource.Info.attributes(module), & &1.name))
  end

  defp assert_chosen(next) do
    %{p: p, original: original, profile: profile, snapshot: snapshot} = next.chosen
    assert choice_snapshot(p) == snapshot
    assert {:ok, ^profile} = Temperament.selected_profile(p.credentials, original.purchase_id)
    assert_selected_purchase_scope(next)
    assert persisted(reload(original)) == persisted(original)
    assert persisted(reload(next.plan)) == persisted(next.plan)
  end

  defp assert_selected_purchase_scope(%{same_bundle: true} = next) do
    %{p: p, profile: profile} = next.chosen
    assert_original_purchase(next)

    assert {:ok, ^profile} =
             Temperament.selected_profile(p.credentials, next.paid.accepted.purchase_id)
  end

  defp assert_selected_purchase_scope(next) do
    assert @denied =
             Temperament.selected_profile(
               next.chosen.p.credentials,
               next.paid.accepted.purchase_id
             )
  end

  # The original bundle is deliberately the *positive* selection source.
  # A different purchase is absent rather than another test purchase, and
  # both actual independent non-recipient actors have valid fixture purpose.
  defp assert_wrong_source(%{same_bundle: true} = next) do
    %{p: p, profile: %{id: id}, original: original, unselected: unselected} = next.chosen
    purchase = original.purchase_id
    refute purchase == next.missing_purchase
    assert @denied = Temperament.selected_profile(p.credentials, next.missing_purchase)
    assert @denied = Temperament.select_profile(p.credentials, next.missing_purchase, id, uuid())

    assert @denied =
             Temperament.select_profile(p.credentials, next.missing_purchase, unselected, uuid())

    for other <- [next.paid.payer, next.foreign] do
      assert @denied = Temperament.selected_profile(other.credentials, purchase)
      assert @denied = Temperament.select_profile(other.credentials, purchase, id, uuid())
      assert @denied = Temperament.select_profile(other.credentials, purchase, unselected, uuid())
      assert [] == rows(Declaration, other)
      assert [] == rows(ProfileSelection, other)
    end

    assert_chosen(next)
  end

  defp assert_wrong_source(next) do
    %{p: p, profile: %{id: id}, original: original, unselected: unselected} = next.chosen
    purchase = next.paid.accepted.purchase_id
    assert @denied = Temperament.select_profile(p.credentials, purchase, id, uuid())
    assert @denied = Temperament.select_profile(p.credentials, purchase, unselected, uuid())

    assert @denied =
             Temperament.selected_profile(next.paid.payer.credentials, original.purchase_id)

    assert @denied = Temperament.selected_profile(next.paid.payer.credentials, purchase)

    assert @denied =
             Temperament.select_profile(
               next.paid.payer.credentials,
               original.purchase_id,
               id,
               uuid()
             )

    assert_chosen(next)
  end

  defp publish_questionnaire(f, source) do
    subject =
      case source do
        :neutral ->
          package()

        :external ->
          {subject, _method} = external_fixture(1)
          register(subject, f.author.id)
          subject
      end

    binding = approved(f, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
    %{binding: binding, author: f.author.id, subject: subject}
  end

  defp recover_result(next) do
    {attempt, held, count} = start_and_save(next)
    {method, pin} = accept_pending(next, attempt, held, count)
    raw = recover_raw(next, attempt, held, method, pin)
    {attempt, raw}
  end

  defp start_and_save(next) do
    p = next.chosen.p
    %{binding: binding, author: author, subject: subject} = next.candidate
    locale = next.locale
    count = length(subject["scored"])

    {:ok, attempt} = start(next, subject, author)
    assert_chosen(next)
    assert attempt.binding == binding and attempt.locale == locale
    assert [initial] = rows(Attempt, p)
    assert initial.id == attempt.id and initial.state == :active
    assert initial.purchase_id == next.paid.accepted.purchase_id
    assert initial.right_id == next.assessment.id and initial.recipient_id == p.account_id
    assert is_nil(initial.claim_id)

    for n <- 1..count do
      progress = %{
        binding: binding,
        locale: locale,
        revision: n - 1,
        change: %{"q#{n}" => "o1"}
      }

      assert {:ok, %{revision: ^n}} =
               source_call(next.source, :save_progress, :save_external_progress, [
                 p.credentials,
                 attempt.id,
                 progress
               ])

      assert_chosen(next)
    end

    held = reload(next.assessment)
    assert held.state == :held_unconsumed and not is_nil(held.claim_id)
    assert is_nil(held.consumed_delivery_id)
    assert [claimed] = rows(Attempt, p)
    assert claimed.id == attempt.id and claimed.claim_id == held.claim_id
    assert claimed.purchase_id == held.purchase_id and claimed.right_id == held.id

    {attempt, held, count}
  end

  defp accept_pending(next, attempt, held, count) do
    p = next.chosen.p
    %{binding: binding, author: author, subject: subject} = next.candidate
    locale = next.locale

    submission = %{binding: binding, locale: locale, revision: count, operation_id: uuid()}

    assert {:ok,
            %{
              state: :accepted_pending,
              id: accepted_id,
              operation_id: accepted_op,
              revision: ^count,
              accepted_at: accepted_at
            }} =
             source_call(next.source, :submit_attempt, :submit_external_attempt, [
               p.credentials,
               attempt.id,
               submission
             ])

    assert accepted_id == attempt.id and accepted_op == submission.operation_id
    assert %DateTime{} = accepted_at
    assert [frozen] = rows(Attempt, p)
    assert frozen.id == attempt.id and frozen.state == :active
    assert frozen.claim_id == held.claim_id and frozen.right_id == held.id
    assert frozen.purchase_id == held.purchase_id and frozen.frozen_revision == count
    assert frozen.accepted_at == accepted_at and frozen.submission_operation_id == accepted_op

    assert {:ok, %{method: method, method_pin: pin}} =
             CandidatePackage.scoring_method(subject, author)

    assert frozen.frozen_candidate_digest == binding.digest
    assert frozen.frozen_method_id == pin.id and frozen.frozen_method_version == pin.version
    assert frozen.frozen_method_digest == pin.digest
    assert frozen.frozen_source_digest == method.locale_digests[locale]
    assert is_nil(frozen.delivery_id)
    assert persisted(reload(held)) == persisted(held)

    assert [] ==
             AssessmentResult
             |> Ash.Query.filter(attempt_id == ^attempt.id)
             |> Ash.read!(authorize?: false)

    assert [] ==
             AssessmentReport
             |> Ash.Query.filter(result.attempt_id == ^attempt.id)
             |> Ash.read!(authorize?: false)

    assert [] == rows(AssessmentAvailability, p)
    assert [] == rows(AssessmentDeliveryHistory, p)
    assert_chosen(next)

    {method, pin}
  end

  defp recover_raw(next, attempt, held, method, pin) do
    p = next.chosen.p
    binding = next.candidate.binding
    locale = next.locale

    assert {:ok, %{state: :result_prepared}} =
             source_call(next.source, :recover_submission, :recover_external_submission, [
               p.credentials,
               attempt.id
             ])

    assert_chosen(next)

    raw =
      AssessmentResult
      |> Ash.Query.filter(attempt_id == ^attempt.id)
      |> Ash.read_one!(authorize?: false)

    assert raw.locale == locale and raw.candidate_id == binding.id
    assert raw.candidate_version == binding.version and raw.candidate_digest == binding.digest
    assert raw.method_id == pin.id and raw.method_version == pin.version
    assert raw.method_digest == pin.digest and raw.source_digest == method.locale_digests[locale]
    assert [accepted] = rows(Attempt, p)
    assert accepted.id == attempt.id and accepted.claim_id == held.claim_id
    assert accepted.right_id == held.id and not is_nil(accepted.accepted_at)
    assert reload(next.assessment).claim_id == held.claim_id
    assert [] == rows(AssessmentAvailability, p)
    assert [] == rows(AssessmentDeliveryHistory, p)
    raw
  end

  defp start(%{source: :neutral} = next, _subject, author) do
    Temperament.start_attempt(next.chosen.p.credentials, %{
      purchase_id: next.paid.accepted.purchase_id,
      author_id: author,
      binding: next.candidate.binding,
      locale: next.locale,
      operation_id: uuid()
    })
  end

  defp start(%{source: :external} = next, subject, author) do
    p = next.chosen.p

    assert {:ok, %{method: method, method_pin: pin}} =
             CandidatePackage.scoring_method(subject, author)

    entry = %{
      recipient_id: p.account_id,
      purchase_id: next.assessment.purchase_id,
      payment_id: next.assessment.payment_id,
      right_id: next.assessment.id,
      author_id: author,
      binding: next.candidate.binding,
      method_pin: pin,
      locale: next.locale,
      source_digest: method.locale_digests[next.locale]
    }

    Application.put_env(:new_you, @registry, %{p.account_id => entry})
    Temperament.start_external_attempt(p.credentials, next.locale, uuid())
  end

  defp source_call(:neutral, neutral, _external, args), do: apply(Temperament, neutral, args)
  defp source_call(:external, _neutral, external, args), do: apply(Temperament, external, args)

  defp prepare_report(next, f, attempt, raw) do
    binding = next.candidate.binding

    case next.source do
      :neutral ->
        {item, reviews} = neutral_interpretation_review(f, binding)
        assert_chosen(next)
        approve_neutral_interpretation(f, item, reviews)

      :external ->
        {item, reviews} = external_interpretation_review(f, binding)
        assert_chosen(next)
        approve_external_interpretation(f, item, reviews)
    end

    assert_chosen(next)
    p = next.chosen.p

    assert {:ok, %{state: :report_prepared}} =
             source_call(next.source, :recover_report, :recover_external_report, [
               p.credentials,
               attempt.id
             ])

    report =
      AssessmentReport
      |> Ash.Query.filter(result_id == ^raw.id)
      |> Ash.read_one!(authorize?: false)

    assert report.locale == next.locale and report.result_id == raw.id
    assert_chosen(next)
    assert [] == rows(AssessmentAvailability, p)
    assert [] == rows(AssessmentDeliveryHistory, p)
    report
  end

  defp neutral_interpretation_review(f, binding) do
    package = AssessmentInterpretationPackage.neutral()
    id = uuid()
    candidate = Ash.get!(Candidate, binding.id, authorize?: false)

    assert {:ok, %{method_pin: pin}} =
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id)

    authorities =
      for scope <- [:author, :methodology, :content, :en, :af, :editorial, :publish], into: %{} do
        access =
          case scope do
            :author -> f.writer
            :publish -> f.publisher
            other -> Map.fetch!(f, other)
          end

        grant = Ash.get!(IdentityGrant, access.grant_id, authorize?: false)

        {Atom.to_string(scope),
         %{
           "actor_id" => grant.subject_account_id,
           "author_id" => grant.target_account_id,
           "grant_id" => grant.id,
           "grant_version" => grant.version,
           "scope" => Atom.to_string(scope)
         }}
      end

    fields = %{
      scope: :assessment_interpretation_initial,
      candidate_id: candidate.id,
      candidate_version: candidate.version,
      candidate_digest: candidate.digest,
      method_pin: pin,
      interpretation_id: id,
      interpretation_version: package["version"],
      interpretation_digest: AssessmentInterpretationPackage.digest(package),
      authorities: authorities,
      locale_digests: %{"en" => package["en"]["digest"], "af" => package["af"]["digest"]}
    }

    assert {:ok, item} =
             AssessmentInterpretations.create(f.writer, binding.id, package, id, proof(fields))

    reviews =
      for scope <- @review_scopes, into: %{} do
        request = uuid()

        assert {:ok, %{id: ^request}} =
                 AssessmentInterpretations.review(
                   Map.fetch!(f, scope),
                   scope,
                   item.id,
                   item.digest,
                   request
                 )

        {Atom.to_string(scope), request}
      end

    {item, reviews}
  end

  defp approve_neutral_interpretation(f, item, reviews) do
    for scope <- @review_scopes do
      assert {:ok, _} =
               AssessmentInterpretations.approve(
                 Map.fetch!(f, scope),
                 scope,
                 reviews[Atom.to_string(scope)],
                 item.digest
               )
    end

    assert {:ok, ^item} =
             AssessmentInterpretations.publish(f.publisher, item.id, item.digest, reviews)
  end

  defp deliver_and_read(next, attempt, raw, report) do
    p = next.chosen.p
    held = reload(next.assessment)
    assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
    assert [] == rows(AssessmentAvailability, p)
    assert [] == rows(AssessmentDeliveryHistory, p)
    operation = uuid()
    fields = delivery_fields(next, held, attempt, raw, report, operation)
    authority = proof(fields)

    deliver = fn ->
      source_call(next.source, :deliver_report, :deliver_external_report, [
        p.credentials,
        attempt.id,
        operation,
        authority
      ])
    end

    assert {:ok, %{state: :delivered, delivery_ref: id, successful_at: at} = receipt} = deliver.()
    assert_chosen(next)
    {consumed, availability, history} = committed_delivery(next, held, attempt, report, receipt)

    read = fn credentials ->
      source_call(next.source, :read_delivered_report, :read_external_delivered_report, [
        credentials,
        id
      ])
    end

    assert {:ok, %{report_ref: report_ref, successful_at: ^at, sections: sections}} =
             report_read = read.(p.credentials)

    assert report_ref == report.id and sections == report.sections
    assert {:error, :unavailable} = read.(next.paid.payer.credentials)
    assert_foreign_report_denied(next, read)
    assert_chosen(next)
    assert {:ok, ^receipt} = P805.independent_fixture_task(deliver) |> Task.await(15_000)
    assert {:ok, ^receipt} = deliver.()
    assert ^report_read = read.(p.credentials)
    assert_chosen(next)
    assert_wrong_source(next)
    assert persisted(reload(held)) == persisted(consumed)
    assert [same_availability] = rows(AssessmentAvailability, p)
    assert [same_history] = rows(AssessmentDeliveryHistory, p)
    assert persisted(same_availability) == persisted(availability)
    assert persisted(same_history) == persisted(history)

    assert [same_result] =
             AssessmentResult
             |> Ash.Query.filter(attempt_id == ^attempt.id)
             |> Ash.read!(authorize?: false)

    assert [same_report] =
             AssessmentReport
             |> Ash.Query.filter(result_id == ^raw.id)
             |> Ash.read!(authorize?: false)

    assert persisted(same_result) == persisted(raw)
    assert persisted(same_report) == persisted(report)
    assert_non_declaration_ids(next, [attempt.id, raw.id, report.id, id])
    assert [%{id: attempt_id, state: :delivered, delivery_id: ^id}] = rows(Attempt, p)
    assert attempt_id == attempt.id
  end

  defp assert_foreign_report_denied(%{same_bundle: true, foreign: foreign}, read) do
    assert {:error, :unavailable} = read.(foreign.credentials)
  end

  defp assert_foreign_report_denied(_, _), do: :ok

  # Genuine committed digital IDs are still not V01 declarations; this
  # does not implement or imply an approved digital-selection writer.
  defp assert_non_declaration_ids(%{same_bundle: true} = next, ids) do
    %{p: p, original: original} = next.chosen
    assert length(Enum.uniq(ids)) == 4

    for id <- ids do
      assert @denied = Temperament.select_profile(p.credentials, original.purchase_id, id, uuid())
    end

    assert_chosen(next)
  end

  defp assert_non_declaration_ids(_, _), do: :ok

  defp expected_right_count(%{same_bundle: true}), do: 2
  defp expected_right_count(_), do: 3

  defp committed_delivery(next, held, attempt, report, receipt) do
    p = next.chosen.p
    %{delivery_ref: id, successful_at: at} = receipt
    consumed = reload(held)
    assert consumed.state == :consumed
    assert consumed.id == held.id
    assert consumed.purchase_id == next.paid.accepted.purchase_id

    assert consumed.claim_id == held.claim_id
    assert consumed.consumed_delivery_id == id
    assert consumed.consumed_at == at

    assert length(rows(PlanRight, p)) == expected_right_count(next)
    [availability] = rows(AssessmentAvailability, p)
    [history] = rows(AssessmentDeliveryHistory, p)

    assert availability.id == id
    assert availability.report_id == report.id
    assert availability.attempt_id == attempt.id

    assert availability.right_id == consumed.id
    assert availability.claim_id == consumed.claim_id
    assert history.id == id
    assert history.successful_at == at
    assert history.recipient_id == p.account_id
    assert availability.recipient_id == p.account_id

    assert history.purchase_id == consumed.purchase_id
    assert history.right_id == consumed.id
    assert history.claim_id == consumed.claim_id

    {consumed, availability, history}
  end

  defp delivery_fields(next, held, attempt, raw, report, operation) do
    common = %{
      scope: :assessment_native_delivery_initial,
      retention_class: :synthetic_minimum_history,
      recipient_id: next.chosen.p.account_id,
      purchase_id: held.purchase_id,
      right_id: held.id,
      claim_id: held.claim_id,
      attempt_id: attempt.id,
      result_id: raw.id,
      report_id: report.id,
      operation_id: operation,
      source_digest: raw.source_digest,
      method_digest: raw.method_digest,
      interpretation_digest: report.interpretation_digest,
      language_digest: report.language_digest
    }

    case next.source do
      :neutral ->
        common

      :external ->
        Map.merge(common, %{
          scope: :assessment_external_native_delivery_initial,
          payment_id: held.payment_id,
          candidate_id: raw.candidate_id,
          candidate_version: raw.candidate_version,
          candidate_digest: raw.candidate_digest,
          candidate_reviews: next.candidate.binding.reviews,
          method_id: raw.method_id,
          method_version: raw.method_version,
          locale: raw.locale,
          interpretation_id: report.interpretation_id,
          language_version: report.language_version
        })
    end
  end

  defp reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)

  # Actual existing public fixture owner operations, with an already-clear
  # recipient. No second synthetic credit/history write and no raw DB grants.
  defp with_later_bundle(recipient, fun) do
    payer = verified_party()
    OfferFixtures.publish!(:bundle)
    authority = OfferFixtures.parties(payer, recipient)

    assert {:ok, accepted} =
             OfferAdmission.accept(
               authority,
               OfferFixtures.acceptance(OfferFixtures.quote!(authority, :bundle))
             )

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    transaction = OfferFixtures.large_provider_id()

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
          HostedCheckoutReceiver.success(conn, fields)

        %{method: "GET", path_info: ["transaction", "verify", ^reference]} = conn, _ ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: reference,
              id: transaction,
              amount: accepted.terms.amount_minor,
              currency: "ZAR",
              status: "success",
              provider: "paystack",
              integration: "local_fixture",
              environment: "test"
            }
          })

        conn, _ ->
          Plug.Conn.send_resp(conn, 409, "")
      end,
      fn listener, _tag ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)

        assert [payment] =
                 VerifiedPayment
                 |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                 |> Ash.read!(authorize?: false)

        assert {:ok, consequence} =
                 Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

        assert :ok = Commerce.deliver_fixture_components(consequence)
        fun.(%{accepted: accepted, payment: payment, payer: payer, recipient: recipient})
      end
    )
  end
end
