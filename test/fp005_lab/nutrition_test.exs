defmodule FP005Lab.NutritionTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{Catalogue, Editorial, Nutrition}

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

  test "display units preserve the selected bilingual meals and round each fictional meal exactly" do
    input = Catalogue.example(Editorial.example())
    recipe_a = {"recipe-a", [300, 350, 280], [1255, 1464, 1172]}
    recipe_b = {"recipe-b", [260, 410, 310], [1088, 1715, 1297]}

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

      assert Map.delete(kcal, :days) === Map.delete(kj, :days)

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

      slots = Enum.map(input.composition.slots, &Map.delete(&1, :primary))

      assert {:ok, original} =
               FP005Lab.CompositionWell399.compose(%{input.composition | slots: slots})

      assert Enum.map(original.result, & &1.option) == List.duplicate(primary.id, 7)
      assert {:error, :invalid_catalogue} = Catalogue.compose(input)

      assert {:error, :invalid_catalogue} =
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
