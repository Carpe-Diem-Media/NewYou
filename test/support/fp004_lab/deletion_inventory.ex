defmodule NewYou.FP004Lab.DeletionInventory do
  @moduledoc false

  # Caller holds the fixture subject lock. Collect every eligible family and
  # its current owner policy before the caller starts any disposition.
  def plan(request, events, copies, policy_for) do
    if matches?(request, events, copies) do
      events
      |> Enum.filter(&(&1.kind == :observation and is_nil(&1.parent_id)))
      |> approved_families(request.authority_id, policy_for, [])
    else
      :pending
    end
  end

  def matches?(request, events, copies),
    do: ids(events) == request.event_ids and ids(copies) == request.copy_ids

  defp ids(rows), do: rows |> Enum.map(& &1.id) |> Enum.sort()

  defp approved_families([], _, _, acc), do: {:ok, Enum.reverse(acc)}

  # Never replay work over an erased root. The caller still re-reads every
  # event, including these roots and their descendants, before retirement.
  defp approved_families([%{disposition: :disposed} | rest], owner, fetch, acc),
    do: approved_families(rest, owner, fetch, acc)

  defp approved_families([root | rest], owner, fetch, acc) do
    case fetch.(root.id) do
      {:ok, %{authority_id: ^owner} = policy} ->
        approved_families(rest, owner, fetch, [{root, policy} | acc])

      {:ok, nil} ->
        approved_families(rest, owner, fetch, acc)

      {:ok, %{authority_id: _}} ->
        :pending

      _ ->
        {:error, :inventory_failed}
    end
  end
end
