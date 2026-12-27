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

  test "recipe and catalogue permutations preserve the result and outer digest" do
    input = Catalogue.example(snapshot())
    assert {:ok, expected} = Catalogue.compose(input)

    for recipes <- [input.recipes, Enum.reverse(input.recipes)],
        catalogue <- [input.composition.catalogue, Enum.reverse(input.composition.catalogue)] do
      reordered = put_in(%{input | recipes: recipes}.composition.catalogue, catalogue)
      assert {:ok, ^expected} = Catalogue.compose(reordered)
    end
  end

  test "both locales are required exactly once in either order" do
    input = Catalogue.example(snapshot())
    [primary, other] = input.composition.catalogue
    assert {:ok, expected} = Catalogue.compose(input)
    reordered = put_in(input.composition.catalogue, [%{primary | locales: ["af", "en"]}, other])
    assert {:ok, ^expected} = Catalogue.compose(reordered)

    for locales <- [["en", "af", "fr"], ["en", "af", "af"]] do
      invalid = put_in(input.composition.catalogue, [%{primary | locales: locales}, other])
      assert {:error, :invalid_catalogue} = Catalogue.compose(invalid)
    end
  end

  for locale <- ["en", "af"],
      {selection, index, forbidden} <- [{:primary, 0, []}, {:substitute, 1, ["recipe-a"]}] do
    test "the selected #{selection} cannot have only the requested #{locale} locale" do
      input = Catalogue.example(snapshot())
      input = put_in(input.composition.locale, unquote(locale))
      input = put_in(input.composition.forbidden, unquote(forbidden))
      selected = Enum.at(input.composition.catalogue, unquote(index))
      assert {:ok, witness} = Catalogue.compose(input)
      assert Enum.all?(witness.result, &(&1.version == selected.version))

      single = %{selected | locales: [unquote(locale)]}

      invalid =
        update_in(input.composition.catalogue, &List.replace_at(&1, unquote(index), single))

      assert {:error, :invalid_catalogue} = Catalogue.compose(invalid)
    end
  end

  for {id, field} <- [{"recipe-b", :to_version}, {"recipe-a", :from_version}] do
    test "changing #{field} requires renewed substitution approval" do
      input = Catalogue.example(snapshot())
      fallback = put_in(input.composition.forbidden, ["recipe-a"])
      [approval] = input.substitutions
      id = unquote(id)
      field = unquote(field)
      version = id <> "-2"
      revise = fn item -> if item.id == id, do: %{item | version: version}, else: item end
      changed = update_in(fallback.recipes, &Enum.map(&1, revise))
      changed = update_in(changed.composition.catalogue, &Enum.map(&1, revise))
      assert {:error, :invalid_catalogue} = Catalogue.compose(changed)

      # This table is pinned. Renewing only the relation cannot publish a new edition.
      renewed = Map.put(approval, field, version)

      assert {:error, :invalid_catalogue} =
               Catalogue.compose(%{changed | substitutions: [renewed]})

      assert {:error, :invalid_catalogue} =
               Catalogue.compose(%{fallback | substitutions: [renewed]})
    end
  end

  test "an explicit primary survives option reordering and rejects reverse approval" do
    input = Catalogue.example(snapshot())
    [forward] = input.substitutions

    reverse = %{
      forward
      | from: forward.to,
        from_version: forward.to_version,
        to: forward.from,
        to_version: forward.from_version
    }

    [slot | rest] = input.composition.slots

    swapped =
      put_in(input.composition.slots, [%{slot | options: Enum.reverse(slot.options)} | rest])

    assert {:ok, first} = Catalogue.compose(input)
    assert {:ok, ^first} = Catalogue.compose(swapped)
    assert {:error, :invalid_catalogue} = Catalogue.compose(%{swapped | substitutions: [reverse]})
  end

  test "hard exclusions take precedence and only approved equivalent substitutes are selectable" do
    input = Catalogue.example(snapshot())
    input = put_in(input.composition.forbidden, ["recipe-a"])
    assert {:ok, witness} = Catalogue.compose(input)
    assert Enum.all?(witness.result, &(&1.option == "recipe-b"))
    assert {:error, _} = Catalogue.compose(put_in(input.substitutions, []))

    [approval] = input.substitutions
    invalid = put_in(input.substitutions, [%{approval | equivalent: false}])
    assert {:error, :invalid_catalogue} = Catalogue.compose(invalid)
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
