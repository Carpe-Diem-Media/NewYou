defmodule FP345Lab.InputsTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Intake

  test "only a sole leading b changes the fictional menu order" do
    assert Intake.menu_order([MapSet.new(["b"]), MapSet.new(["a"])]) == "recipe-b"

    for first <- [["a"], ["c"], ["d"], ["a", "b"], ["b", "c", "d"]] do
      assert Intake.menu_order([MapSet.new(first)]) == "recipe-a"
    end
  end

  test "incomplete expanded intake overrides every route without erasing an exclusion" do
    for route <- [:a, :b, :c, :d] do
      progress = %{status: :partial, fields: %{allergy: "present"}}
      assert {:ok, :d, ["oats"]} = Intake.bundle_inputs(progress, route)
      clear = %{status: :complete, fields: %{allergy: "negative"}}
      assert {:ok, ^route, []} = Intake.bundle_inputs(clear, route)
    end
  end

  test "each hard restriction alone excludes the fixture food and they never duplicate it" do
    fields = [:allergy, :intolerance, :ethical_exclusion, :religious_exclusion]

    for present <- [fields | Enum.map(fields, &[&1])] do
      progress = %{status: :complete, fields: Map.new(present, &{&1, "present"})}
      assert {:ok, :a, ["oats"]} = Intake.bundle_inputs(progress, :a)
    end
  end
end
