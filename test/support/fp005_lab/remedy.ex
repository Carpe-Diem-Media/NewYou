defmodule FP005Lab.Remedy do
  @moduledoc """
  Synthetic consumer of the FP-004 gift choice and remedy observations.

  Choice is intent only. Settlement requires separate terminal qualification,
  Commerce commitment and receipt observations. This value-only lab does not
  fulfil a Plan, establish an obligation, pay a refund or alter any right.
  """

  alias NewYou.FP004Lab.GiftChoiceProof, as: Gift
  alias NewYou.FP004Lab.RemedyObservationProof, as: Observation

  def new, do: %{choice: Gift.new(), outcome: :undecided, plan_fulfilled: false}

  def event(state, order, actor, event, at) do
    case Gift.observe(state.choice, order, actor, event, at) do
      {:ok, choice} -> {:ok, %{state | choice: choice, outcome: outcome(choice)}}
      other -> other
    end
  end

  defdelegate settlement(qualification, commitment, receipts),
    to: Observation,
    as: :observe_receipts

  defp outcome({:intent_only, :keep, _, _, _}), do: :retain_intent_pending_owner
  defp outcome({:intent_only, :request_refund, _, _, _}), do: :refund_intent_pending_commerce
  defp outcome({:intent_review, _, _}), do: :review_required
  defp outcome({:needs_review, _, _, _}), do: :review_required
  defp outcome(_), do: :undecided
end
