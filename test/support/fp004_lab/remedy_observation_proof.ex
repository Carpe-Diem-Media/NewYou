defmodule NewYou.FP004Lab.RemedyObservationProof do
  @moduledoc """
  A read-only projection over two closed, synthetic Plan allocations.

  Tagged values stand in for evidence from a future FP-005 producer and
  Commerce. They are not real receipts, signatures, eligibility policy or
  delegated authority. No obligation is created, no entitlement is closed,
  and no settlement is attempted. Equal-priced siblings are not fungible.
  """

  @originals %{
    case_a: {:obligation_a, {:original_purchase_a, :plan_line_a, :zar, 7_000}},
    case_b: {:obligation_b, {:original_purchase_b, :plan_line_b, :zar, 8_500}}
  }

  def observe(qualified, commitment, receipt),
    do: observe_receipts(qualified, commitment, [receipt])

  def observe_receipts(
        {:fp005_terminal_fixture, case_ref, plan},
        {:commerce_commit_fixture, obligation, plan},
        receipts
      ) do
    case @originals do
      %{^case_ref => {^obligation, ^plan}} -> reconcile_evidence(plan, obligation, receipts)
      _ -> :no_established_obligation
    end
  end

  def observe_receipts(_, _, _), do: :no_established_obligation

  defp reconcile_evidence(plan, obligation, receipts) do
    settled = {:commerce_settled_fixture, obligation, plan}
    if settled_in?(receipts, settled, false), do: {:settled, plan}, else: {:owed, plan}
  end

  # Only a complete collection can corroborate settlement. Its absence does
  # not undo the independently established commitment to the original Plan.
  defp settled_in?([], _, found), do: found

  defp settled_in?([receipt | rest], expected, found),
    do: settled_in?(rest, expected, found or receipt === expected)

  defp settled_in?(_, _, _), do: false
end
