defmodule FP005Lab.Coverage413Test do
  use ExUnit.Case, async: true

  alias FP005Lab.Catalogue

  defp input do
    Catalogue.example(%{
      shared: "shared-1",
      current: true,
      locales: %{
        en: %{id: "en-1", locale: :en, shared: "shared-1", approved: true, current: true},
        af: %{id: "af-1", locale: :af, shared: "shared-1", approved: true, current: true}
      }
    })
  end

  test "forbidding both recipes is infeasible even when one is preferred" do
    fixture = input()
    assert fixture.composition.preferred == ["recipe-a"]
    fixture = put_in(fixture.composition.forbidden, ["recipe-a", "recipe-b"])

    assert {:error, :infeasible} = Catalogue.compose(fixture)
  end

  test "missing requested locale rejects the catalogue and prevents fallback" do
    fixture = input()
    assert fixture.composition.locale == "en"

    catalogue = Enum.map(fixture.composition.catalogue, &%{&1 | locales: ["af"]})
    fixture = put_in(fixture.composition.catalogue, catalogue)

    assert {:error, :invalid_catalogue} = Catalogue.compose(fixture)
    slots = Enum.map(fixture.composition.slots, &Map.delete(&1, :primary))

    assert {:error, :infeasible} =
             FP005Lab.CompositionWell399.compose(%{fixture.composition | slots: slots})
  end
end
