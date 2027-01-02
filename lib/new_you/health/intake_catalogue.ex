defmodule NewYou.Health.IntakeCatalogue do
  @moduledoc """
  Closed, nonclinical TEST fixture vocabulary for the Health owner. This pin
  captures fictional participation only. It is neither an approved real-world
  intake catalogue nor an Eligibility or Safety decision rule.
  """

  @legacy_field :fixture_observation
  @legacy_version :fixture_observation_v1
  @fixture_version :fixture_v1
  @required ~w(birth_date_marker height weight outcome weight_change pregnancy breastfeeding allergy intolerance condition medication screening symptoms activity meals frequency hunger energy sleep)a
  @optional ~w(ethical_exclusion religious_exclusion dislike preference supplement conditional_trigger conditional_detail)a
  @fields @required ++ @optional
  @basic_values [:negative, :present, :unknown]
  @withholding_fields [:allergy, :intolerance, :supplement]

  @doc "Exact fixed fictional catalogue pin; no caller-selectable current version."
  @spec fixture_version() :: :fixture_v1
  def fixture_version, do: @fixture_version

  @doc false
  def legacy_field, do: @legacy_field
  @doc false
  def legacy_version, do: @legacy_version
  @doc false
  def fields, do: @fields
  @doc false
  def all_fields, do: [@legacy_field | @fields]
  @doc false
  def versions, do: [@legacy_version, @fixture_version]
  @doc false
  def values, do: [:fixture_a, :fixture_b, :not_tested, :prefer_not_to_answer | @basic_values]

  @doc false
  def allowed_value?(field, value) when field in @fields do
    value in @basic_values or
      (field == :supplement and value == :not_tested) or
      (field in @withholding_fields and value == :prefer_not_to_answer)
  end

  def allowed_value?(_, _), do: false

  @doc false
  # Compile the same closed vocabulary into the database CHECK. These SQL
  # literals are fixed module constants, never runtime caller input.
  def database_shape do
    fields = Enum.map_join(@fields, ", ", &"'#{&1}'")
    withholding = Enum.map_join(@withholding_fields, ", ", &"'#{&1}'")

    """
    (
      field_key = '#{@legacy_field}' AND catalogue_version = '#{@legacy_version}'
      AND activation_id IS NULL AND (value IS NULL OR value IN ('fixture_a', 'fixture_b'))
    ) OR (
      catalogue_version = '#{@fixture_version}' AND field_key IN (#{fields})
      AND (
        (field_key = 'conditional_detail' AND activation_id IS NOT NULL) OR
        (field_key <> 'conditional_detail' AND activation_id IS NULL)
      )
      AND (
        value IS NULL OR value IN ('negative', 'present', 'unknown') OR
        (field_key = 'supplement' AND value = 'not_tested') OR
        (field_key IN (#{withholding}) AND value = 'prefer_not_to_answer')
      )
    )
    """
  end

  if Mix.env() == :test do
    @doc false
    # An activation names the newest committed trigger event, not necessarily
    # the surviving positive observation. Removing a competing trigger can
    # reopen the section, but never revive a previous epoch's detail.
    def activation_id(events) do
      triggers = Enum.filter(events, &(&1.field_key == :conditional_trigger))

      case survivors(triggers, :conditional_trigger, nil) do
        [%{value: :present}] -> Enum.max_by(triggers, & &1.version).id
        _ -> nil
      end
    end

    @doc false
    # The caller has already selected one exact current original paid source
    # and the pinned catalogue inside the owner transaction.
    def project(events) do
      active = activation_id(events)
      current = Map.new(@fields, &{&1, current(events, &1, active)})
      fields = Map.new(current, fn {field, rows} -> {field, state(field, rows, active)} end)
      required = if active, do: @required ++ [:conditional_detail], else: @required

      unresolved =
        Enum.filter(@fields, fn field ->
          value = Map.fetch!(fields, field)

          value == :conflict or
            (field in required and value not in [:negative, :present]) or
            (field == :conditional_trigger and value == :unknown)
        end)

      %{
        status: if(unresolved == [], do: :complete, else: :partial),
        catalogue_version: @fixture_version,
        required: required,
        unresolved: unresolved,
        fields: fields,
        current_ids: Map.new(current, fn {field, rows} -> {field, Enum.map(rows, & &1.id)} end),
        activation_id: active,
        revision: Enum.reduce(events, 0, fn event, revision -> max(event.version, revision) end)
      }
    end

    defp current(_, :conditional_detail, nil), do: []

    defp current(events, :conditional_detail, active),
      do: survivors(events, :conditional_detail, active)

    defp current(events, field, _), do: survivors(events, field, nil)

    defp survivors(events, field, activation) do
      selected = Enum.filter(events, &(&1.field_key == field and &1.activation_id == activation))
      parents = MapSet.new(selected, & &1.parent_id)
      Enum.reject(selected, &(MapSet.member?(parents, &1.id) or &1.kind == :retraction))
    end

    defp state(:conditional_detail, _, nil), do: :inactive
    defp state(_, [], _), do: :missing
    defp state(_, [row], _), do: row.value
    defp state(_, _, _), do: :conflict
  end
end
