defmodule NewYou.FP004Lab.StaffReviewClockProof do
  @moduledoc """
  Staff review timing for two closed, fictional cases. Integer times are UTC
  seconds. This is an in-memory witness, not a scheduler, authorization check,
  real owner receipt, durable audit trail, or customer election implementation.
  """

  @staff_window 14 * 86_400
  @sources %{
    case_a: {20, 30},
    case_b: {50, 40}
  }
  @orders %{
    case_a: {:fixture_order, :plan_component_one, :notice_v1},
    case_b: {:fixture_order_b, :plan_component_two, :notice_v1}
  }
  @leads %{case_a: :fixture_lead_a, case_b: :fixture_lead_b}

  def open({:fixture_commerce_paid, ref, payment}, {:fixture_onboarding_complete, ref, intake}) do
    case @sources do
      %{^ref => {^payment, ^intake}} ->
        start = max(payment, intake)
        due = start + @staff_window
        {:ok, %{case_ref: ref, started_at: start, original_due: due, staff_due: due, history: []}}

      _ ->
        {:error, :unavailable}
    end
  end

  def open(_, _), do: {:error, :unavailable}

  def extend(
        %{case_ref: ref, staff_due: previous, history: history} = staff,
        actor,
        previous,
        next,
        :fixture_capacity
      )
      when is_integer(next) and next > previous and is_list(history) do
    case @leads do
      %{^ref => ^actor} ->
        event = {actor, previous, next, :fixture_capacity}
        {:ok, %{staff | staff_due: next, history: history ++ [event]}}

      _ ->
        {:error, :unavailable}
    end
  end

  def extend(_, _, _, _, _), do: {:error, :unavailable}

  # Join only a recorded extension for this closed case and order. Replay the
  # staff history against its fixture source rather than trusting a loose tag.
  def extension_for(%{case_ref: ref, history: [_ | _] = history} = staff, order) do
    with %{^ref => ^order} <- @orders,
         %{^ref => {paid, onboarded}} <- @sources,
         {:ok, initial} <-
           open(
             {:fixture_commerce_paid, ref, paid},
             {:fixture_onboarding_complete, ref, onboarded}
           ),
         {:ok, ^staff, entry} <- replay_extensions(initial, history, nil) do
      {:ok, {order, ref, entry}}
    else
      _ -> {:error, :unavailable}
    end
  end

  def extension_for(_, _), do: {:error, :unavailable}

  defp replay_extensions(staff, [], entry), do: {:ok, staff, entry}

  defp replay_extensions(staff, [{actor, previous, next, reason} = entry | rest], _) do
    with {:ok, updated} <- extend(staff, actor, previous, next, reason) do
      replay_extensions(updated, rest, entry)
    end
  end

  defp replay_extensions(_, _, _), do: {:error, :unavailable}
end
