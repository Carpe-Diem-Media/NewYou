if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.OutcomeReviewRoutingProofTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.{CaseTransitionProof, OutcomeReviewRoutingProof}

    @case :fixture_case_a
    @dietitian {:fixture_dietitian, @case, :current}
    @approver {:fixture_clinical_approver, @case, :current}

    test "a still-uncertain referral remains open for the clinical approver to resolve" do
      {:ok, referred} = OutcomeReviewRoutingProof.route(%{}, @dietitian, {@case, 1}, :uncertain)

      assert {:ok, ^referred} =
               OutcomeReviewRoutingProof.route(referred, @approver, {@case, 2}, :uncertain)

      assert {:ok, reviewed} =
               OutcomeReviewRoutingProof.route(
                 referred,
                 @approver,
                 {@case, 2},
                 {:classified, :insufficient_information}
               )

      assert {:error, :unavailable} =
               OutcomeReviewRoutingProof.route(reviewed, @approver, {@case, 2}, :uncertain)
    end

    test "either scoped reviewer may record any of the four preclassified outcomes" do
      for reviewer <- [@dietitian, @approver],
          outcome <- [
            :eligible_automated,
            :general_wellness_only,
            :professional_review_required,
            :insufficient_information
          ] do
        assert {:ok, ledger} =
                 OutcomeReviewRoutingProof.route(
                   %{},
                   reviewer,
                   {@case, 1},
                   {:classified, outcome}
                 )

        assert ledger == %{{@case, 1} => {:recorded, outcome, elem(reviewer, 0)}}
      end
    end

    test "uncertainty refers the case and is never a fifth outcome or a grant" do
      assert {:ok, referred} =
               OutcomeReviewRoutingProof.route(%{}, @dietitian, {@case, 1}, :uncertain)

      assert referred == %{{@case, 1} => {:referred, :fixture_clinical_approver}}

      assert {:ok, ^referred} =
               OutcomeReviewRoutingProof.route(referred, @dietitian, {@case, 1}, :uncertain)

      assert {:error, :unavailable} =
               OutcomeReviewRoutingProof.route(
                 referred,
                 @dietitian,
                 {@case, 2},
                 {:classified, :eligible_automated}
               )

      assert {:ok, reviewed} =
               OutcomeReviewRoutingProof.route(
                 referred,
                 @approver,
                 {@case, 2},
                 {:classified, :insufficient_information}
               )

      assert Map.fetch!(reviewed, {@case, 1}) == Map.fetch!(referred, {@case, 1})

      assert reviewed[{@case, 2}] ==
               {:recorded, :insufficient_information, :fixture_clinical_approver}
    end

    test "an exact replay is harmless; a conflicting record cannot rewrite an earlier decision" do
      event = {:classified, :general_wellness_only}
      {:ok, ledger} = OutcomeReviewRoutingProof.route(%{}, @approver, {@case, 1}, event)

      assert {:ok, ^ledger} =
               OutcomeReviewRoutingProof.route(ledger, @approver, {@case, 1}, event)

      for change <- [:uncertain, {:classified, :eligible_automated}, {:classified, :unknown}] do
        assert {:error, :unavailable} =
                 OutcomeReviewRoutingProof.route(ledger, @approver, {@case, 1}, change)
      end
    end

    test "a staff title, stale scope, another case or prior bookkeeping cannot authorize a decision" do
      original = CaseTransitionProof.fixture()

      {:ok, bookkeeping} =
        CaseTransitionProof.advance(
          original,
          {:fixture_scope_a, :fixture_recorder, :current, 1},
          {:record_receipt, @case, 1, :fixture_op_a}
        )

      for actor <- [
            bookkeeping,
            :fixture_dietitian,
            {:fixture_admin, @case, :current},
            {:fixture_dietitian, @case, :expired},
            {:fixture_clinical_approver, :other_case, :current}
          ] do
        assert {:error, :unavailable} =
                 OutcomeReviewRoutingProof.route(
                   %{},
                   actor,
                   {@case, 1},
                   {:classified, :eligible_automated}
                 )
      end

      for binding <- [{:other_case, 1}, {@case, 2}, {@case, :unknown}] do
        assert {:error, :unavailable} =
                 OutcomeReviewRoutingProof.route(%{}, @dietitian, binding, :uncertain)
      end

      for invalid <- [true, false, :uncertain_outcome, :refunded, :paid_plan_ready] do
        assert {:error, :unavailable} =
                 OutcomeReviewRoutingProof.route(
                   %{},
                   @approver,
                   {@case, 1},
                   {:classified, invalid}
                 )
      end
    end
  end
end
