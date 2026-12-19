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

    actions =
      Enum.filter(scoped, fn event ->
        event.kind == :action and
          Enum.any?(deliveries, fn delivery ->
            delivery.request == event.request and Date.compare(delivery.day, event.day) != :gt
          end)
      end)

    emit.(%{
      definition: 1,
      requests: requests,
      attempts: ids(scoped, :attempt),
      delivered: distinct(deliveries, :request),
      actions: ids(actions, :action),
      unknown: ids(scoped, :unknown),
      numerator: length(distinct(actions, :request)),
      denominator: length(requests),
      dates: distinct(scoped, :day)
    })
  end

  def export(_, _, _), do: {:error, :denied}
  defp ids(facts, kind), do: facts |> Enum.filter(&(&1.kind == kind)) |> distinct(:id)

  defp distinct(facts, key),
    do: facts |> Enum.map(&Map.fetch!(&1, key)) |> Enum.uniq() |> Enum.sort()
end
