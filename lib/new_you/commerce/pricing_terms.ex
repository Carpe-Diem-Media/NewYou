defmodule NewYou.Commerce.PricingTerms do
  @moduledoc false
  @amounts ~w(amount_minor assessment_list_minor assessment_discount_minor plan_list_minor plan_discount_minor)a
  @products %{"plan" => :plan, "assessment" => :assessment, "bundle" => :bundle}
  @max 9_223_372_036_854_775_807

  @spec parse(term()) ::
          {:ok, map()} | {:error, :invalid_terms | :invalid_discount | :invalid_allocation}
  def parse(%{"product" => name, "currency" => "ZAR"} = input) when map_size(input) == 7 do
    product = @products[name]
    amounts = Map.new(@amounts, &{&1, minor(input[Atom.to_string(&1)])})

    cond do
      not Enum.all?(amounts, fn {_, n} -> is_integer(n) and n <= @max end) or
          amounts.amount_minor == 0 ->
        {:error, :invalid_terms}

      invalid_discount?(amounts.plan_list_minor, amounts.plan_discount_minor) or
          invalid_discount?(amounts.assessment_list_minor, amounts.assessment_discount_minor) ->
        {:error, :invalid_discount}

      valid?(product, amounts) ->
        {:ok, Map.merge(amounts, %{product: product, currency: "ZAR"})}

      product == :bundle ->
        {:error, :invalid_allocation}

      true ->
        {:error, :invalid_terms}
    end
  end

  def parse(_), do: {:error, :invalid_terms}

  defp invalid_discount?(0, 0), do: false
  defp invalid_discount?(list, discount), do: discount >= list

  defp minor(n) when is_integer(n) and n >= 0, do: n

  defp minor(n) when is_binary(n) and byte_size(n) in 1..19 do
    if String.match?(n, ~r/\A[0-9]+\z/), do: String.to_integer(n)
  end

  defp minor(_), do: nil

  defp valid?(product, terms) do
    plan = terms.plan_list_minor - terms.plan_discount_minor
    assessment = terms.assessment_list_minor - terms.assessment_discount_minor
    list = terms.plan_list_minor + terms.assessment_list_minor

    list <= @max and terms.amount_minor == plan + assessment and
      components?(product, plan, assessment, list, terms)
  end

  defp components?(:bundle, plan, assessment, list, terms),
    do: plan > 0 and assessment > 0 and list > terms.amount_minor

  defp components?(:plan, plan, 0, _, %{assessment_list_minor: 0}), do: plan > 0
  defp components?(:assessment, 0, assessment, _, %{plan_list_minor: 0}), do: assessment > 0
  defp components?(_, _, _, _, _), do: false

  @spec version(map()) :: map()
  def version(terms) do
    id = Ecto.UUID.generate()
    discounted = terms.plan_discount_minor + terms.assessment_discount_minor > 0

    Map.merge(terms, %{
      id: id,
      price_version: "pricing-" <> id,
      allocation_version: if(terms.product == :bundle, do: Ecto.UUID.generate()),
      promotion_version: if(discounted, do: Ecto.UUID.generate())
    })
  end
end
