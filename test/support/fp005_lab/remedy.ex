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

  @doc """
  Serializes observations against one test-owned election. The fixture supplies
  recording times. A caller cannot submit a stale copy of the election here.
  This models ordering only, with no durable Entitlements or Commerce writes.
  """
  def record(election, order, actor, observation, recorded_at) do
    Agent.get_and_update(election, fn state ->
      case event(state, order, actor, observation, recorded_at) do
        {:ok, next} = result -> {result, next}
        rejected -> {rejected, state}
      end
    end)
  end

  def event(state, order, actor, event, at) do
    case Gift.observe(state.choice, order, actor, event, at) do
      {:ok, choice} ->
        observed(state, choice)

      {:review, reason}
      when reason in [:deadline_boundary, :commerce_closeout_evidence_required] ->
        {:open, origin, deadline} = state.choice

        observed(state, {:expired, origin, deadline})

      other ->
        other
    end
  end

  defdelegate settlement(qualification, commitment, receipts),
    to: Observation,
    as: :observe_receipts

  defp observed(state, choice), do: {:ok, %{state | choice: choice, outcome: outcome(choice)}}

  defp outcome({:expired, _, _}), do: :commerce_closeout_evidence_required
  defp outcome({:intent_only, :keep, _, _, _}), do: :retain_intent_pending_owner
  defp outcome({:intent_only, :request_refund, _, _, _}), do: :refund_intent_pending_commerce
  defp outcome({:intent_review, _, _}), do: :review_required
  defp outcome({:needs_review, _, _, _}), do: :review_required
  defp outcome(_), do: :undecided
end
