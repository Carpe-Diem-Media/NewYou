if Mix.env() == :test do
  defmodule NewYou.Temperament.AssessmentReportContract do
    @moduledoc """
    Structural contract for future complete paid report preparation. This
    does not establish Content approval, report persistence, delivery, or
    rights. The owning Content interface must resolve and revalidate the
    exact trusted section/version references before an actual report is built.
    """

    @content_sections ~w(strengths vulnerabilities stress_response eating_and_health_patterns
      communication_style practical_health_strategies faith_reflection next_recommended_product
      limitations_and_disclaimer)
    @denied {:error, :unavailable}

    @doc """
    Construct an inert candidate descriptor from the original result,
    a supplied exact report content binding and a generation date. Incomplete,
    misplaced or unbound section references never constitute a complete shape.
    No interpretation text or clinical recommendation is generated.
    """
    @spec describe(term(), term(), term()) :: {:ok, map()} | {:error, :unavailable}
    def describe(
          %{
            id: result_id,
            candidate_version: assessment_version,
            method_version: scoring_version,
            locale: locale,
            projection: %{"raw" => raw, "fractions" => fractions, "rank_groups" => groups}
          },
          %{
            locale: locale,
            language_version: language,
            interpretation_content_version: interpretation,
            section_refs: refs
          } = scope,
          %Date{} = generated
        )
        when map_size(scope) == 4 and locale in ["en", "af"] do
      with true <-
             identifier?(result_id) and version?(assessment_version) and version?(scoring_version),
           true <- identifier?(language) and identifier?(interpretation),
           true <- valid_date?(generated),
           true <- valid_refs?(refs, locale, language, interpretation),
           true <- valid_groups?(groups, raw, fractions) do
        sections =
          Map.merge(refs, %{
            "primary_temperament" => rank(List.first(groups)),
            "secondary_temperament" => rank(Enum.at(groups, 1), List.first(groups)),
            "exact_score_breakdown" => %{
              "raw" => raw,
              "fractions" => fractions,
              "rank_groups" => groups
            }
          })

        {:ok,
         %{
           result_ref: result_id,
           assessment_version: assessment_version,
           scoring_version: scoring_version,
           locale: locale,
           language_version: language,
           interpretation_content_version: interpretation,
           generated_on: generated,
           sections: sections
         }}
      else
        _ -> @denied
      end
    end

    def describe(_, _, _), do: @denied

    defp valid_date?(%Date{calendar: Calendar.ISO, year: y, month: m, day: d} = date)
         when is_integer(y) and y in -9999..9999 and is_integer(m) and m in 1..12 and
                is_integer(d) and d in 1..31,
         do: Date.new(y, m, d) == {:ok, date}

    defp valid_date?(_), do: false

    defp rank([axis]), do: %{"state" => "resolved", "axis" => axis}
    defp rank(_), do: %{"state" => "unresolved"}
    # When the primary group itself ties, a later rank cannot silently
    # determine a secondary temperament among the tied highest axes.
    defp rank(group, [_]), do: rank(group)
    defp rank(_, _), do: rank(nil)

    defp valid_refs?(refs, locale, language, interpretation)
         when is_map(refs) and map_size(refs) == 9 do
      Enum.all?(@content_sections, fn key ->
        case Map.get(refs, key) do
          %{
            id: id,
            digest: digest,
            locale: ^locale,
            language_version: ^language,
            interpretation_content_version: ^interpretation
          } = ref
          when map_size(ref) == 5 ->
            identifier?(id) and digest?(digest)

          _ ->
            false
        end
      end)
    end

    defp valid_refs?(_, _, _, _), do: false

    defp valid_groups?(groups, raw, fractions)
         when is_map(raw) and map_size(raw) == 4 and is_map(fractions) and
                map_size(fractions) == 4 and
                is_list(groups) do
      with true <- bounded_groups?(groups),
           true <-
             Enum.all?(raw, fn {axis, count} ->
               identifier?(axis) and is_integer(count) and count in 0..128
             end),
           total when total in 1..128 <- Enum.sum(Map.values(raw)),
           true <-
             Enum.all?(raw, fn {axis, count} -> Map.get(fractions, axis) == [count, total] end) do
        expected =
          raw
          |> Enum.group_by(fn {_, count} -> count end, fn {axis, _} -> axis end)
          |> Enum.sort_by(fn {count, _} -> -count end)
          |> Enum.map(fn {_, axes} -> Enum.sort(axes) end)

        expected == groups
      else
        _ -> false
      end
    end

    defp valid_groups?(_, _, _), do: false
    defp bounded_groups?([_]), do: true
    defp bounded_groups?([_, _]), do: true
    defp bounded_groups?([_, _, _]), do: true
    defp bounded_groups?([_, _, _, _]), do: true
    defp bounded_groups?(_), do: false
    defp version?(n), do: is_integer(n) and n in 1..2_147_483_647

    defp identifier?(s),
      do:
        is_binary(s) and byte_size(s) in 1..128 and String.valid?(s) and
          :binary.match(s, <<0>>) == :nomatch and String.trim(s) != ""

    defp digest?(s),
      do: is_binary(s) and byte_size(s) == 64 and Regex.match?(~r/\A[a-f0-9]{64}\z/, s)
  end
end
