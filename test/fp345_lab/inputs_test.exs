defmodule FP345Lab.InputsTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{Catalogue, Editorial, Intake}

  test "catalogue order needs no assessment ranking and never overrides a hard exclusion" do
    edition = Catalogue.for_edition(Editorial.example())
    assert edition.composition.preferred == ["recipe-a"]
    assert {:ok, normal} = Catalogue.compose(edition)
    assert Enum.all?(normal.result, &(&1.option == "recipe-a"))
    blocked = put_in(edition.composition.forbidden, ["recipe-a"])
    assert {:ok, excluded} = Catalogue.compose(blocked)
    assert Enum.all?(excluded.result, &(&1.option == "recipe-b"))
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
