defmodule FP005Lab.CompositionWell399 do
  @moduledoc false

  # A synthetic value witness only; it conveys no current-use authority.
  def compose(input) do
    with {:ok, basis} <- canonical_basis(input),
         {:ok, result} <- select(basis) do
      value = %{basis: basis, result: result}
      {:ok, Map.put(value, :digest, digest(value))}
    end
  end

  def bound?(witness, input), do: compose(input) === {:ok, witness}

  defp canonical_basis(
         %{
           pins: pins,
           input_version: input_version,
           protocol_version: protocol_version,
           catalogue_version: catalogue_version,
           locale_version: locale_version,
           locale: locale,
           forbidden: forbidden,
           preferred: preferred,
           slots: slots,
           catalogue: catalogue
         } = input
       )
       when map_size(input) == 10 do
    versions = [input_version, protocol_version, catalogue_version, locale_version, locale]

    if pins == %{
         input: input_version,
         protocol: protocol_version,
         catalogue: catalogue_version,
         locale: locale_version
       } and
         Enum.all?(versions, &token?/1) and unique_tokens?(forbidden) and
         unique_tokens?(preferred) and valid_slots?(slots) and valid_catalogue?(catalogue) do
      ids = Enum.map(catalogue, & &1.id)
      references = forbidden ++ preferred ++ Enum.flat_map(slots, & &1.options)

      if Enum.all?(references, &(&1 in ids)) do
        {:ok,
         %{
           input
           | forbidden: Enum.sort(forbidden),
             preferred: Enum.sort(preferred),
             slots:
               slots |> Enum.map(&%{&1 | options: Enum.sort(&1.options)}) |> Enum.sort_by(& &1.id),
             catalogue:
               catalogue
               |> Enum.map(&%{&1 | locales: Enum.sort(&1.locales)})
               |> Enum.sort_by(& &1.id)
         }}
      else
        {:error, :invalid_basis}
      end
    else
      {:error, :invalid_basis}
    end
  end

  defp canonical_basis(_), do: {:error, :invalid_basis}

  defp valid_slots?(slots) when is_list(slots) do
    Enum.all?(slots, fn
      %{id: id, options: options} = slot when map_size(slot) == 2 ->
        id in 1..7 and unique_tokens?(options) and options != []

      _ ->
        false
    end) and Enum.sort(Enum.map(slots, & &1.id)) == Enum.to_list(1..7)
  end

  defp valid_slots?(_), do: false

  defp valid_catalogue?(catalogue) when is_list(catalogue) and catalogue != [] do
    Enum.all?(catalogue, fn
      %{id: id, version: version, locales: locales} = item when map_size(item) == 3 ->
        token?(id) and token?(version) and unique_tokens?(locales) and locales != []

      _ ->
        false
    end) and unique_tokens?(Enum.map(catalogue, & &1.id))
  end

  defp valid_catalogue?(_), do: false

  defp unique_tokens?(values) when is_list(values),
    do: Enum.all?(values, &token?/1) and length(values) == length(Enum.uniq(values))

  defp unique_tokens?(_), do: false
  defp token?(value), do: is_binary(value) and String.valid?(value) and String.trim(value) != ""

  defp select(basis) do
    catalogue = Map.new(basis.catalogue, &{&1.id, &1})

    Enum.reduce_while(basis.slots, {:ok, []}, fn slot, {:ok, result} ->
      choice =
        slot.options
        |> Enum.map(&Map.fetch!(catalogue, &1))
        |> Enum.filter(&(&1.id not in basis.forbidden and basis.locale in &1.locales))
        |> Enum.sort_by(&{if(&1.id in basis.preferred, do: 0, else: 1), &1.id})
        |> List.first()

      if choice do
        {:cont, {:ok, [%{slot: slot.id, option: choice.id, version: choice.version} | result]}}
      else
        {:halt, {:error, :infeasible}}
      end
    end)
    |> case do
      {:ok, result} -> {:ok, Enum.reverse(result)}
      error -> error
    end
  end

  defp digest(value) do
    value
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
