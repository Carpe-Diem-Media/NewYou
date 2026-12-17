defmodule NewYou.FP004Lab.GiftChoiceProof do
  @moduledoc """
  Closed, value-only VS-04-T03 example for one fictional gift order.

  Its inputs are synthetic observations, not identities, provider receipts,
  approved copy, published terms or clocks for real orders. No application,
  transport, money, right, health, or identity state is read or written.
  The buyer-only election and timing examples model proposed owner direction;
  they do not enact Product Law or the separate staff review clock.
  """

  alias NewYou.FP004Lab.StaffReviewClockProof, as: Staff

  @binding {:fixture_order, :plan_component_one, :notice_v1}
  @window_seconds 14 * 24 * 60 * 60
  @choices [:keep, :request_refund]

  def new, do: :not_started

  def observe(state, @binding, :fixture_purchaser, {:staff_extension, staff}, at)
      when is_integer(at) and at >= 0 do
    with {:ok, {@binding, _, _}} <- Staff.extension_for(staff, @binding) do
      # A matching staff extension is observable but never alters the customer's clock.
      transition(state, :reminder, at)
    end
  end

  def observe(state, @binding, :fixture_purchaser, event, at)
      when is_integer(at) and at >= 0 do
    transition(state, event, at)
  end

  def observe(_, _, _, _, _), do: {:error, :unavailable}

  defp transition({:open, origin, _}, _, at) when at < origin,
    do: {:review, :timing_uncertain}

  defp transition(:not_started, {:notice, receipt, true}, at)
       when receipt in [:qualified_delivery, :authenticated_acknowledgement],
       do: {:ok, {:open, at, at + @window_seconds}}

  defp transition(state, {:notice, _, _}, _), do: {:ok, state}

  defp transition(state, event, _)
       when event in [:reminder, :recipient_used_gift],
       do: {:ok, state}

  defp transition({:open, origin, deadline}, event, _)
       when event in [:access_lost, :account_deleted],
       do: {:ok, {:needs_review, event, origin, deadline}}

  defp transition(:not_started, event, _) when event in [:access_lost, :account_deleted],
    do: {:ok, {:needs_review, event, nil, nil}}

  defp transition({:needs_review, why, origin, due} = state, event, _)
       when why in [:access_lost, :account_deleted, :access_lost_and_account_deleted] and
              event in [:access_lost, :account_deleted] do
    if event == why or why == :access_lost_and_account_deleted,
      do: {:ok, state},
      else: {:ok, {:needs_review, :access_lost_and_account_deleted, origin, due}}
  end

  defp transition({:intent_only, _, chosen_at, _, _} = intent, event, at)
       when event in [:access_lost, :account_deleted] do
    if at >= chosen_at,
      do: {:ok, {:intent_review, event, intent}},
      else: {:review, :timing_uncertain}
  end

  defp transition({:intent_review, why, intent} = state, event, _)
       when why in [:access_lost, :account_deleted, :access_lost_and_account_deleted] and
              event in [:access_lost, :account_deleted] do
    if why == event or why == :access_lost_and_account_deleted,
      do: {:ok, state},
      else: {:ok, {:intent_review, :access_lost_and_account_deleted, intent}}
  end

  defp transition({:intent_review, why, _}, :check_no_response, _), do: {:review, why}

  defp transition({:open, _, deadline}, :check_no_response, at) when at >= deadline,
    do: {:review, :commerce_closeout_evidence_required}

  defp transition({:needs_review, why, _, _}, :check_no_response, _), do: {:review, why}
  defp transition(state, :check_no_response, _), do: {:ok, state}

  defp transition(state, {:choose, pick}, at) when pick in @choices,
    do: elect(state, pick, at)

  defp transition(_, _, _), do: {:error, :unavailable}

  defp elect({:intent_review, why, _}, _, _), do: {:review, why}
  defp elect(:not_started, _, _), do: {:review, :before_notice}
  defp elect({:needs_review, why, _, _}, _, _), do: {:review, why}

  defp elect({:open, _, deadline}, _, at) when at >= deadline,
    do: {:review, :deadline_boundary}

  defp elect({:open, origin, deadline}, pick, at),
    do: {:ok, {:intent_only, pick, at, origin, deadline}}

  defp elect({:intent_only, _, chosen_at, _, _}, _, at) when at < chosen_at,
    do: {:review, :timing_uncertain}

  defp elect({:intent_only, pick, _, _, _} = existing, pick, _), do: {:ok, existing}
  defp elect({:intent_only, _, _, _, _}, _, _), do: {:error, :already_decided}
  defp elect(_, _, _), do: {:error, :unavailable}
end
