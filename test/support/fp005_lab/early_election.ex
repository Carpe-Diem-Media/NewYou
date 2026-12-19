defmodule FP005Lab.EarlyElection do
  @moduledoc """
  Synthetic value model of owner direction, pending canonical adoption.
  Inputs are fictional observations; no real right or payment is changed.
  """
  @window 336 * 60 * 60

  def new(order, allocation),
    do: %{
      order: order,
      allocation: allocation,
      election: nil,
      window: nil,
      review: nil,
      obligation: nil,
      settlement: :unobserved,
      assessment: :preserved
    }

  def observe(state, order, event, at) when is_integer(at) and at >= 0 do
    if order == state.order, do: transition(state, event, at), else: {:error, :foreign_order}
  end

  def observe(_, _, _, _), do: {:error, :invalid_evidence}

  defp transition(%{review: reason}, _, _) when not is_nil(reason), do: {:review, reason}

  defp transition(state, event, _) when event in [:disputed_evidence, :access_interrupted],
    do: {:ok, %{state | review: event}}

  defp transition(state, {:notice, kind, complete, exercisable}, at)
       when kind in [:authenticated_acknowledgement, :qualified_successful_approved_delivery] and
              complete == true and exercisable == true do
    case state.window do
      nil ->
        case state.election do
          {_, chosen_at} when chosen_at >= at + @window -> {:review, :timing_uncertain}
          _ -> {:ok, %{state | window: {at, at + @window}}}
        end

      {start, _} when at < start ->
        {:review, :timing_uncertain}

      _ ->
        {:ok, state}
    end
  end

  defp transition(state, {:notice, _, _, _}, _), do: {:ok, state}
  defp transition(state, event, _) when event in [:reminder, :staff_extension], do: {:ok, state}

  defp transition(%{election: {choice, chosen_at}} = state, {:elect, choice}, at)
       when at >= chosen_at,
       do: {:ok, state}

  defp transition(%{election: {_, chosen_at}}, {:elect, _}, at) when at < chosen_at,
    do: {:review, :timing_uncertain}

  defp transition(%{election: {_, _}}, {:elect, _}, _), do: {:error, :already_decided}

  defp transition(%{obligation: obligation}, {:elect, _}, _) when not is_nil(obligation),
    do: {:error, :expired}

  defp transition(%{window: {start, _}}, {:elect, _}, at) when at < start,
    do: {:review, :timing_uncertain}

  defp transition(%{window: {_, expiry}}, {:elect, _}, at) when at >= expiry,
    do: {:error, :expired}

  defp transition(state, {:elect, choice}, at) when choice in [:retain, :request_refund],
    do: {:ok, %{state | election: {choice, at}}}

  defp transition(%{window: {start, _}}, :prove_expiry, at) when at < start,
    do: {:review, :timing_uncertain}

  defp transition(
         %{window: {_, expiry}, election: nil, obligation: nil} = state,
         :prove_expiry,
         at
       )
       when at >= expiry,
       do:
         {:ok,
          %{state | obligation: {:refund_original_plan_allocation, state.order, state.allocation}}}

  defp transition(state, :prove_expiry, _), do: {:ok, state}

  defp transition(%{obligation: obligation} = state, {:settlement_observed, obligation}, _)
       when not is_nil(obligation), do: {:ok, %{state | settlement: :observed}}

  defp transition(_, {:settlement_observed, _}, _), do: {:error, :foreign_or_missing_obligation}
  defp transition(_, _, _), do: {:error, :invalid_evidence}
end
