defmodule FP005Lab.EvidenceTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Evidence

  test "rebuild retains distinct observations without inferring use from dates" do
    day = ~D[2026-12-19]
    fact = %{request: "r", day: day, payload: "forbidden-marker"}

    facts =
      for {kind, id} <- [
            request: "r",
            attempt: "a",
            attempt: "b",
            delivery: "d",
            delivery: "d",
            action: "use",
            unknown: "u",
            wellness: "w"
          ],
          do: Map.merge(fact, %{kind: kind, id: id})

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

    assert {:ok, ^expected} = Evidence.export(Enum.reverse(facts), true, &{:ok, &1})
    assert {:error, :denied} = Evidence.export(facts, false, fn _ -> flunk() end)

    assert {:ok, %{numerator: :unknown}} =
             Evidence.export(Enum.reject(facts, &(&1.kind == :delivery)), true, &{:ok, &1})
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
