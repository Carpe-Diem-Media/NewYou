defmodule FP005Lab.Editorial do
  @moduledoc """
  Synthetic, value-only editorial lifecycle. This is not native Content, durable
  storage, an authorization system, or evidence of production readiness.
  """
  alias FP005Lab.ContentCompatibility

  def new(item),
    do: %{
      item: item,
      revision: 0,
      cuts: %{},
      current: nil,
      history: [],
      schedule: nil,
      withdrawals: %{}
    }

  def save(state, %{revision: revision}, actor) do
    cond do
      not allowed?(state, actor, :editor) -> {:error, :forbidden}
      revision != state.revision -> {:error, :stale}
      true -> {:ok, %{state | revision: revision + 1}}
    end
  end

  def cut(state, revision, shared, en, af, actor) do
    cond do
      not allowed?(state, actor, :editor) ->
        {:error, :forbidden}

      revision != state.revision or revision == 0 ->
        {:error, :stale}

      Map.has_key?(state.cuts, shared) or
          not Enum.all?([shared, en, af], &(is_binary(&1) and byte_size(&1) > 0)) ->
        {:error, :invalid}

      true ->
        snapshot = %{
          shared: shared,
          current: true,
          locales: %{
            en: %{id: en, locale: :en, shared: shared, approved: false, current: true},
            af: %{id: af, locale: :af, shared: shared, approved: false, current: true}
          }
        }

        {:ok, put_in(state.cuts[shared], snapshot)}
    end
  end

  def approve(state, shared, locale, actor), do: approval(state, shared, locale, actor, true)
  def revoke(state, shared, locale, actor), do: approval(state, shared, locale, actor, false)

  defp approval(state, shared, locale, actor, value) do
    cond do
      not allowed?(state, actor, :reviewer) ->
        {:error, :forbidden}

      locale not in [:en, :af] or not Map.has_key?(state.cuts, shared) ->
        {:error, :invalid}

      true ->
        updated = put_in(state.cuts[shared].locales[locale].approved, value)

        if current_id(state) == shared do
          {:ok, %{updated | current: updated.cuts[shared]}}
        else
          {:ok, updated}
        end
    end
  end

  def schedule(state, shared, predecessor, due, actor) do
    cond do
      not allowed?(state, actor, :publisher) ->
        {:error, :forbidden}

      current_id(state) != predecessor or (not is_nil(predecessor) and shared == predecessor) ->
        {:error, :stale}

      not eligible?(state, shared) ->
        {:error, :ineligible}

      true ->
        {:ok,
         %{
           state
           | schedule: %{target: shared, predecessor: predecessor, due: due, applied: false}
         }}
    end
  end

  def execute(%{schedule: nil}, _now), do: {:error, :no_schedule}
  def execute(%{schedule: %{applied: true}} = state, _now), do: {:ok, state}

  def execute(state, now) do
    schedule = state.schedule

    cond do
      now < schedule.due ->
        {:error, :not_due}

      current_id(state) != schedule.predecessor ->
        {:error, :stale}

      not eligible?(state, schedule.target) ->
        {:error, :ineligible}

      true ->
        history =
          if state.current,
            do: [%{state.current | current: false} | state.history],
            else: state.history

        {:ok,
         %{
           state
           | current: state.cuts[schedule.target],
             history: history,
             schedule: %{schedule | applied: true}
         }}
    end
  end

  def withdraw(state, target, command, actor) do
    cond do
      not allowed?(state, actor, :publisher) ->
        {:error, :forbidden}

      Map.fetch(state.withdrawals, command) == {:ok, target} ->
        {:ok, state}

      Map.has_key?(state.withdrawals, command) ->
        {:error, :invalid}

      retained_edition?(state, target) ->
        retired = %{Map.fetch!(state.cuts, target) | current: false}

        {:ok,
         %{
           state
           | cuts: Map.put(state.cuts, target, retired),
             withdrawals: Map.put(state.withdrawals, command, target)
         }}

      current_id(state) != target or is_nil(target) ->
        {:error, :stale}

      true ->
        retired = %{state.current | current: false}

        {:ok,
         %{
           state
           | current: nil,
             cuts: Map.put(state.cuts, target, retired),
             history: [retired | state.history],
             withdrawals: Map.put(state.withdrawals, command, target)
         }}
    end
  end

  defp retained_edition?(state, target) do
    not is_nil(target) and target not in Map.values(state.withdrawals) and
      Enum.any?(state.history, &(&1.shared == target)) and current_id(state) != target
  end

  def example, do: example_state().current

  def example_state do
    editor = %{id: "editor", role: :editor, scope: "item"}
    reviewer = %{id: "reviewer", role: :reviewer, scope: "item"}
    publisher = %{id: "publisher", role: :publisher, scope: "item"}
    {:ok, s} = save(new("item"), %{revision: 0}, editor)
    {:ok, s} = cut(s, 1, "shared-1", "en-1", "af-1", editor)
    {:ok, s} = approve(s, "shared-1", :en, reviewer)
    {:ok, s} = approve(s, "shared-1", :af, reviewer)
    {:ok, s} = schedule(s, "shared-1", nil, 0, publisher)
    {:ok, s} = execute(s, 0)
    s
  end

  defp current_id(%{current: nil}), do: nil
  defp current_id(%{current: current}), do: current.shared

  defp eligible?(state, shared),
    do:
      not Enum.any?(state.history, &(&1.shared == shared)) and
        match?({:ok, _}, ContentCompatibility.pin(state.cuts[shared]))

  defp allowed?(state, %{id: id, role: role, scope: scope}, role),
    do: is_binary(id) and byte_size(id) > 0 and scope == state.item

  defp allowed?(_, _, _), do: false
end
