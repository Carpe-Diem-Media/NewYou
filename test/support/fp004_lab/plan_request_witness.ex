defmodule NewYou.FP004Lab.PlanRequestWitness do
  @moduledoc """
  Value-only downstream witness for two fictional Plan Request references.
  The closed tags stand in for independent Plans authority. They are not
  runtime grants, durable status, completion, consumption or delivery.
  A new Safety observation alone cannot admit a reference or reopen one.
  """

  @references [:fixture_original_request, :fixture_separate_request]

  defstruct [:subject, refs: %{}]

  def new(subject), do: %__MODULE__{subject: subject}

  def admit(
        %__MODULE__{subject: subject, refs: refs} = state,
        {:fixture_plans_reference, subject, ref}
      )
      when ref in @references and not is_map_key(refs, ref) do
    {:ok, %{state | refs: Map.put(refs, ref, :pending)}}
  end

  def admit(_, _), do: {:error, :unavailable}

  def close(
        %__MODULE__{subject: subject, refs: refs} = state,
        {:fixture_plans_reference, subject, ref}
      )
      when ref in @references and is_map_key(refs, ref) do
    {:ok, %{state | refs: Map.put(refs, ref, :terminal)}}
  end

  def close(_, _), do: {:error, :unavailable}

  def observe(
        %__MODULE__{subject: subject, refs: refs} = state,
        {:fixture_plans_reference, subject, ref},
        event,
        current,
        credentials
      )
      when ref in @references and event in [:handoff, :late_completion] and
             is_function(current, 2) do
    case Map.fetch(refs, ref) do
      {:ok, :terminal} ->
        {:blocked, :terminal, state}

      {:ok, :pending} when event == :handoff ->
        if current.(subject, credentials) == {:ok, :fixture_match},
          do: {:ok, %{state | refs: Map.put(refs, ref, :handoff_observed)}},
          else: {:error, :unavailable}

      _ ->
        {:error, :unavailable}
    end
  end

  def observe(_, _, _, _, _), do: {:error, :unavailable}
end
