defmodule NewYou.FP004Lab.Intake do
  @moduledoc false
  # Closed nonclinical tokens, never real participant answers or clinical rules.
  @required ~w(birth_date_marker height weight outcome weight_change pregnancy breastfeeding allergy intolerance condition medication screening symptoms activity meals frequency hunger energy sleep)a
  # The six exclusion fields refer to one fixed synthetic food in this fixture.
  # The birth-date marker carries no date or age and cannot enable eligibility.
  @optional [
    :ethical_exclusion,
    :religious_exclusion,
    :dislike,
    :preference,
    :supplement,
    :conditional_trigger,
    :conditional_detail
  ]
  def required(:standard), do: @required
  def required(:expanded), do: @required ++ [:supplement]
  def required(_), do: nil
  @fields @required ++ @optional
  def fields, do: @fields

  def allowed?(field, value) when field in @fields do
    value in ["negative", "unknown", "present"] or
      (value == "not_tested" and field == :supplement) or
      (value == "prefer_not_to_answer" and field in [:allergy, :intolerance, :supplement])
  end

  def allowed?(_, _), do: false

  @doc "Return surviving assertions. Independent observations never supersede each other."
  def current(events, field, active \\ nil) do
    selected = Enum.filter(events, &(&1.field == field and &1.activation_id == active))
    parents = MapSet.new(selected, & &1.parent_id)
    Enum.reject(selected, &(MapSet.member?(parents, &1.id) or &1.kind == :retraction))
  end

  # A withdrawal opens a new epoch on the surviving positive trigger. Its
  # identity remains valid even after the competing family loses its contents.
  def activation_id(events, transition) do
    case {current(events, :conditional_trigger), transition} do
      {[%{value: "present", id: id}], %{id: id}} -> id
      {[%{value: "present"}], %{kind: :retraction, id: id}} -> id
      _ -> nil
    end
  end

  @doc """
  WELL-297's fixture requires a unique surviving assertion, even for matching
  tokens. Conflict denotes unresolved lineage here, not clinical disagreement.
  """
  def resolve(events, field, active \\ nil) do
    case current(events, field, active) do
      [] -> :missing
      [one] -> {:resolved, one}
      many -> {:unresolved, many}
    end
  end

  def status(events, catalogue, active) do
    case required(catalogue) do
      nil -> {:error, :invalid_catalogue}
      required -> {:ok, project(events, catalogue, required, active)}
    end
  end

  defp project(events, catalogue, required, active) do
    states = Map.new(@fields, fn field -> {field, state(events, field, active)} end)
    required = if active, do: required ++ [:conditional_detail], else: required

    unresolved =
      Enum.filter(@fields, fn field ->
        value = Map.fetch!(states, field)

        value == :conflict or
          (field in required and value not in ["negative", "present"]) or
          (field == :conditional_trigger and value in ["unknown", :reconfirm])
      end)

    %{
      status: if(unresolved == [], do: :complete, else: :partial),
      catalogue: catalogue,
      required: required,
      unresolved: unresolved,
      fields: states,
      activation_id: active,
      version: length(events)
    }
  end

  defp state(_, :conditional_detail, nil), do: :inactive

  defp state(events, field, active) do
    scope = if field == :conditional_detail, do: active

    case resolve(events, field, scope) do
      {:resolved, %{field: :conditional_trigger, value: "present"}} when is_nil(active) ->
        :reconfirm

      :missing ->
        :missing

      {:resolved, event} ->
        event.value

      {:unresolved, _} ->
        :conflict
    end
  end
end
