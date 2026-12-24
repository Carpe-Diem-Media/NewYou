defmodule FP005Lab.Evidence do
  @moduledoc "Rebuild a synthetic usage report from scoped owner facts. No operational writes."

  def export(facts, true, emit) do
    requests = ids(facts, :request)

    scoped =
      Enum.filter(
        facts,
        &(&1.request in requests and &1.kind in [:request, :attempt, :delivery, :action, :unknown])
      )

    deliveries = Enum.filter(scoped, &(&1.kind == :delivery))

    {actions, unresolved} =
      scoped
      |> Enum.filter(&(&1.kind in [:action, :unknown]))
      |> Enum.split_with(&attributed?(&1, deliveries))

    {numerator, denominator} =
      if unresolved == [],
        do: {length(distinct(actions, :request)), length(requests)},
        else: {:unknown, :unknown}

    emit.(%{
      definition: 1,
      requests: requests,
      attempts: ids(scoped, :attempt),
      delivered: distinct(deliveries, :request),
      actions: ids(actions, :action),
      unknown: distinct(unresolved, :id),
      numerator: numerator,
      denominator: denominator,
      dates: distinct(scoped, :day)
    })
  end

  def export(_, _, _), do: {:error, :denied}

  defp attributed?(
         %{kind: :action, request: request, receipt_id: id, version: version},
         deliveries
       )
       when is_binary(id) and id != "" and is_integer(version) do
    Enum.any?(deliveries, fn
      %{request: ^request, id: ^id, version: delivered} when is_integer(delivered) ->
        delivered < version

      _ ->
        false
    end)
  end

  defp attributed?(_, _), do: false

  defp ids(facts, kind), do: facts |> Enum.filter(&(&1.kind == kind)) |> distinct(:id)

  defp distinct(facts, key),
    do: facts |> Enum.map(&Map.fetch!(&1, key)) |> Enum.uniq() |> Enum.sort()
end
