defmodule FP005Lab.Nutrition do
  @moduledoc """
  Fictional meal fixtures for the FP-005 lab. Values are illustrative and do
  not constitute dietary or clinical guidance.
  """
  alias FP005Lab.Catalogue

  @meals %{
    "recipe-a" => [
      %{
        name: %{en: "Oats and apple", af: "Hawermout en appel"},
        method: %{
          en: "Stir diced apple into prepared oats.",
          af: "Roer appelblokkies by die voorbereide hawermout."
        },
        ingredients: ["oats", "apple"],
        kcal: 300
      },
      %{
        name: %{en: "Rice and beans", af: "Rys en bone"},
        method: %{en: "Combine cooked rice and cooked beans.", af: "Meng gaar rys en gaar bone."},
        ingredients: ["rice", "beans"],
        kcal: 350
      },
      %{
        name: %{en: "Potato and carrots", af: "Aartappel en wortels"},
        method: %{
          en: "Serve the cooked carrots with the baked potato.",
          af: "Bedien die gaar wortels saam met die gebakte aartappel."
        },
        ingredients: ["potato", "carrots"],
        kcal: 280
      }
    ],
    "recipe-b" => [
      %{
        name: %{en: "Yogurt and pear", af: "Jogurt en peer"},
        method: %{en: "Top the yogurt with sliced pear.", af: "Sit skyfies peer op die jogurt."},
        ingredients: ["yogurt", "pear"],
        kcal: 260
      },
      %{
        name: %{en: "Chicken and rice", af: "Hoender en rys"},
        method: %{
          en: "Serve fully cooked chicken over cooked rice.",
          af: "Bedien die deurgaar hoender op gaar rys."
        },
        ingredients: ["chicken", "rice"],
        kcal: 410
      },
      %{
        name: %{en: "Lentil soup", af: "Lensiesop"},
        method: %{
          en:
            "Blend the cooked lentils, their cooking water and the cooked carrots until smooth. Serve in a bowl.",
          af:
            "Verwerk die gaar lensies, hul kookwater en die gaar wortels tot glad. Bedien in ’n bak."
        },
        ingredients: ["lentils", "carrots"],
        kcal: 310
      }
    ]
  }

  @fourth %{
    "recipe-a" => %{
      name: %{en: "Apple slices", af: "Appelskyfies"},
      method: %{en: "Slice the apple and serve.", af: "Sny die appel in skywe en bedien."},
      ingredients: ["apple"],
      kcal: 45
    },
    "recipe-b" => %{
      name: %{en: "Pear slices", af: "Peerskyfies"},
      method: %{en: "Slice the pear and serve.", af: "Sny die peer in skywe en bedien."},
      ingredients: ["pear"],
      kcal: 50
    }
  }

  @portions %{
    "oats" => %{grams: 180, en: "prepared oats", af: "voorbereide hawermout"},
    "apple" => %{grams: 80, en: "diced apple", af: "appelblokkies"},
    "rice" => %{grams: 150, en: "cooked rice", af: "gaar rys"},
    "beans" => %{grams: 100, en: "cooked beans", af: "gaar bone"},
    "potato" => %{grams: 200, en: "baked potato", af: "gebakte aartappel"},
    "carrots" => %{grams: 100, en: "cooked carrots", af: "gaar wortels"},
    "yogurt" => %{grams: 150, en: "yogurt", af: "jogurt"},
    "pear" => %{grams: 90, en: "sliced pear", af: "peerskyfies"},
    "chicken" => %{grams: 120, en: "fully cooked chicken", af: "deurgaar hoender"},
    "lentils" => %{
      grams: 200,
      en: "cooked lentils in cooking water",
      af: "gaar lensies in kookwater"
    }
  }

  def compose(input, %{unit: unit, excluded_ingredients: excluded} = opts)
      when unit in [:kj, :kcal] and is_list(excluded) do
    count = Map.get(opts, :meals, 3)

    with true <- count in [3, 4] and Map.drop(opts, [:unit, :excluded_ingredients, :meals]) == %{},
         true <-
           Enum.uniq(excluded) == excluded and Enum.all?(excluded, &Map.has_key?(@portions, &1)),
         {:ok, original} <- Catalogue.compose(input) do
      sets = meal_sets(count)
      blocked = for {id, meals} <- sets, Enum.any?(meals, &excluded?(&1, excluded)), do: id
      forbidden = Enum.uniq(input.composition.forbidden ++ blocked)
      constrained = put_in(input.composition.forbidden, forbidden)

      with {:ok, result} <- Catalogue.compose(rotate(constrained)) do
        days = Enum.map(result.result, &compose_day(&1, unit, sets))

        provenance =
          %{original.provenance | result: result.result}
          |> Map.merge(%{
            excluded_ingredients: Enum.sort(excluded),
            meals: sets,
            portions: @portions
          })

        {:ok,
         %{result | provenance: provenance, digest: Catalogue.digest(provenance)}
         |> Map.merge(%{days: days, shopping: shopping(days), energy: total(days, unit)})}
      end
    else
      false -> {:error, :invalid_fixture}
      {:error, :invalid_catalogue} -> {:error, :invalid_fixture}
      {:error, _} = error -> error
    end
  end

  def compose(_, _), do: {:error, :invalid_fixture}

  defp meal_sets(3), do: @meals
  defp meal_sets(4), do: Map.new(@meals, fn {id, meals} -> {id, meals ++ [@fourth[id]]} end)

  # Vary only the two approved fixture sets. Validate original substitutions
  # before narrowing any slot so an invalid alternative cannot disappear.
  defp rotate(input) do
    %{preferred: preferred, forbidden: forbidden, catalogue: catalogue, locale: locale} =
      input.composition

    other = if preferred == ["recipe-b"], do: "recipe-a", else: "recipe-b"

    eligible? =
      other not in forbidden and Enum.any?(catalogue, &(&1.id == other and locale in &1.locales))

    slots =
      Enum.map(input.composition.slots, fn slot ->
        if eligible? and rem(slot.id, 2) == 0 and other in slot.options,
          do: %{slot | options: [other]},
          else: slot
      end)

    put_in(input.composition.slots, slots)
  end

  defp excluded?(meal, excluded), do: Enum.any?(meal.ingredients, &(&1 in excluded))

  defp shopping(days) do
    for day <- days, meal <- day.meals, p <- meal.portions, reduce: %{} do
      items -> Map.update(items, p.id, p, &%{&1 | grams: &1.grams + p.grams})
    end
    |> Map.values()
    |> Enum.sort_by(& &1.id)
  end

  defp compose_day(selection, unit, sets) do
    meals =
      Map.fetch!(sets, selection.option)
      |> Enum.map(fn meal ->
        energy = if unit == :kcal, do: meal.kcal, else: round(meal.kcal * 4.184)

        %{
          name: meal.name,
          method: meal.method,
          ingredients: meal.ingredients,
          portions: Enum.map(meal.ingredients, &Map.put(Map.fetch!(@portions, &1), :id, &1)),
          energy: %{value: energy, unit: unit}
        }
      end)

    %{
      day: selection.slot,
      recipe: selection.option,
      version: selection.version,
      meals: meals,
      energy: total(meals, unit)
    }
  end

  defp total(items, unit), do: %{value: Enum.sum_by(items, & &1.energy.value), unit: unit}
end
