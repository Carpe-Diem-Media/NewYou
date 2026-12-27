defmodule FP005Lab.RecipeMath do
  @moduledoc """
  Per-100-g edible food calculations in the preparation state of the source row.
  Yield divides an already calculated batch. It never adjusts nutrient retention.
  """
  alias Decimal, as: D
  @fields [:kcal, :protein, :carbs, :fat]
  @invalid {:error, :invalid_nutrition}

  def measure(%{"measures" => measures}, label, count)
      when is_list(measures) and is_binary(label) and label != "" do
    with [%{"grams" => weight}] <- Enum.filter(measures, &match?(%{"label" => ^label}, &1)),
         {:ok, grams} <- positive(weight),
         {:ok, quantity} <- positive(count) do
      {:ok, D.mult(grams, quantity)}
    else
      _ -> @invalid
    end
  end

  def measure(_, _, _), do: @invalid

  def batch([_ | _] = portions) do
    Enum.reduce_while(portions, {:ok, Map.new(@fields, &{&1, D.new(0)})}, fn portion,
                                                                             {:ok, acc} ->
      case ingredient(portion) do
        {:ok, nutrients} -> {:cont, {:ok, add(acc, nutrients)}}
        error -> {:halt, error}
      end
    end)
  end

  def batch(_), do: @invalid

  defp ingredient({food, {:measure, label, quantity}}) do
    with {:ok, grams} <- measure(food, label, quantity), do: ingredient({food, grams})
  end

  defp ingredient({%{"nutrients" => facts}, weight}) when is_map(facts) do
    with {:ok, grams} <- positive(weight), do: contribution(facts, grams)
  end

  defp ingredient(_), do: @invalid

  defp contribution(facts, grams) do
    Enum.reduce_while(@fields, {:ok, %{}}, fn key, {:ok, acc} ->
      case number(facts[Atom.to_string(key)]) do
        {:ok, value} ->
          contribution = value |> D.mult(grams) |> D.div(100)
          {:cont, {:ok, Map.put(acc, key, contribution)}}

        error ->
          {:halt, error}
      end
    end)
  end

  def serving(batch, yield_grams, serving_grams) do
    with {:ok, weight} <- positive(yield_grams),
         {:ok, portion} <- positive(serving_grams),
         true <- D.lte?(portion, weight) do
      {:ok,
       Map.new(batch, fn {key, value} -> {key, value |> D.mult(portion) |> D.div(weight)} end)}
    else
      _ -> @invalid
    end
  end

  def sum([first | rest]), do: Enum.reduce(rest, first, &add/2)
  defp add(a, b), do: Map.merge(a, b, fn _, x, y -> D.add(x, y) end)

  def display(kcal, unit) do
    value =
      case unit do
        :kcal -> kcal
        :kj -> D.mult(kcal, D.new("4.184"))
      end

    %{unit: unit, value: value |> D.round(0, :half_up) |> D.to_integer()}
  end

  defp positive(value) do
    with {:ok, n} <- number(value), true <- D.positive?(n) do
      {:ok, n}
    else
      _ -> @invalid
    end
  end

  defp number(value) when is_integer(value) or is_binary(value) or is_struct(value, D) do
    with {:ok, n} <- D.cast(value), false <- D.nan?(n) or D.inf?(n) or D.negative?(n) do
      {:ok, n}
    else
      _ -> @invalid
    end
  end

  defp number(_), do: @invalid
end
