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
        ingredients: ["oats", "apple"],
        kcal: 300
      },
      %{
        name: %{en: "Rice and beans", af: "Rys en bone"},
        ingredients: ["rice", "beans"],
        kcal: 350
      },
      %{
        name: %{en: "Potato and carrots", af: "Aartappel en wortels"},
        ingredients: ["potato", "carrots"],
        kcal: 280
      }
    ],
    "recipe-b" => [
      %{
        name: %{en: "Yogurt and pear", af: "Jogurt en peer"},
        ingredients: ["yogurt", "pear"],
        kcal: 260
      },
      %{
        name: %{en: "Chicken and rice", af: "Hoender en rys"},
        ingredients: ["chicken", "rice"],
        kcal: 410
      },
      %{
        name: %{en: "Lentil soup", af: "Lensiesop"},
        ingredients: ["lentils", "carrots"],
        kcal: 310
      }
    ]
  }

  def compose(%{composition: composition} = input, %{unit: unit, excluded_ingredients: excluded})
      when unit in [:kj, :kcal] and is_list(excluded) do
    if Enum.all?(excluded, &is_binary/1) and valid_fixtures?(composition) do
      blocked =
        for {id, meals} <- @meals,
            Enum.any?(composition.catalogue, &(Map.get(&1, :id) == id)),
            Enum.any?(meals, fn meal -> Enum.any?(meal.ingredients, &(&1 in excluded)) end),
            do: id

      forbidden = Enum.uniq(composition.forbidden ++ blocked) |> Enum.sort()
      constrained = put_in(input.composition.forbidden, forbidden)

      with {:ok, result} <- Catalogue.compose(constrained) do
        days =
          Enum.map(result.result, fn selection ->
            meals =
              Map.fetch!(@meals, selection.option)
              |> Enum.map(fn meal ->
                energy = if unit == :kcal, do: meal.kcal, else: round(meal.kcal * 4.184)

                %{
                  name: meal.name,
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
          end)

        {:ok, Map.put(result, :days, days)}
      end
    else
      {:error, :invalid_fixture}
    end
  end

  def compose(_, _), do: {:error, :invalid_fixture}

  defp valid_fixtures?(%{catalogue: catalogue, forbidden: forbidden})
       when is_list(catalogue) and is_list(forbidden) do
    Enum.all?(catalogue, fn item -> is_map(item) and Map.has_key?(@meals, Map.get(item, :id)) end)
  end

  defp valid_fixtures?(_), do: false
end
