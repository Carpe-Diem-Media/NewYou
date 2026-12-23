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

    for locale <- ["en", "af"],
        {excluded, recipe, kcal_values, kj_values} <- [
          {[], "recipe-a", [300, 350, 280], [1255, 1464, 1172]},
          {["oats"], "recipe-b", [260, 410, 310], [1088, 1715, 1297]}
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
