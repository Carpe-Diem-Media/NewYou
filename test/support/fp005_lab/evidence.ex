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

    receipts = delivery_versions(deliveries)

    {actions, unresolved} =
      scoped
      |> Enum.filter(&(&1.kind in [:action, :unknown]))
      |> Enum.split_with(&attributed?(&1, receipts))

    {numerator, denominator} =
      if unresolved == [] and complete?(requests, receipts),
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

  # Exact replays are harmless. A receipt with conflicting order is never authoritative.
  defp delivery_versions(deliveries) do
    Enum.reduce(deliveries, %{}, fn delivery, receipts ->
      key = {delivery.request, delivery.id}
      version = Map.get(delivery, :version)

      Map.update(receipts, key, version, &reconcile_version(&1, version))
    end)
  end

  defp reconcile_version(version, version), do: version
  defp reconcile_version(_, _), do: :unknown

  defp complete?([], _), do: false

  defp complete?(requests, receipts) do
    ordered =
      for {{request, id}, version} <- receipts,
          is_binary(id) and id != "" and is_integer(version),
          do: request

    length(ordered) == map_size(receipts) and Enum.all?(requests, &(&1 in ordered))
  end

  defp attributed?(
         %{kind: :action, request: request, receipt_id: id, version: version},
         receipts
       )
       when is_binary(id) and id != "" and is_integer(version) do
    delivered = receipts[{request, id}]
    is_integer(delivered) and delivered < version
  end

  defp attributed?(_, _), do: false

  defp ids(facts, kind), do: facts |> Enum.filter(&(&1.kind == kind)) |> distinct(:id)

  defp distinct(facts, key),
    do: facts |> Enum.map(&Map.fetch!(&1, key)) |> Enum.uniq() |> Enum.sort()
end
