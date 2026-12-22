defmodule FP005Lab.EvidenceTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Evidence

  defp fact(request, kind, id, day), do: %{request: request, kind: kind, id: id, day: day}

  defp projection(facts), do: Evidence.export(facts, true, &{:ok, &1})

  test "ordinary source observations survive rebuild without equating a day with use" do
    day = ~D[2026-12-19]

    facts =
      for {kind, id} <- [
            request: "r",
            attempt: "a",
            attempt: "b",
            delivery: "d",
            delivery: "d",
            action: "use",
            action: "use",
            unknown: "u",
            wellness: "w"
          ],
          do: Map.put(fact("r", kind, id, day), :payload, "not exported")

    expected = %{
      definition: 1,
      requests: ["r"],
      attempts: ["a", "b"],
      delivered: ["r"],
      actions: [],
      unknown: ["u", "use"],
      numerator: :unknown,
      denominator: :unknown,
      dates: [day]
    }

    assert {:error, :interrupted} =
             Evidence.export(facts, true, fn projection ->
               assert projection == expected
               {:error, :interrupted}
             end)

    assert {:ok, ^expected} = projection(Enum.reverse(facts))
    assert {:error, :denied} = Evidence.export(facts, false, fn _ -> flunk() end)
  end

  test "an action after the delivery date is still unresolved without the originating receipts" do
    day = ~D[2026-12-19]
    request = fact("r", :request, "r", day)
    delivery = fact("r", :delivery, "d", day)
    action = fact("r", :action, "use", Date.add(day, 1))

    for facts <- [[request, action], [request, delivery, action], [action, delivery, request]] do
      assert {:ok, %{actions: [], unknown: ["use"], numerator: :unknown, denominator: :unknown}} =
               projection(facts)
    end
  end

  test "rebuild takes the supplied current view; it does not restore earlier observations" do
    day = ~D[2026-12-19]
    current = [fact("r", :request, "r", day), fact("r", :delivery, "d", day)]
    observed = current ++ [fact("r", :action, "old", day)]
    assert {:ok, %{unknown: ["old"]}} = projection(observed)
    assert {:ok, %{unknown: [], actions: [], numerator: :unknown}} = projection(current)
    assert {:error, :denied} = Evidence.export(observed, false, fn _ -> flunk() end)
  end
end
