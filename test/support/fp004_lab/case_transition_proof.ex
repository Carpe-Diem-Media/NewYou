defmodule NewYou.FP004Lab.CaseTransitionProof do
  @moduledoc """
  Closed, in-memory proof of bookkeeping independence. No real case states,
  grants, audit receipts, patient facts, eligibility, or clearance are modeled.
  """

  @holds [:fixture_hold_a, :fixture_hold_b]

  def fixture do
    %{
      case: :fixture_case_a,
      wave: 1,
      status: :awaiting_receipt,
      revision: 1,
      receipt: nil,
      holds: @holds
    }
  end

  def advance(
        %{case: :fixture_case_a, wave: 1, holds: @holds} = snapshot,
        {:fixture_scope_a, :fixture_recorder, :current, 1},
        {:record_receipt, :fixture_case_a, 1, operation}
      )
      when operation in [:fixture_op_a, :fixture_op_b] and map_size(snapshot) == 6 do
    case snapshot do
      %{revision: 1, status: :awaiting_receipt, receipt: nil} ->
        {:ok, %{snapshot | revision: 2, status: :receipt_recorded, receipt: operation}}

      %{revision: 2, status: :receipt_recorded, receipt: ^operation} ->
        {:ok, snapshot}

      _ ->
        {:error, :denied}
    end
  end

  def advance(_, _, _), do: {:error, :denied}
end
