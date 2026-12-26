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
          en: "Blend the cooked lentils and carrots.",
          af: "Verwerk die gaar lensies en wortels saam."
        },
        ingredients: ["lentils", "carrots"],
        kcal: 310
      }
    ]
  }

  @method %{version: "protocol-1", approved: true}
  @goal %{id: "fictional-goal", protocol_version: "protocol-1", approved: true}
  @ingredients @meals
               |> Map.values()
               |> List.flatten()
               |> Enum.flat_map(& &1.ingredients)
               |> Enum.uniq()

  def compose(%{composition: composition, protocol: method, goal: goal} = input, %{
        unit: unit,
        excluded_ingredients: excluded
      })
      when unit in [:kj, :kcal] and is_list(excluded) and method == @method and goal == @goal do
    if Enum.all?(excluded, &(&1 in @ingredients)) and valid_fixtures?(composition) do
      blocked =
        for {id, meals} <- @meals,
            Enum.any?(composition.catalogue, &(Map.get(&1, :id) == id)),
            Enum.any?(meals, &excluded?(&1, excluded)),
            do: id

      forbidden = Enum.uniq(composition.forbidden ++ blocked) |> Enum.sort()
      constrained = put_in(input.composition.forbidden, forbidden)

      with {:ok, _} <- Catalogue.compose(constrained),
           {:ok, result} <- Catalogue.compose(rotate(constrained)) do
        days = Enum.map(result.result, &compose_day(&1, unit))

        {:ok, Map.put(result, :days, days)}
      end
    else
      {:error, :invalid_fixture}
    end
  end

  def compose(_, _), do: {:error, :invalid_fixture}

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

  defp compose_day(selection, unit) do
    meals =
      Map.fetch!(@meals, selection.option)
      |> Enum.map(fn meal ->
        energy = if unit == :kcal, do: meal.kcal, else: round(meal.kcal * 4.184)

        %{
          name: meal.name,
          method: meal.method,
          ingredients: meal.ingredients,
          energy: %{value: energy, unit: unit}
        }
      end)

    %{
      day: selection.slot,
      recipe: selection.option,
      version: selection.version,
      meals: meals,
      energy: %{value: Enum.sum(Enum.map(meals, & &1.energy.value)), unit: unit}
    }
  end

  defp valid_fixtures?(%{catalogue: catalogue, forbidden: forbidden})
       when is_list(catalogue) and is_list(forbidden) do
    Enum.all?(catalogue, fn item ->
      is_map(item) and Map.has_key?(@meals, Map.get(item, :id)) and
        Map.get(item, :version) == item.id <> "-1"
    end)
  end

  defp valid_fixtures?(_), do: false
end
