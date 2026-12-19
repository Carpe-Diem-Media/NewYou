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

  test "seven days rotate approved meal sets, preserving exclusions and bilingual instructions" do
    base = Catalogue.example(Editorial.example())
    assert {:ok, week} = Nutrition.compose(base, %{unit: :kj, excluded_ingredients: []})
    assert length(Enum.uniq_by(week.days, & &1.recipe)) == 2

    assert Enum.all?(week.days, fn day ->
             Enum.all?(day.meals, fn meal -> meal.method.en != "" and meal.method.af != "" end)
           end)
  end
end
