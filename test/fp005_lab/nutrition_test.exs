defmodule FP005Lab.NutritionTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{Catalogue, Editorial, Nutrition}

  test "four-meal fixtures respect the same exclusions and include the complete shopping list" do
    input = Catalogue.example(Editorial.example())
    opts = %{unit: :kj, excluded_ingredients: ["apple"], meals: 4}
    assert {:ok, week} = Nutrition.compose(input, opts)
    assert Enum.all?(week.days, &(length(&1.meals) == 4))
    assert Enum.all?(week.days, &(&1.recipe == "recipe-b"))
    assert Enum.find(week.shopping, &(&1.id == "pear")).grams == 14 * 90
    refute Enum.any?(week.shopping, &(&1.id == "apple"))
    assert {:ok, three} = Nutrition.compose(input, %{opts | meals: 3})
    refute three.digest == week.digest
    assert {:error, _} = Nutrition.compose(input, %{opts | meals: 2})
    assert {:error, _} = Nutrition.compose(input, Map.put(opts, :fasting, true))
  end

  test "seven deterministic days have three bilingual meals and unit totals" do
    input = Catalogue.example(Editorial.example())
    assert {:ok, result} = Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: []})
    assert result == elem(Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: []}), 1)
    assert Enum.map(result.days, & &1.day) == Enum.to_list(1..7)

    assert Enum.all?(result.days, fn day ->
             length(day.meals) == 3 and
               day.energy.value == Enum.sum(Enum.map(day.meals, & &1.energy.value)) and
               Enum.all?(day.meals, &(is_binary(&1.name.en) and is_binary(&1.name.af)))
           end)

    assert {:ok, kj} = Nutrition.compose(input, %{unit: :kj, excluded_ingredients: []})
    assert hd(kj.days).energy.unit == :kj
    assert hd(kj.days).energy.value > hd(result.days).energy.value
  end

  test "display units preserve the selected bilingual meals and round each USDA fixture meal exactly" do
    input = Catalogue.example(Editorial.example())
    recipe_a = {"recipe-a", [169, 327, 221], [709, 1368, 925]}
    recipe_b = {"recipe-b", [143, 393, 267], [597, 1644, 1117]}

    for locale <- ["en", "af"],
        {excluded, odd, even} <- [
          {[], recipe_a, recipe_b},
          {["oats"], recipe_b, recipe_b}
        ] do
      localized = put_in(input.composition.locale, locale)

      assert {:ok, kcal} =
               Nutrition.compose(localized, %{unit: :kcal, excluded_ingredients: excluded})

      assert {:ok, kj} =
               Nutrition.compose(localized, %{unit: :kj, excluded_ingredients: excluded})

      assert Map.drop(kcal, [:days, :energy]) === Map.drop(kj, [:days, :energy])
      assert kcal.energy == %{unit: :kcal, value: Enum.sum_by(kcal.days, & &1.energy.value)}
      assert kj.energy == %{unit: :kj, value: Enum.sum_by(kj.days, & &1.energy.value)}

      assert Enum.map(kcal.days, & &1.day) == Enum.to_list(1..7)
      assert Enum.map(kj.days, & &1.day) == Enum.to_list(1..7)

      for {kcal_day, kj_day} <- Enum.zip(kcal.days, kj.days) do
        {recipe, kcal_values, kj_values} = if rem(kcal_day.day, 2) == 0, do: even, else: odd

        assert kcal_day.recipe == recipe
        assert Map.drop(kcal_day, [:energy, :meals]) === Map.drop(kj_day, [:energy, :meals])

        assert Enum.map(kcal_day.meals, &Map.delete(&1, :energy)) ===
                 Enum.map(kj_day.meals, &Map.delete(&1, :energy))

        assert Enum.map(kcal_day.meals, & &1.energy) ==
                 Enum.map(kcal_values, &%{unit: :kcal, value: &1})

        assert Enum.map(kj_day.meals, & &1.energy) ==
                 Enum.map(kj_values, &%{unit: :kj, value: &1})

        assert kcal_day.energy == %{unit: :kcal, value: Enum.sum(kcal_values)}
        assert kj_day.energy == %{unit: :kj, value: Enum.sum(kj_values)}
      end
    end
  end

  test "exclusions choose an approved substitute or report infeasibility" do
    input = Catalogue.example(Editorial.example())

    assert {:ok, result} =
             Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: ["oats"]})

    assert Enum.all?(result.days, &(&1.recipe == "recipe-b"))

    assert {:error, :infeasible} =
             Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: ["oats", "yogurt"]})
  end

  test "only exact approved fixture methods and meal versions can use the nutrition table" do
    base = Catalogue.example(Editorial.example())

    for candidate <- [
          put_in(base.goal.id, "fasting"),
          put_in(base.protocol.version, "unverified"),
          Map.update!(base, :goal, &Map.put(&1, :fasting, true)),
          %{
            base
            | recipes: Enum.map(base.recipes, &%{&1 | version: "other"}),
              composition: %{
                base.composition
                | catalogue: Enum.map(base.composition.catalogue, &%{&1 | version: "other"})
              }
          }
        ] do
      assert {:error, _} = Nutrition.compose(candidate, %{unit: :kj, excluded_ingredients: []})
    end

    assert {:error, _} = Nutrition.compose(base, %{unit: :kj, excluded_ingredients: ["unknown"]})
  end

  for {locale, alternate_locale} <- [{"en", "af"}, {"af", "en"}] do
    test "rotation keeps the original #{locale} week when the alternate is #{alternate_locale} only" do
      base = Catalogue.example(Editorial.example())
      [primary, alternate] = base.composition.catalogue

      catalogue = [primary, %{alternate | locales: [unquote(alternate_locale)]}]

      input =
        put_in(base.composition, %{
          base.composition
          | locale: unquote(locale),
            catalogue: catalogue
        })

      # Generic selection can omit the alternate. The paid catalogue still needs both locales.
      slots = Enum.map(input.composition.slots, &Map.delete(&1, :primary))

      assert {:ok, original} =
               FP005Lab.CompositionWell399.compose(%{input.composition | slots: slots})

      assert Enum.map(original.result, & &1.option) == List.duplicate(primary.id, 7)
      assert {:error, :invalid_catalogue} = Catalogue.compose(input)

      assert {:error, :invalid_fixture} =
               Nutrition.compose(input, %{unit: :kj, excluded_ingredients: []})

      approved = put_in(base.composition.forbidden, [alternate.id])
      approved = put_in(approved.composition.locale, unquote(locale))
      assert {:ok, week} = Nutrition.compose(approved, %{unit: :kj, excluded_ingredients: []})
      assert week.result == original.result
      assert Enum.map(week.days, & &1.recipe) == List.duplicate(primary.id, 7)
    end
  end

  test "seven days rotate approved meal sets, preserving exclusions and bilingual instructions" do
    base = Catalogue.example(Editorial.example())
    assert {:ok, week} = Nutrition.compose(base, %{unit: :kj, excluded_ingredients: []})
    assert length(Enum.uniq_by(week.days, & &1.recipe)) == 2

    assert Enum.all?(week.days, fn day ->
             Enum.all?(day.meals, fn meal -> meal.method.en != "" and meal.method.af != "" end)
           end)
  end

  test "exact constraints survive rotation and equivalent display projections" do
    input = Catalogue.example(Editorial.example())
    opts = %{unit: :kcal, excluded_ingredients: ["apple", "oats"]}
    assert {:ok, a} = Nutrition.compose(input, opts)

    assert {:ok, b} =
             Nutrition.compose(put_in(input.composition.locale, "af"), %{
               unit: :kj,
               excluded_ingredients: ["oats", "apple"]
             })

    assert a.digest == b.digest
    assert a.provenance == b.provenance
    assert {:ok, c} = Nutrition.compose(input, %{opts | excluded_ingredients: ["apple"]})
    assert a.days == c.days
    refute a.digest == c.digest

    for day <- a.days,
        meal <- day.meals,
        id <- meal.ingredients,
        do: refute(id in opts.excluded_ingredients)

    assert {:error, _} =
             Nutrition.compose(input, %{opts | excluded_ingredients: ["apple", "apple"]})

    assert {:error, _} =
             Nutrition.compose(
               put_in(input.composition.forbidden, ["recipe-a", "recipe-a"]),
               opts
             )
  end

  test "each ingredient has a bilingual measured portion and totals sum rounded meals" do
    input = Catalogue.example(Editorial.example())

    for unit <- [:kcal, :kj] do
      assert {:ok, week} = Nutrition.compose(input, %{unit: unit, excluded_ingredients: []})
      assert week.energy == %{unit: unit, value: Enum.sum_by(week.days, & &1.energy.value)}

      for day <- week.days do
        expected =
          case {day.recipe, unit} do
            {"recipe-a", :kcal} -> [169, 327, 221]
            {"recipe-a", :kj} -> [709, 1368, 925]
            {"recipe-b", :kcal} -> [143, 393, 267]
            {"recipe-b", :kj} -> [597, 1644, 1117]
          end

        assert Enum.map(day.meals, & &1.energy.value) == expected

        for meal <- day.meals do
          assert Enum.map(meal.portions, & &1.id) == meal.ingredients

          for p <- meal.portions do
            assert p.grams > 0
            assert p.en != "" and p.af != ""
          end
        end
      end
    end
  end

  test "only selected rows are pinned and missing facts cannot fall back to the menu" do
    input = Catalogue.example(Editorial.example())
    opts = %{unit: :kcal, excluded_ingredients: ["apple"]}
    foods = FP005Lab.FoodSource.menu()
    selected = Map.take(foods, ~w(yogurt pear chicken rice lentils carrots))
    assert {:ok, week} = Nutrition.compose(input, opts, foods)
    assert week.provenance.foods == selected
    assert {:ok, ^week} = Nutrition.compose(input, opts, selected)
    assert {:error, _} = Nutrition.compose(input, opts, Map.delete(selected, "rice"))

    assert {:error, _} =
             Nutrition.compose(input, opts, Map.put(selected, "chicken", foods["raw_chicken"]))

    assert {:error, _} =
             Nutrition.compose(input, opts, put_in(selected, ["rice", "nutrients", "fat"], nil))

    assert {:ok, changed} =
             Nutrition.compose(input, opts, put_in(selected, ["rice", "name"], "changed"))

    refute changed.digest == week.digest
  end

  test "the soup splits one cooked batch and pins its serving share" do
    input = Catalogue.example(Editorial.example())
    assert {:ok, week} = Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: ["oats"]})
    soup = List.last(hd(week.days).meals)
    assert soup.batch == %{portions: 2, cooked_grams: 600, serving_grams: 300}
    assert Decimal.equal?(soup.nutrients.kcal, 267)
    assert Enum.find(week.shopping, &(&1.id == "lentils")).grams == 1400
  end

  test "projection uses unrounded meal kcal and preserves exact day and week macros" do
    input = Catalogue.example(Editorial.example())
    opts = %{unit: :kcal, excluded_ingredients: ["apple"]}

    foods =
      Map.new(~w(yogurt pear chicken rice lentils carrots), fn id ->
        {id,
         %{
           "ingredient" => id,
           "nutrients" => %{
             "kcal" => "1",
             "protein" => "2",
             "fat" => "0",
             "carbs" => "3",
             "kj" => "100"
           }
         }}
      end)

    assert {:ok, week} = Nutrition.compose(input, opts, foods)
    day = hd(week.days)
    meal = hd(day.meals)
    assert Decimal.equal?(meal.nutrients.kcal, Decimal.new("2.4"))
    assert Decimal.equal?(meal.nutrients.protein, Decimal.new("4.8"))
    assert Decimal.equal?(day.nutrients.carbs, Decimal.new("24.3"))
    assert Decimal.equal?(week.nutrients.protein, Decimal.new("113.4"))
    assert Decimal.equal?(week.nutrients.fat, 0)
    assert meal.energy.value == 2
    kj = Nutrition.project(week, :kj)
    assert hd(hd(kj.days).meals).energy.value == 10
    assert kj.digest == week.digest
    assert Nutrition.project(kj, :kcal) == week
  end

  test "rotation preserves the authored primary and only delivers an exact approved recipe" do
    fixture = Catalogue.example(Editorial.example())
    primary = %{id: "recipe-a", version: "recipe-a-1"}
    opts = %{unit: :kj, excluded_ingredients: [], meals: 4}

    for preference <- [["recipe-a"], ["recipe-b"]] do
      input = put_in(fixture.composition.preferred, preference)
      assert {:ok, week} = Nutrition.compose(input, opts)

      assert Enum.all?(week.provenance.basis.slots, &(Map.get(&1, :primary) == primary))

      assert MapSet.new(Enum.map(week.days, &{&1.recipe, &1.version})) ==
               MapSet.new([{"recipe-a", "recipe-a-1"}, {"recipe-b", "recipe-b-1"}])

      reordered =
        update_in(input.composition.slots, fn slots ->
          Enum.map(Enum.reverse(slots), &%{&1 | options: Enum.reverse(&1.options)})
        end)

      assert {:ok, ^week} = Nutrition.compose(reordered, opts)
    end
  end

  test "a matching recipe ID with another edition cannot use the nutrition table" do
    base = Catalogue.example(Editorial.example())

    candidate = %{
      base
      | recipes: Enum.map(base.recipes, &%{&1 | version: "other"}),
        composition: %{
          base.composition
          | catalogue: Enum.map(base.composition.catalogue, &%{&1 | version: "other"})
        }
    }

    assert {:error, :invalid_fixture} =
             Nutrition.compose(candidate, %{unit: :kj, excluded_ingredients: []})
  end
end
