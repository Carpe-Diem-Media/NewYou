defmodule NewYou.Temperament.CandidatePackage do
  @moduledoc false

  # A closed, synthetic requirement basis. No uploaded rule, locale, weight
  # or publisher flag can select another interpretation of this subject.
  @policy %{
    "normalization" => "synthetic-share-v1",
    "order" => "synthetic-groups-v1",
    "tie" => "unresolved",
    "mask" => "disabled",
    "presentation" => "fixed",
    "vectors" => "neutral-v1",
    "interpretation" => "none"
  }
  @axes ~w(a b c d)
  @invalid {:error, :invalid_candidate}

  @spec validate(term()) :: {:ok, String.t()} | {:error, :invalid_candidate}
  def validate(
        %{
          "source" => "neutral-test-v1",
          "requirements" => ~w(methodology content en af editorial),
          "version" => version,
          "policy" => @policy,
          "questions" => questions,
          "scored" => order,
          "en" => en,
          "af" => af,
          "tie_breaks" => [],
          "distance_thresholds" => []
        } = subject
      )
      when map_size(subject) == 10 and is_integer(version) and version in 1..2_147_483_647 and
             map_size(questions) in 1..128 and map_size(en) == map_size(questions) and
             map_size(af) == map_size(questions) do
    if subject["policy"] === @policy and ordered?(order, questions) and
         Enum.all?(questions, fn {id, q} -> question?(q, en[id], af[id]) end) do
      {:ok,
       :crypto.hash(:sha256, :erlang.term_to_binary(subject, [:deterministic]))
       |> Base.encode16(case: :lower)}
    else
      @invalid
    end
  end

  def validate(_), do: @invalid

  # Consume at most the bounded set of questions, including on oversized input.
  defp ordered?([], remaining), do: map_size(remaining) == 0

  defp ordered?([id | rest], remaining) when is_map_key(remaining, id),
    do: identifier?(id) and ordered?(rest, Map.delete(remaining, id))

  defp ordered?(_, _), do: false

  defp question?(%{"weight" => 1, "options" => options} = q, en, af)
       when map_size(q) == 2 and map_size(options) == 4 do
    Enum.all?(options, &option?/1) and
      options |> Map.values() |> Enum.flat_map(&Map.keys(&1["contributions"])) |> Enum.sort() ==
        @axes and
      length(Enum.uniq_by(options, fn {_, o} -> o["meaning"] end)) == 4 and
      variant?(en, options) and variant?(af, options)
  end

  defp question?(_, _, _), do: false

  defp option?({id, %{"weight" => 1, "meaning" => meaning, "contributions" => points} = option})
       when map_size(option) == 3 and map_size(points) == 1 do
    identifier?(id) and identifier?(meaning) and Enum.any?(@axes, &(points[&1] === 1))
  end

  defp option?(_), do: false

  defp variant?(%{"text" => text, "options" => labels} = variant, options)
       when map_size(variant) == 2 and map_size(labels) == 4 do
    text?(text) and
      Enum.all?(options, fn {id, %{"meaning" => meaning}} ->
        case labels[id] do
          %{"text" => label, "meaning" => ^meaning} = row when map_size(row) == 2 -> text?(label)
          _ -> false
        end
      end)
  end

  defp variant?(_, _), do: false

  defp identifier?(v),
    do: is_binary(v) and byte_size(v) in 1..48 and Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, v)

  defp text?(v),
    do:
      is_binary(v) and byte_size(v) in 1..1024 and String.valid?(v) and
        not String.contains?(v, <<0>>) and String.trim(v) != ""
end
