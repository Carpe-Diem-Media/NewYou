defmodule FP005Lab.Evidence do
  @moduledoc """
  Rebuild a bounded TEST inventory from the supplied current, permitted source
  observations. The legacy facts have no exact delivery/action receipt pair.
  Reporting an observed source ID is not confirmation of qualifying Plan use.
  """

  def export(facts, true, emit) do
    requests = ids(facts, :request)

    scoped =
      Enum.filter(
        facts,
        &(&1.request in requests and &1.kind in [:request, :attempt, :delivery, :action, :unknown])
      )

    deliveries = Enum.filter(scoped, &(&1.kind == :delivery))
    unresolved = Enum.filter(scoped, &(&1.kind in [:action, :unknown]))

    emit.(%{
      definition: 1,
      requests: requests,
      attempts: ids(scoped, :attempt),
      delivered: distinct(deliveries, :request),
      actions: [],
      unknown: distinct(unresolved, :id),
      numerator: :unknown,
      denominator: :unknown,
      dates: distinct(scoped, :day)
    })
  end

  def export(_, _, _), do: {:error, :denied}
  defp ids(facts, kind), do: facts |> Enum.filter(&(&1.kind == kind)) |> distinct(:id)

  defp distinct(facts, key),
    do: facts |> Enum.map(&Map.fetch!(&1, key)) |> Enum.uniq() |> Enum.sort()
end
