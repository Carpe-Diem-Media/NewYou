defmodule NewYou.FP004Lab.OutcomeReviewRoutingProof do
  @moduledoc """
  In-memory rehearsal of two review steps for one fictional case. All outcomes
  are preclassified inputs, never medical findings. Role tuples stand in for
  current case-scoped authority; they do not authenticate or grant a role.

  No participant profile, clinical criteria, notification, service activation,
  plan generation, paid fulfilment, refund, or durable record is involved.
  A referral is an internal task, not a fifth eligibility outcome.
  """

  @case_id :fixture_case_a
  @first {@case_id, 1}
  @next {@case_id, 2}
  @reviewers [:fixture_dietitian, :fixture_clinical_approver]
  @outcomes [
    :eligible_automated,
    :general_wellness_only,
    :professional_review_required,
    :insufficient_information
  ]
  @referral {:referred, :fixture_clinical_approver}

  # Uncertainty on an already referred case is not another referral or a decision.
  def route(
        %{@first => @referral} = ledger,
        {:fixture_clinical_approver, @case_id, :current},
        @next,
        :uncertain
      )
      when not is_map_key(ledger, @next),
      do: {:ok, ledger}

  def route(ledger, {role, @case_id, :current}, binding, event)
      when role in @reviewers and is_map(ledger) do
    with :ok <- step_allowed(ledger, binding, role),
         {:ok, entry} <- observation(event, role) do
      append(ledger, binding, entry)
    end
  end

  def route(_, _, _, _), do: {:error, :unavailable}

  defp step_allowed(_, @first, _), do: :ok
  defp step_allowed(%{@first => @referral}, @next, :fixture_clinical_approver), do: :ok
  defp step_allowed(_, _, _), do: {:error, :unavailable}

  defp observation(:uncertain, _), do: {:ok, @referral}

  defp observation({:classified, outcome}, role) when outcome in @outcomes,
    do: {:ok, {:recorded, outcome, role}}

  defp observation(_, _), do: {:error, :unavailable}

  defp append(ledger, binding, entry) do
    case Map.fetch(ledger, binding) do
      :error -> {:ok, Map.put(ledger, binding, entry)}
      {:ok, ^entry} -> {:ok, ledger}
      {:ok, _} -> {:error, :unavailable}
    end
  end
end
