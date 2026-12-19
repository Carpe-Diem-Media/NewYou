defmodule FP005Lab.CatalogueTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Catalogue

  defp snapshot do
    %{
      shared: "shared-1",
      current: true,
      locales: %{
        en: %{id: "en-1", locale: :en, shared: "shared-1", approved: true, current: true},
        af: %{id: "af-1", locale: :af, shared: "shared-1", approved: true, current: true}
      }
    }
  end

  test "binds exact content pin and seven selected versions" do
    input = Catalogue.example(snapshot())
    assert {:ok, witness} = Catalogue.compose(input)
    assert witness.pin == %{shared: "shared-1", en: "en-1", af: "af-1"}
    assert length(witness.result) == 7
    assert Enum.all?(witness.result, &(&1.option == "recipe-a" and &1.version == "recipe-a-1"))
    assert {:ok, ^witness} = Catalogue.compose(input)
  end

  test "hard exclusions take precedence and only approved equivalent substitutes are selectable" do
    input = Catalogue.example(snapshot())
    input = put_in(input.composition.forbidden, ["recipe-a"])
    assert {:ok, witness} = Catalogue.compose(input)
    assert Enum.all?(witness.result, &(&1.option == "recipe-b"))
    assert {:error, _} = Catalogue.compose(put_in(input.substitutions, []))

    assert {:error, _} =
             Catalogue.compose(
               put_in(input.substitutions, [
                 %{from: "recipe-a", to: "recipe-b", equivalent: false, approved: true}
               ])
             )
  end

  test "fails closed for ineligible content, protocol, goal and unbound catalogue versions" do
    input = Catalogue.example(snapshot())

    for invalid <- [
          put_in(input.snapshot.current, false),
          put_in(input.snapshot.locales.af.approved, false),
          put_in(input.protocol.approved, false),
          put_in(input.goal.approved, false),
          put_in(input.goal.protocol_version, "other"),
          put_in(input.composition.catalogue_version, "other"),
          put_in(input.recipes, []),
          put_in(input.composition.catalogue, [
            %{id: "recipe-a", version: "wrong", locales: ["en", "af"]}
          ])
        ] do
      assert {:error, _} = Catalogue.compose(invalid)
    end
  end

  test "changes to eligible exact pin change witness binding" do
    input = Catalogue.example(snapshot())
    assert {:ok, first} = Catalogue.compose(input)
    changed = put_in(input.snapshot.locales.en.id, "en-2")
    assert {:ok, second} = Catalogue.compose(changed)
    refute first.digest == second.digest
  end
end
