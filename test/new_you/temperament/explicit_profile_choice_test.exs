defmodule NewYou.Temperament.ExplicitProfileChoiceTest do
  use ExUnit.Case, async: false

  alias NewYou.Temperament
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Content.{AssessmentInterpretationPackage, AssessmentInterpretations}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805

  alias NewYou.Temperament.{
    AssessmentAvailability,
    AssessmentDeliveryHistory,
    AssessmentReport,
    AssessmentResult,
    Attempt,
    Candidate,
    CandidatePackage,
    CurrentProfileSelection,
    Declaration,
    ProfileChoiceBinding,
    ProfileSelection
  }

  import NewYou.CandidateFixtures, only: [approved: 2, package: 0, parties: 0, with_publisher: 1]
  import NewYou.Proof.DeclarationFixtures, only: [allow: 1, rows: 2, contend_at_commit: 3]
  import NewYou.Commerce.OfferFixtures, only: [proof: 1, uuid: 0, verified_party: 0]

  require Ash.Query

  @denied {:error, :profile_unavailable}
  @review_scopes [:methodology, :content, :en, :af, :editorial]
  @checkpoint [:new_you, :temperament, :profile_choice, :checkpoint]

  for origin <- [:self_reported, :book_derived], choice <- [:digital, :keep] do
    test "WELL-641 #{origin} explicit #{choice}, immutable history and source-specific erasure" do
      delivered(unquote(origin), fn c ->
        input = request(c, unquote(choice))
        assert @denied == confirm(c, %{input | incumbent_ref: input.incumbent_ref + 1})
        assert @denied == confirm(c, Map.put(input, :score, 99))
        assert @denied == confirm(c, %{input | operation_id: c.legacy_op})

        assert @denied ==
                 Temperament.confirm_profile_choice(
                   c.payer.credentials,
                   c.purchase,
                   c.delivery,
                   input
                 )

        assert @denied ==
                 Temperament.confirm_profile_choice(
                   verified_party().credentials,
                   c.purchase,
                   c.delivery,
                   input
                 )

        assert @denied ==
                 Temperament.confirm_profile_choice(
                   c.party.credentials,
                   c.purchase,
                   c.raw.id,
                   input
                 )

        assert {:ok, result} = confirm(c, input)
        assert {:ok, ^result} = confirm(c, input)
        assert {:ok, ^result} = offer(c)
        assert result.selection_ref > c.incumbent
        assert ledger(c) |> length() == 2
        assert [binding] = bindings(c)

        assert binding.selection_id == result.selection_ref and
                 binding.incumbent_id == c.incumbent

        assert binding.offer_id == c.delivery
        assert pointer(c).selection_id == result.selection_ref
        assert c.declarations == declarations(c)
        assert c.facts == delivery_facts(c)
        assert_selected_kind(unquote(choice), c, result)

        # Legacy A historical ACK never moves pointer, nor can a tagged new
        # keep operation be acknowledged through the legacy declaration API.
        assert {:ok, id} =
                 Temperament.select_profile(
                   c.party.credentials,
                   c.purchase,
                   c.declaration,
                   c.legacy_op
                 )

        assert id == c.declaration

        assert @denied ==
                 Temperament.select_profile(
                   c.party.credentials,
                   c.purchase,
                   c.declaration,
                   input.operation_id
                 )

        assert pointer(c).selection_id == result.selection_ref
        assert {:ok, ^result} = offer(c)
        assert @denied == confirm(c, %{input | choice: other_choice(unquote(choice))})

        assert :ok ==
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: c.party.account_id})
                 )

        assert [] == bindings(c) and [] == rows(AssessmentAvailability, c.party)
        assert @denied == confirm(c, input)
        assert @denied == offer(c)
        assert c.declarations == declarations(c)
        assert_erased_choice(unquote(choice), c, result.selection_ref, input.operation_id)
        assert [history] = rows(AssessmentDeliveryHistory, c.party)
        assert history.id == c.delivery
      end)
    end
  end

  defp assert_selected_kind(:digital, c, result) do
    assert result == %{
             selection_ref: result.selection_ref,
             source: :digital,
             delivery_ref: c.delivery
           }

    assert @denied == Temperament.selected_profile(c.party.credentials, c.purchase)
    assert @denied == Temperament.declaration_journey(c.party.credentials, c.purchase)
  end

  defp assert_selected_kind(:keep, c, result) do
    assert result.source == :declared and result.declaration.id == c.declaration
    refute Map.has_key?(result, :recommendation)
    assert {:ok, %{id: id}} = Temperament.selected_profile(c.party.credentials, c.purchase)
    assert id == c.declaration

    for choice <- [:digital, :keep] do
      assert @denied ==
               confirm(c, %{
                 incumbent_ref: result.selection_ref,
                 choice: choice,
                 operation_id: uuid()
               })
    end

    assert pointer(c).selection_id == result.selection_ref and length(ledger(c)) == 2
  end

  defp assert_erased_choice(:digital, c, _, _) do
    assert is_nil(pointer(c))
    assert [%{id: id}] = ledger(c)
    assert id == c.incumbent
    assert @denied == Temperament.selected_profile(c.party.credentials, c.purchase)
  end

  defp assert_erased_choice(:keep, c, id, operation) do
    assert @denied ==
             Temperament.select_profile(c.party.credentials, c.purchase, c.declaration, operation)

    assert pointer(c).selection_id == id
    assert length(ledger(c)) == 2
    assert {:ok, %{id: declared}} = Temperament.selected_profile(c.party.credentials, c.purchase)
    assert declared == c.declaration
  end

  defp other_choice(:keep), do: :digital
  defp other_choice(:digital), do: :keep

  for first <- [:digital, :keep] do
    test "WELL-641 actual independent concurrent #{first} versus other deliberate choice" do
      delivered(:self_reported, fn c ->
        first = request(c, unquote(first))
        second = request(c, other_choice(unquote(first)))
        holder = fn barrier -> at_checkpoint(barrier, fn -> confirm(c, first) end) end

        assert {{:ok, winner}, @denied} =
                 contend_at_commit(holder, fn -> confirm(c, second) end, fn ->
                   assert pointer(c).selection_id == c.incumbent
                   assert length(ledger(c)) == 1
                 end)

        assert pointer(c).selection_id == winner.selection_ref
        assert {:ok, ^winner} = confirm(c, first)
        assert @denied == confirm(c, second)
        assert length(ledger(c)) == 2 and length(bindings(c)) == 1
        assert c.facts == delivery_facts(c)

        # A later deliberate declaration supersedes both new and old history;
        # replays of the explicit digital/keep confirmation deny, no resurrection.
        assert {:ok, id} =
                 Temperament.select_profile(
                   c.party.credentials,
                   c.purchase,
                   c.declaration,
                   uuid()
                 )

        assert id == c.declaration
        assert pointer(c).selection_id > winner.selection_ref
        assert @denied == confirm(c, first)
        assert length(ledger(c)) == 3
      end)
    end
  end

  test "WELL-641 new public choice rejects enclosing transactions and no unlocked writer exists" do
    delivered(:self_reported, fn c ->
      input = request(c, :digital)
      refute function_exported?(NewYou.Temperament.Declarations, :confirm_choice_locked, 4)
      refute function_exported?(NewYou.Temperament.Declarations, :choice_offer_locked, 3)

      assert {:error, :unavailable} ==
               NewYou.Temperament.Attempts.profile_choice_authority_locked(
                 c.party.credentials,
                 c.purchase,
                 c.delivery
               )

      assert {:ok, :checked} =
               Ash.transact(Declaration, fn ->
                 assert @denied == confirm(c, input)
                 assert @denied == offer(c)

                 assert {:error, :unavailable} ==
                          NewYou.Temperament.Attempts.profile_choice_authority_locked(
                            c.payer.credentials,
                            c.purchase,
                            c.delivery
                          )

                 :checked
               end)

      assert pointer(c).selection_id == c.incumbent and length(ledger(c)) == 1
      assert [] == bindings(c)
      assert c.facts == delivery_facts(c)
    end)
  end

  test "WELL-641 declaration-purpose erasure destroys incumbent binding, never revives previous declaration" do
    delivered(:book_derived, fn c ->
      input = request(c, :digital)
      assert {:ok, result} = confirm(c, input)

      assert :ok ==
               SyntheticSuppression.withdraw_declarations(
                 proof(%{scope: :withdraw_declarations, subject_id: c.party.account_id})
               )

      assert [] == declarations(c) and [] == bindings(c)
      assert [%{choice_kind: :digital, id: selected}] = ledger(c)
      assert selected == result.selection_ref and pointer(c).selection_id == selected
      assert c.facts == delivery_facts(c)
      assert @denied == offer(c)
      assert @denied == confirm(c, input)
      assert @denied == Temperament.selected_profile(c.party.credentials, c.purchase)

      assert :ok ==
               SyntheticSuppression.suppress(
                 proof(%{scope: :completed_deletion, subject_id: c.party.account_id})
               )

      assert [] == ledger(c) and is_nil(pointer(c))
    end)
  end

  test "WELL-641 current original correction fence denies offer and confirmation, without changing history" do
    delivered(:book_derived, fn c ->
      input = request(c, :digital)
      {payment, receipt} = local_fixture_dispute(c)
      assert receipt.state == :pending
      assert_correction_denies(c, input, payment.id)

      assert :ok == NewYou.Commerce.apply_fixture_dispute_receipt(receipt.id)
      assert_local_contested(receipt, payment)
      assert_correction_denies(c, input, payment.id)
    end)
  end

  defp local_fixture_dispute(c) do
    payment_id = Enum.find(rows(PlanRight, c.party), &(&1.component == :assessment)).payment_id
    payment = Ash.get!(NewYou.Commerce.VerifiedPayment, payment_id, authorize?: false)

    source =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
        authorize?: false
      )

    purchase = Ash.get!(NewYou.Commerce.Purchase, c.purchase, authorize?: false)

    assert {:ok, %{product: :bundle, amount_minor: amount}} =
             NewYou.Commerce.OfferAdmission.accepted_terms(purchase)

    assert payment.purchase_id == c.purchase and is_nil(payment.provider_receipt_id)

    data = %{
      "scope" => "newyou_dispute_fixture",
      "reference" => source.reference,
      "transaction" => payment.fixture_transaction_id,
      "id" => NewYou.Commerce.OfferFixtures.large_provider_id(),
      "amount" => amount,
      "currency" => "ZAR",
      "revision" => 1,
      "outcome" => "contested"
    }

    assert {:ok, observation} = NewYou.Commerce.FixtureDisputeEvidence.normalize_discovery(data)

    assert {:ok, receipt} =
             NewYou.Commerce.FixtureDisputeEvidence.record_discovery(
               :crypto.hash(:sha256, Jason.encode!(data)),
               observation
             )

    assert receipt.payment_id == payment.id and receipt.amount_minor == amount
    {payment, receipt}
  end

  defp assert_local_contested(receipt, payment) do
    assert %{state: :applied} =
             Ash.get!(NewYou.Commerce.FixtureDisputeReceipt, receipt.id, authorize?: false)

    assert {:ok,
            %{state: :contested, allocation: :unallocated, payment_id: id, amount_minor: amount}} =
             NewYou.Commerce.FixtureDisputes.read_identity(receipt.dispute_id)

    assert id == payment.id and amount == receipt.amount_minor
    # A full bundle dispute is unallocated, not a qualified Plan-only suspension.
    assert {:ok, :available} = NewYou.Commerce.FixtureDisputes.right_effect(payment.id, :plan)
  end

  defp assert_correction_denies(c, input, payment_id) do
    assert {:ok, {:ok, false}} =
             Ash.transact(NewYou.Commerce.Purchase, fn ->
               assert {:ok, _} = NewYou.Commerce.FixtureCorrectionSource.lock_purchase(c.purchase)
               NewYou.Commerce.FixtureDisputes.refund_clear?(payment_id)
             end)

    assert @denied == offer(c)
    assert @denied == confirm(c, input)
    assert pointer(c).selection_id == c.incumbent
    assert length(ledger(c)) == 1 and [] == bindings(c)
    assert c.facts == delivery_facts(c)
  end

  test "WELL-641 actual source withdrawal suppresses current digital without selecting legacy history" do
    delivered(:self_reported, fn c ->
      input = request(c, :digital)
      assert {:ok, result} = confirm(c, input)

      assert {:ok, :withdrawn} =
               Temperament.withdraw_candidate(c.fixture.publisher, c.questionnaire)

      assert @denied == offer(c)
      assert @denied == confirm(c, input)
      assert @denied == Temperament.selected_profile(c.party.credentials, c.purchase)
      assert pointer(c).selection_id == result.selection_ref
      assert c.facts == delivery_facts(c)
    end)
  end

  test "WELL-641 withdrawal, exact interpretation and no alternate authority" do
    delivered(:book_derived, fn c ->
      input = request(c, :digital)
      assert {:ok, result} = confirm(c, input)

      assert {:ok, :withdrawn} ==
               AssessmentInterpretations.withdraw(
                 c.fixture.publisher,
                 c.interpretation.id,
                 c.interpretation.digest
               )

      assert @denied == confirm(c, input)
      assert @denied == offer(c)
      assert @denied == Temperament.selected_profile(c.party.credentials, c.purchase)
      assert pointer(c).selection_id == result.selection_ref
      assert c.facts == delivery_facts(c)

      assert :ok ==
               SyntheticSuppression.suppress(
                 proof(%{scope: :completed_deletion, subject_id: c.party.account_id})
               )

      assert is_nil(pointer(c))
      assert [] == ledger(c) and [] == bindings(c)
      assert @denied == offer(c)
    end)
  end

  test "WELL-641 failed latest binding insert rolls back choice and pointer together" do
    delivered(:self_reported, fn c ->
      input = request(c, :digital)

      P805.with_rejected_insert("temperament_profile_choice_bindings", fn reached ->
        assert @denied == confirm(c, input)
        assert reached.()
      end)

      assert pointer(c).selection_id == c.incumbent
      assert length(ledger(c)) == 1 and [] == bindings(c)
      assert c.facts == delivery_facts(c)
      assert {:ok, result} = confirm(c, input)
      assert pointer(c).selection_id == result.selection_ref
      assert {:ok, ^result} = confirm(c, input)
    end)
  end

  @tag timeout: 300_000
  test "WELL-641 physical precommit choice rollback and fresh first deliberate recovery" do
    delivered(:self_reported, fn c ->
      input = request(c, :digital)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               physical(c, input, "before")

      assert pointer(c).selection_id == c.incumbent
      assert length(ledger(c)) == 1 and [] == bindings(c)
      assert c.facts == delivery_facts(c)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               physical(c, input, "recover")

      [_, row] = ledger(c)
      assert pointer(c).selection_id == row.id

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               physical(c, input, "retry", row.id)

      assert length(ledger(c)) == 2 and length(bindings(c)) == 1
      assert c.facts == delivery_facts(c)
    end)
  end

  @tag timeout: 420_000
  test "WELL-641 actual committed lost ACK retains one exact selection and current fresh deny" do
    delivered(:book_derived, fn c ->
      input = request(c, :keep)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               physical(c, input, "after")

      [_, row] = ledger(c)
      original = ledger(c)
      receipt = bindings(c)
      assert pointer(c).selection_id == row.id

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               physical(c, input, "retry", row.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               physical(%{c | party: verified_party()}, input, "denied", row.id)

      assert original == ledger(c) and receipt == bindings(c)
      assert c.facts == delivery_facts(c)

      assert :ok ==
               SyntheticSuppression.withdraw_attempts(
                 proof(%{scope: :withdraw_attempts, subject_id: c.party.account_id})
               )

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               physical(c, input, "denied", row.id)

      assert original == ledger(c) and [] == bindings(c)
      assert pointer(c).selection_id == row.id
    end)
  end

  defp physical(c, input, cut, selected \\ nil) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well641_profile_choice_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        purchase: c.purchase,
        delivery: c.delivery,
        input: input,
        cut: cut,
        selected: selected,
        credentials: c.party.credentials,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    assert byte_size(payload) < 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp at_checkpoint(barrier, operation) do
    owner = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        @checkpoint,
        fn _, _, %{stage: :before_current_recheck}, _ ->
          if self() == owner, do: barrier.()
        end,
        nil
      )

    try do
      operation.()
    after
      :telemetry.detach(handler)
    end
  end

  defp request(c, kind), do: %{incumbent_ref: c.incumbent, choice: kind, operation_id: uuid()}
  defp offer(c), do: Temperament.profile_choice(c.party.credentials, c.purchase, c.delivery)

  defp confirm(c, input),
    do: Temperament.confirm_profile_choice(c.party.credentials, c.purchase, c.delivery, input)

  defp pointer(c),
    do: Ash.get!(CurrentProfileSelection, c.party.account_id, authorize?: false, error?: false)

  defp ledger(c), do: rows(ProfileSelection, c.party)

  defp bindings(c),
    do:
      ProfileChoiceBinding
      |> Ash.Query.filter(recipient_id == ^c.party.account_id)
      |> Ash.read!(authorize?: false)

  defp declarations(c), do: rows(Declaration, c.party)

  defp delivery_facts(c),
    do: {
      rows(PlanRight, c.party),
      rows(AssessmentAvailability, c.party),
      rows(AssessmentDeliveryHistory, c.party),
      rows(Attempt, c.party),
      Ash.get!(AssessmentResult, c.raw.id, authorize?: false),
      Ash.get!(AssessmentReport, c.report.id, authorize?: false)
    }

  @doc false
  # Invoked only by the standalone disposable populated migration proof.
  # A real committed keep event is the stronger guard witness: its declaration
  # is non-null and all current pointers still match latest, so the downgrade
  # must refuse actual retained tagged choice/binding, not missing head or DDL.
  def prove_tagged_down_refusal(attempt_down, expected_versions) do
    delivered(:self_reported, fn c ->
      input = request(c, :keep)
      assert {:ok, result} = confirm(c, input)

      assert [%{id: incumbent, choice_kind: :legacy}, %{id: selected, choice_kind: :keep}] =
               ledger(c)

      assert incumbent == c.incumbent and selected == result.selection_ref

      assert [%{selection_id: ^selected, incumbent_id: ^incumbent, offer_id: delivery}] =
               bindings(c)

      assert delivery == c.delivery
      assert pointer(c).selection_id == selected
      assert c.facts == delivery_facts(c)
      assert_current_heads_match_latest()

      assert 1 ==
               P805.scalar(
                 "SELECT count(*) FROM temperament_profile_selections WHERE choice_kind <> 'legacy'"
               )

      assert 1 == P805.scalar("SELECT count(*) FROM temperament_profile_choice_bindings")
      retained = tagged_down_state(c)
      assert expected_versions == elem(retained, 0)

      # Actual Ecto migrator down call supplied by the standalone proof, with
      # exact check-violation diagnostic. No fake terminal or raw tag authority.
      assert true == attempt_down.()
      assert retained == tagged_down_state(c)
      assert_current_heads_match_latest()
      assert {:ok, ^result} = confirm(c, input)
      assert retained == tagged_down_state(c)
      :ok
    end)
  end

  defp assert_current_heads_match_latest do
    assert P805.scalar("""
           SELECT NOT EXISTS (
             SELECT 1 FROM (
               SELECT recipient_id,max(id) AS id FROM temperament_profile_selections GROUP BY recipient_id
             ) l FULL OUTER JOIN temperament_current_profile_selections p ON p.recipient_id=l.recipient_id
             WHERE l.id IS DISTINCT FROM p.selection_id
           )
           """)
  end

  defp tagged_down_state(c) do
    versions =
      NewYou.Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
      |> List.flatten()

    {versions, ledger(c), pointer(c), bindings(c), declarations(c), delivery_facts(c)}
  end

  defp delivered(origin, run) do
    P805.with_credential_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        c = prepare_declared(paid, origin)
        c |> prepare_delivered() |> run.()
      end)
    end)
  end

  defp prepare_declared(paid, origin) do
    p = paid.recipient
    purchase = paid.accepted.purchase_id
    allow(p)
    allow(paid.payer)

    assert :ok ==
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )

    assert {:ok, id} =
             Temperament.declare(p.credentials, purchase, %{
               origin: origin,
               primary: :blue,
               operation_id: uuid()
             })

    op = uuid()
    assert {:ok, ^id} = Temperament.select_profile(p.credentials, purchase, id, op)
    assert [%{id: selected}] = rows(ProfileSelection, p)
    assert [%{id: ^id} = declaration] = rows(Declaration, p)
    assert @denied == Temperament.profile_choice(p.credentials, purchase, uuid())
    assert length(rows(PlanRight, p)) == 2

    %{
      party: p,
      payer: paid.payer,
      purchase: purchase,
      declaration: id,
      declarations: [declaration],
      incumbent: selected,
      legacy_op: op,
      locale: if(origin == :self_reported, do: "en", else: "af")
    }
  end

  defp prepare_delivered(c) do
    f = with_publisher(parties())
    subject = package()
    binding = approved(f, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
    p = c.party

    assert {:ok, a} =
             Temperament.start_attempt(p.credentials, %{
               purchase_id: c.purchase,
               author_id: f.author.id,
               binding: binding,
               locale: c.locale,
               operation_id: uuid()
             })

    assert {:ok, %{revision: 1}} =
             Temperament.save_progress(p.credentials, a.id, %{
               binding: binding,
               locale: c.locale,
               revision: 0,
               change: %{"q1" => "o1"}
             })

    assert {:ok, %{state: :accepted_pending}} =
             Temperament.submit_attempt(p.credentials, a.id, %{
               binding: binding,
               locale: c.locale,
               revision: 1,
               operation_id: uuid()
             })

    assert {:ok, %{state: :result_prepared}} = Temperament.recover_submission(p.credentials, a.id)

    raw =
      AssessmentResult
      |> Ash.Query.filter(attempt_id == ^a.id)
      |> Ash.read_one!(authorize?: false)

    assert @denied == Temperament.profile_choice(p.credentials, c.purchase, raw.id)
    {item, reviews} = neutral_interpretation_review(f, binding)
    approve_neutral_interpretation(f, item, reviews)
    assert {:ok, %{state: :report_prepared}} = Temperament.recover_report(p.credentials, a.id)

    report =
      AssessmentReport
      |> Ash.Query.filter(result_id == ^raw.id)
      |> Ash.read_one!(authorize?: false)

    assert @denied == Temperament.profile_choice(p.credentials, c.purchase, report.id)
    assert [] == rows(AssessmentAvailability, p)
    assert_unchanged_incumbent(c)
    right = Enum.find(rows(PlanRight, p), &(&1.component == :assessment))
    operation = uuid()

    authority =
      proof(%{
        scope: :assessment_native_delivery_initial,
        retention_class: :synthetic_minimum_history,
        recipient_id: p.account_id,
        purchase_id: c.purchase,
        right_id: right.id,
        claim_id: right.claim_id,
        attempt_id: a.id,
        result_id: raw.id,
        report_id: report.id,
        operation_id: operation,
        source_digest: raw.source_digest,
        method_digest: raw.method_digest,
        interpretation_digest: report.interpretation_digest,
        language_digest: report.language_digest
      })

    assert {:ok, %{state: :delivered, delivery_ref: delivery}} =
             Temperament.deliver_report(p.credentials, a.id, operation, authority)

    assert_unchanged_incumbent(c)

    c =
      Map.merge(c, %{
        raw: raw,
        report: report,
        fixture: f,
        interpretation: item,
        questionnaire: binding,
        delivery: delivery
      })

    assert {:ok,
            %{
              selection_ref: chosen,
              source: :declared,
              recommendation: :digital_recorded_provenance
            }} = offer(c)

    assert chosen == c.incumbent
    Map.put(c, :facts, delivery_facts(c))
  end

  defp assert_unchanged_incumbent(c) do
    assert [%{id: incumbent}] = ledger(c)
    assert incumbent == c.incumbent and pointer(c).selection_id == incumbent
    assert {:ok, %{id: selected}} = Temperament.selected_profile(c.party.credentials, c.purchase)
    assert selected == c.declaration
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
end
