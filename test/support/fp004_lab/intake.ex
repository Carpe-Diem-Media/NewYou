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

  def current(events, field) do
    selected = Enum.filter(events, &(&1.field == field))
    parents = MapSet.new(Enum.map(selected, & &1.parent_id))
    Enum.reject(selected, &(MapSet.member?(parents, &1.id) or &1.kind == :retraction))
  end

  defp resolved(events) do
    case Enum.uniq_by(events, & &1.value) do
      [_] -> Enum.max_by(events, & &1.version)
      _ -> nil
    end
  end

  def condition?(events) do
    match?(%{value: "present"}, resolved(current(events, :conditional_trigger)))
  end

  def status(events, version) do
    case required(version) do
      nil ->
        {:error, :invalid_catalogue}

      fields ->
        complete = Enum.all?(fields, &answered?(events, &1)) and conditional_complete?(events)
        {:ok, %{status: if(complete, do: :complete, else: :partial)}}
    end
  end

  defp answered?(events, field, after_version \\ 0) do
    # A repeated section starts at its latest activation. Earlier details remain historical.
    applicable = Enum.filter(current(events, field), &(&1.version > after_version))

    case resolved(applicable) do
      %{value: value} ->
        value in ["negative", "present"]

      nil ->
        false
    end
  end

  defp conditional_complete?(events) do
    triggers = current(events, :conditional_trigger)

    case resolved(triggers) do
      nil -> triggers == []
      %{value: "negative"} -> true
      %{value: "present", version: version} -> answered?(events, :conditional_detail, version)
      _ -> false
    end
  end
end
