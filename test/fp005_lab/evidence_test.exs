defmodule FP005Lab.EvidenceTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Evidence

  test "rebuild counts distinct requests, attempts and qualifying actions by business day" do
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
      actions: ["use"],
      unknown: ["u"],
      numerator: 1,
      denominator: 1,
      dates: [day]
    }

    assert {:error, :interrupted} =
             Evidence.export(facts, true, fn projection ->
               assert projection == expected
               {:error, :interrupted}
             end)

    assert {:ok, ^expected} = Evidence.export(Enum.reverse(facts), true, &{:ok, &1})
    assert {:error, :denied} = Evidence.export(facts, false, fn _ -> flunk() end)

    assert {:ok, %{numerator: 0}} =
             Evidence.export(Enum.reject(facts, &(&1.kind == :delivery)), true, &{:ok, &1})
  end
end
