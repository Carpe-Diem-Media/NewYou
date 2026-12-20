defmodule FP005Lab.RecipeMathTest do
  use ExUnit.Case, async: true
  alias FP005Lab.RecipeMath

  @menu Path.join(__DIR__, "usda_menu.json")
        |> File.read!()
        |> JSON.decode!()
        |> Map.new(&{&1["ingredient"], &1})
  @chicken Map.fetch!(@menu, "raw_chicken")
  @avocado Map.fetch!(@menu, "avocado")

  test "SR Legacy chicken and avocado retain unrounded batch nutrients and serving share" do
    assert {:ok, batch} = RecipeMath.batch([{@chicken, 150}, {@avocado, 50}])

    for {key, value} <- [kcal: "260", protein: "34.75", carbs: "4.265", fat: "11.26"] do
      assert Decimal.equal?(batch[key], Decimal.new(value))
    end

    assert {:ok, serving} = RecipeMath.serving(batch, 180, 45)
    assert Decimal.equal?(serving.kcal, 65)
    assert Decimal.equal?(serving.carbs, Decimal.new("1.06625"))

    for {yield, grams} <- [{0, 1}, {100, 0}, {100, 101}, {nil, 1}] do
      assert {:error, _} = RecipeMath.serving(batch, yield, grams)
    end
  end

  test "a household amount requires one matching measured factor on this food" do
    assert {:ok, grams} = RecipeMath.measure(@avocado, "1 cup, cubes", "0.5")
    assert Decimal.equal?(grams, 75)
    assert {:ok, batch} = RecipeMath.batch([{@avocado, {:measure, "1 cup, cubes", "0.5"}}])
    assert Decimal.equal?(batch.kcal, 120)
    assert {:ok, sliced} = RecipeMath.batch([{@avocado, {:measure, "1 cup, sliced", 1}}])
    assert Decimal.equal?(sliced.kcal, Decimal.new("233.6"))
    assert {:error, _} = RecipeMath.batch([{@avocado, {:measure, "1 cup", 1}}])

    for row <- [
          @chicken,
          %{"measures" => []},
          %{"measures" => List.duplicate(hd(@avocado["measures"]), 2)},
          %{"measures" => [%{"label" => "1 cup, cubes", "grams" => "0"}]}
        ] do
      assert {:error, _} = RecipeMath.measure(row, "1 cup, cubes", 1)
    end
  end

  test "zero is known while missing, negative or nonfinite facts invalidate a batch" do
    assert {:ok, facts} = RecipeMath.batch([{@chicken, 100}])
    assert Decimal.equal?(facts.carbs, 0)

    for value <- [nil, "-1", "NaN", "Infinity", "bad"] do
      assert {:error, _} =
               RecipeMath.batch([
                 {@avocado, 50},
                 {put_in(@chicken, ["nutrients", "carbs"], value), 100}
               ])
    end

    for portions <- [[], [{@avocado, 0}], [{nil, 100}], [{@chicken, -5}]] do
      assert {:error, _} = RecipeMath.batch(portions)
    end
  end
end
