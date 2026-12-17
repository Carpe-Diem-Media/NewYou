defmodule NewYou.FP004Lab.RemedyObservationProof do
  @moduledoc """
  A read-only projection over one closed, synthetic Plan allocation.

  Tagged values stand in for evidence from a future FP-005 producer and
  Commerce. They are not real receipts, signatures, eligibility policy or
  delegated authority. No obligation is created, no entitlement is closed,
  and no settlement is attempted. Equal-priced siblings are not fungible.
  """

  @plan {:original_purchase_a, :plan_line_a, :zar, 7_000}
  @qualified {:fp005_terminal_fixture, :case_a, @plan}
  @obligation {:commerce_commit_fixture, :obligation_a, @plan}
  @settled {:commerce_settled_fixture, :obligation_a, @plan}

  def observe(@qualified, @obligation, @settled), do: {:settled, @plan}
  def observe(@qualified, @obligation, _), do: {:owed, @plan}
  def observe(_, _, _), do: :no_established_obligation
end
