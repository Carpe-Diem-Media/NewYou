if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.RemedyObservationProofTest do
    use ExUnit.Case, async: true
    alias NewYou.FP004Lab.RemedyObservationProof, as: Proof

    @plan {:original_purchase_a, :plan_line_a, :zar, 7_000}
    @assessment {:original_purchase_a, :assessment_line_a, :zar, 7_000}
    @qualifies {:fp005_terminal_fixture, :case_a, @plan}
    @owed {:commerce_commit_fixture, :obligation_a, @plan}
    @paid {:commerce_settled_fixture, :obligation_a, @plan}

    test "neither a health status nor a provisional result establishes an obligation" do
      for input <- [
            nil,
            :general_wellness_only,
            :professional_review_required,
            :technical_timeout
          ] do
        assert Proof.observe(input, @owed, @paid) == :no_established_obligation
      end
    end

    test "a terminal fixture is not a Commerce commitment" do
      for receipt <- [
            nil,
            :refund_requested,
            {:commerce_commit_fixture, :obligation_a, @assessment}
          ] do
        assert Proof.observe(@qualifies, receipt, @paid) == :no_established_obligation
      end
    end

    test "confirmed obligation does not imply confirmed settlement" do
      for receipt <- [
            nil,
            :provider_accepted,
            :provider_timeout,
            {:commerce_settled_fixture, :other_obligation, @plan},
            {:commerce_settled_fixture, :obligation_a, @assessment}
          ] do
        assert Proof.observe(@qualifies, @owed, receipt) == {:owed, @plan}
      end
    end

    test "exact confirmed settlement reports only the original Plan component on replay" do
      assert Proof.observe(@qualifies, @owed, @paid) == {:settled, @plan}
      assert Proof.observe(@qualifies, @owed, @paid) == {:settled, @plan}
    end

    test "a sibling with the same price or a changed amount cannot replace the Plan allocation" do
      for line <- [
            @assessment,
            {:original_purchase_a, :plan_line_a, :zar, 20_000},
            {:other_purchase, :plan_line_a, :zar, 7_000}
          ] do
        assert Proof.observe(
                 {:fp005_terminal_fixture, :case_a, line},
                 {:commerce_commit_fixture, :obligation_a, line},
                 {:commerce_settled_fixture, :obligation_a, line}
               ) == :no_established_obligation
      end
    end
  end
end
