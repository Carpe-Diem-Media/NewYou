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

  test "only the exact synthetic catalogue, goal and approved substitution qualify" do
    input = Catalogue.example(snapshot())
    [a, b] = input.recipes
    [ca, cb] = input.composition.catalogue

    for bad <- [
          %{input | recipes: [a, a]},
          Map.put(input, :unapproved_override, true),
          put_in(input.snapshot.locales.af.id, " "),
          put_in(input, [:snapshot, :locales, :fr], input.snapshot.locales.en),
          %{input | substitutions: input.substitutions ++ input.substitutions},
          put_in(input.goal.id, "other"),
          put_in(input.snapshot.locales.af.id, "en-1"),
          put_in(input.composition.catalogue, [ca, ca]),
          put_in(input.composition.catalogue, [ca, %{cb | locales: ["en"]}]),
          %{
            input
            | recipes: [a, %{b | version: "foreign"}],
              composition: %{input.composition | catalogue: [ca, %{cb | version: "foreign"}]}
          },
          put_in(input.composition.pins.input, "foreign")
          |> put_in([:composition, :input_version], "foreign")
        ],
        do: assert({:error, _} = Catalogue.compose(bad))
  end

  test "display language and unordered options do not change the approved witness" do
    input = Catalogue.example(snapshot())
    assert {:ok, w} = Catalogue.compose(input)
    c = input.composition

    reordered = %{
      c
      | locale: "af",
        slots: Enum.map(Enum.reverse(c.slots), &%{&1 | options: Enum.reverse(&1.options)}),
        catalogue: Enum.map(Enum.reverse(c.catalogue), &%{&1 | locales: Enum.reverse(&1.locales)})
    }

    assert {:ok, ^w} =
             Catalogue.compose(%{
               input
               | recipes: Enum.reverse(input.recipes),
                 composition: reordered
             })
  end

  test "an approved alternate retains the authored recipe and exact versions for either option order" do
    fixture = Catalogue.example(snapshot())
    primary = %{id: "recipe-a", version: "recipe-a-1"}

    for order <- [["recipe-a", "recipe-b"], ["recipe-b", "recipe-a"]] do
      input =
        put_in(fixture.composition.forbidden, ["recipe-a"])
        |> update_in([:composition, :slots], fn slots ->
          Enum.map(slots, &%{&1 | options: order})
        end)

      assert {:ok, witness} = Catalogue.compose(input)
      assert Enum.all?(witness.provenance.basis.slots, &(Map.get(&1, :primary) == primary))
      assert Enum.all?(witness.result, &(&1.option == "recipe-b" and &1.version == "recipe-b-1"))
    end
  end

  test "option membership and preference do not supply a missing authored primary" do
    fixture = Catalogue.example(snapshot())

    input =
      put_in(fixture.composition.preferred, ["recipe-b"])
      |> update_in([:composition, :slots], fn slots ->
        Enum.map(slots, &Map.delete(&1, :primary))
      end)

    assert {:error, :invalid_catalogue} = Catalogue.compose(input)
  end

  test "a reversed or differently versioned primary cannot grant an alternate" do
    fixture = Catalogue.example(snapshot())

    reversed = [%{from: "recipe-b", to: "recipe-a", equivalent: true, approved: true}]
    assert {:error, :invalid_catalogue} = Catalogue.compose(%{fixture | substitutions: reversed})

    for primary <- [
          %{id: "recipe-b", version: "recipe-b-1"},
          %{id: "recipe-a", version: "recipe-a-other"}
        ],
        order <- [["recipe-a", "recipe-b"], ["recipe-b", "recipe-a"]] do
      input =
        update_in(fixture.composition.slots, fn slots ->
          List.update_at(
            slots,
            0,
            &(&1 |> Map.put(:primary, primary) |> Map.put(:options, order))
          )
        end)

      assert {:error, :invalid_catalogue} = Catalogue.compose(input)
    end
  end
end
