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

    assert {:ok, %{numerator: :unknown}} =
             Evidence.export(Enum.reject(facts, &(&1.kind == :delivery)), true, &{:ok, &1})
  end

  test "records one delivery observation without turning payment or retry into Plan use" do
    day = ~D[2026-12-19]
    delivery = fact("r-delivery", :delivery, "delivered", day)

    facts = [
      fact("r-delivery", :request, "r-delivery", day),
      fact("r-payment", :request, "r-payment", day),
      fact("r-delivery", :attempt, "try-1", day),
      fact("r-delivery", :attempt, "try-2", day),
      delivery,
      fact("r-payment", :payment_verified, "payment-observed", day),
      delivery
    ]

    expected = %{
      definition: 1,
      requests: ["r-delivery", "r-payment"],
      attempts: ["try-1", "try-2"],
      delivered: ["r-delivery"],
      actions: [],
      unknown: [],
      numerator: :unknown,
      denominator: :unknown,
      dates: [day]
    }

    assert {:ok, ^expected} = projection(facts)
    assert {:ok, ^expected} = projection(Enum.reverse(facts))

    # A rebuilt source view can remove the delivery without inventing one for the
    # other request or turning absence of verified evidence into zero usage.
    without_delivery = Enum.reject(facts, &(&1 == delivery))
    assert {:ok, empty_inventory} = projection(without_delivery)
    assert empty_inventory == %{expected | delivered: []}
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

  test "synthetic counts require an ordered delivery for every request" do
    day = ~D[2026-12-19]
    request = fact("r", :request, "r", day)
    delivery = Map.put(fact("r", :delivery, "d", day), :version, 2)

    assert {:ok, %{actions: [], numerator: 0, denominator: 1}} = projection([request, delivery])

    other = fact("other", :request, "other", day)

    assert {:ok, %{numerator: :unknown, denominator: :unknown}} =
             projection([request, delivery, other])
  end

  test "conflicting versions of one delivery cannot certify usage in either order" do
    day = ~D[2026-12-19]
    request = fact("r", :request, "r", day)
    delivery = Map.put(fact("r", :delivery, "d", day), :version, 2)
    action = Map.merge(fact("r", :action, "use", day), %{receipt_id: "d", version: 4})

    assert {:ok, %{numerator: 1, denominator: 1}} =
             projection([request, delivery, delivery, action])

    facts = [request, delivery, action, %{delivery | version: 5}]

    for input <- [facts, Enum.reverse(facts)] do
      assert {:ok, %{actions: [], unknown: ["use"], numerator: :unknown, denominator: :unknown}} =
               projection(input)
    end
  end

  test "only a later owner observation for the same request and receipt qualifies" do
    day = ~D[2026-12-19]
    request = %{kind: :request, request: "r", id: "r", day: day}
    delivery = Map.merge(request, %{kind: :delivery, id: "d", version: 2})
    action = Map.merge(request, %{kind: :action, id: "prior", receipt_id: "d", version: 4})
    facts = [request, delivery, action, action]

    assert {:ok, %{actions: ["prior"], unknown: [], numerator: 1, denominator: 1}} =
             Evidence.export(facts, true, &{:ok, &1})

    other = %{request | request: "other", id: "other"}
    missing = %{action | id: "replacement", receipt_id: nil, day: Date.add(day, 1)}
    unmatched = %{action | id: "wrong", receipt_id: "another"}
    foreign = %{action | id: "foreign", request: "other"}
    early = %{action | id: "early", version: 1}
    undated = Map.delete(%{action | id: "unordered"}, :version)
    all = [other, missing, missing, unmatched, foreign, early, undated | facts]

    assert {:ok,
            %{
              actions: ["prior"],
              unknown: ["early", "foreign", "replacement", "unordered", "wrong"],
              numerator: :unknown,
              denominator: :unknown
            } = report} =
             Evidence.export(all, true, &{:ok, &1})

    assert {:ok, ^report} = Evidence.export(Enum.reverse(all), true, &{:ok, &1})
  end
end
