defmodule NewYou.FP004Lab.AckBinding do
  @moduledoc false

  # A value-only witness. It does not determine whether to hold, present any
  # text, authenticate a person, or certify a durable owner/audit receipt.
  # Synthetic approved variants only. No locale fallback or real guidance.
  @default_variant {:fixture_region_a, :en}
  @variants [@default_variant, {:fixture_region_a, :af}, {:fixture_region_b, :en}]
  # The last element distinguishes language visits within a version; region stays in the binding.
  # It identifies a presentation context; only record_display/2 records it as shown.
  @first {:fixture_subject, :episode_one, :version_one, @default_variant, 1}

  defstruct current: @first,
            fixture_index: 1,
            variant: @default_variant,
            hold: true,
            shown: MapSet.new(),
            acknowledged: MapSet.new()

  def new, do: %__MODULE__{}

  def for_variant(variant), do: change_variant(new(), variant)

  def change_variant(
        %__MODULE__{current: {subject, episode, version, {_, previous_language}, visit}} = state,
        {_, language} = variant
      )
      when variant in @variants do
    next_visit = if language == previous_language, do: visit, else: visit + 1
    {:ok, %{state | current: {subject, episode, version, variant, next_visit}, variant: variant}}
  end

  def change_variant(_, _), do: {:error, :unavailable}

  def record_display(%__MODULE__{current: binding} = state, binding)
      when not is_nil(binding) do
    {:ok, %{state | shown: MapSet.put(state.shown, binding)}}
  end

  def record_display(_, _), do: {:error, :unavailable}

  def acknowledge(%__MODULE__{current: binding} = state, binding)
      when not is_nil(binding) do
    if MapSet.member?(state.shown, binding) do
      {:ok, %{state | acknowledged: MapSet.put(state.acknowledged, binding)}}
    else
      {:error, :unavailable}
    end
  end

  def acknowledge(_, _), do: {:error, :unavailable}

  def withdraw(%__MODULE__{} = state), do: %{state | current: nil}

  # This position is a fixed lab scenario, not a proposed re-presentation or
  # withdrawal policy. Old evidence stays historical and cannot satisfy it.
  def advance(%__MODULE__{fixture_index: 1, variant: variant} = state)
      when variant in @variants do
    next = {:fixture_subject, :episode_one, :version_two, variant, 1}
    {:ok, %{state | current: next, fixture_index: 2}}
  end

  def advance(_), do: {:error, :unavailable}
end
