if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentDeliveredReport do
    @moduledoc """
    Bounded TEST-only readout of already committed external fictional reports.
    No owner operation, scoring, interpretation, product recommendation,
    delivery or consumption is performed here. Section text is the exact
    separately approved fictional owner content. The bilingual structural
    labels below are TEST markers, not new approved product copy or advice.
    """

    use Phoenix.Component
    alias NewYouWeb.AssessmentReportPreview

    @sections ~w(strengths vulnerabilities stress_response eating_and_health_patterns
      communication_style practical_health_strategies faith_reflection next_recommended_product
      limitations_and_disclaimer)

    @labels %{
      "en" => [
        "Primary temperament",
        "Secondary temperament",
        "Exact score breakdown",
        "Strengths",
        "Vulnerabilities",
        "Stress response",
        "Eating and health patterns",
        "Communication style",
        "Practical health strategies",
        "Faith reflection",
        "Next recommended product",
        "Limitations and disclaimer"
      ],
      "af" => [
        "Primêre temperament",
        "Sekondêre temperament",
        "Presiese telling",
        "Sterkpunte",
        "Kwetsbaarhede",
        "Stresreaksie",
        "Eet- en gesondheidspatrone",
        "Kommunikasiestyl",
        "Praktiese gesondheidstrategieë",
        "Geloofsbesinning",
        "Volgende aanbevole produk",
        "Beperkings en vrywaring"
      ]
    }
    @axes %{
      "en" => %{
        "yellow" => "Yellow",
        "red" => "Red",
        "green" => "Green",
        "blue" => "Blue",
        "axis_w" => "TEST group W",
        "axis_x" => "TEST group X",
        "axis_y" => "TEST group Y",
        "axis_z" => "TEST group Z"
      },
      "af" => %{
        "yellow" => "Geel",
        "red" => "Rooi",
        "green" => "Groen",
        "blue" => "Blou",
        "axis_w" => "TEST-groep W",
        "axis_x" => "TEST-groep X",
        "axis_y" => "TEST-groep Y",
        "axis_z" => "TEST-groep Z"
      }
    }
    @axis_families [
      MapSet.new(~w(yellow red green blue)),
      MapSet.new(~w(axis_w axis_x axis_y axis_z))
    ]

    attr :locale, :string, required: true, values: ["en", "af"]
    attr :report, :map, required: true

    def report(assigns) do
      assigns = assign(assigns, presentation: presentation(assigns.report, assigns.locale))

      ~H"""
      <section
        :if={@presentation}
        id="assessment-committed-report"
        lang={@locale}
        aria-labelledby="assessment-report-title"
        class="ds-stack"
      >
        <p data-report-test-structural-labels>TEST</p>
        <h1 id="assessment-report-title" tabindex="-1">
          {AssessmentReportPreview.wording(@locale, :title)}
        </h1>
        <h2>{AssessmentReportPreview.wording(@locale, :results)}</h2>
        <section :for={{key, label, rank} <- @presentation.ranks} data-report-section={key}>
          <h3>{label}</h3>
          <p :if={rank["state"] == "resolved"}>{axis_label(@locale, rank["axis"])}</p>
          <p :if={rank["state"] == "unresolved"}>
            {AssessmentReportPreview.wording(@locale, :ambiguous)}
          </p>
        </section>
        <section data-report-section="exact_score_breakdown">
          <h3>{@presentation.score_label}</h3>
          <dl>
            <div :for={{axis, count, total} <- @presentation.scores}>
              <dt>{axis_label(@locale, axis)}</dt>
              <dd>{count} / {total}</dd>
            </div>
          </dl>
          <ol>
            <li :for={group <- @presentation.groups} data-report-rank-group>
              {Enum.map_join(group, ", ", &axis_label(@locale, &1))}
            </li>
          </ol>
        </section>
        <h2>{AssessmentReportPreview.wording(@locale, :meaning)}</h2>
        <section :for={{key, label, text} <- @presentation.content} data-report-section={key}>
          <h3>{label}</h3>
          <p>{text}</p>
        </section>
      </section>
      <AssessmentReportPreview.preview :if={!@presentation} locale={@locale} state={:unavailable} />
      """
    end

    defp presentation(
           %{state: :available, locale: locale, sections: sections},
           locale
         )
         when is_map(sections) and map_size(sections) == 12 do
      with [primary, secondary, score_label | labels] <- Map.get(@labels, locale),
           %{
             "primary_temperament" => first,
             "secondary_temperament" => second,
             "exact_score_breakdown" => %{
               "raw" => raw,
               "fractions" => fractions,
               "rank_groups" => groups
             }
           } <- sections,
           true <- valid_rank?(first, raw) and valid_rank?(second, raw),
           true <- valid_scores?(raw, fractions) and valid_groups?(groups, raw),
           true <-
             Enum.all?(@sections, &match?(%{"text" => text} when is_binary(text), sections[&1])) do
        %{
          ranks: [
            {"primary_temperament", primary, first},
            {"secondary_temperament", secondary, second}
          ],
          score_label: score_label,
          groups: groups,
          scores:
            raw
            |> Enum.sort()
            |> Enum.map(fn {axis, count} -> {axis, count, List.last(fractions[axis])} end),
          content:
            Enum.zip_with(@sections, labels, fn key, label ->
              {key, label, sections[key]["text"]}
            end)
        }
      else
        _ -> nil
      end
    end

    defp presentation(_, _), do: nil
    defp valid_rank?(%{"state" => "unresolved"}, _), do: true

    defp valid_rank?(%{"state" => "resolved", "axis" => axis}, raw) when is_map(raw),
      do: Map.has_key?(raw, axis)

    defp valid_rank?(_, _), do: false
    defp axis_label(locale, axis), do: Map.fetch!(Map.fetch!(@axes, locale), axis)

    defp valid_scores?(raw, fractions)
         when is_map(raw) and is_map(fractions) and map_size(raw) == 4 and
                map_size(fractions) == 4 do
      keys = MapSet.new(Map.keys(raw))

      with true <- keys in @axis_families and keys == MapSet.new(Map.keys(fractions)),
           true <- Enum.all?(raw, fn {_, count} -> is_integer(count) and count >= 0 end),
           total when total in 1..128 <- Enum.sum(Map.values(raw)) do
        Enum.all?(raw, fn {axis, count} -> fractions[axis] == [count, total] end)
      else
        _ -> false
      end
    end

    defp valid_scores?(_, _), do: false

    defp valid_groups?(groups, raw) do
      with true <- bounded_four?(groups),
           true <-
             Enum.all?(groups, fn group ->
               bounded_four?(group) and Enum.all?(group, &is_binary/1)
             end),
           axes = List.flatten(groups),
           true <- length(axes) == 4 and MapSet.new(axes) == MapSet.new(Map.keys(raw)),
           true <-
             Enum.all?(groups, fn [first | rest] -> Enum.all?(rest, &(raw[&1] == raw[first])) end) do
        counts = Enum.map(groups, fn [first | _] -> raw[first] end)
        Enum.chunk_every(counts, 2, 1, :discard) |> Enum.all?(fn [high, low] -> high > low end)
      else
        _ -> false
      end
    end

    defp bounded_four?([_]), do: true
    defp bounded_four?([_, _]), do: true
    defp bounded_four?([_, _, _]), do: true
    defp bounded_four?([_, _, _, _]), do: true
    defp bounded_four?(_), do: false
  end
end
