if Mix.env() == :test do
  defmodule NewYou.Temperament.Reports do
    @moduledoc """
    Original accepted result to one complete governed TEST report candidate.
    Report preparation is neither participant delivery nor entitlement use.
    """
    require Ash.Query
    alias NewYou.Content.AssessmentInterpretations
    alias NewYou.Temperament.{AssessmentReport, AssessmentReportContract, AssessmentResult}

    @denied {:error, :unavailable}

    @doc false
    def prepare(%AssessmentResult{} = result, reauthorize) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentResult),
           :ok <- reauthorize.(),
           {:ok, interpretation} <- AssessmentInterpretations.current_locked(result),
           {:ok, old} <-
             AssessmentReport
             |> Ash.Query.filter(result_id == ^result.id)
             |> Ash.read_one(authorize?: false),
           date = if(old, do: old.generated_on, else: Date.utc_today()),
           {:ok, attrs} <- materialize(result, interpretation, date),
           :ok <- reauthorize.(),
           :ok <- same_current_interpretation(result, interpretation),
           {:ok, report} <- create_or_ack(old, attrs),
           :ok <- reauthorize.(),
           :ok <- same_current_interpretation(result, interpretation) do
        %{state: :report_prepared, id: result.attempt_id, report_ref: report.id}
      else
        _ -> @denied
      end
    end

    defp same_current_interpretation(result, original) do
      case AssessmentInterpretations.current_locked(result) do
        {:ok, current} when current.id == original.id and current.digest == original.digest ->
          if current.package == original.package, do: :ok, else: @denied

        _ ->
          @denied
      end
    end

    defp materialize(result, interpretation, date) do
      locale = result.locale
      source = interpretation.package[locale]
      version = interpretation.id <> "/1"
      language = source["language_version"]

      refs =
        Map.new(source["sections"], fn {key, section} ->
          {key,
           %{
             id: interpretation.id <> "/" <> locale <> "/" <> key,
             digest: section["digest"],
             locale: locale,
             language_version: language,
             interpretation_content_version: version
           }}
        end)

      binding = %{
        locale: locale,
        language_version: language,
        interpretation_content_version: version,
        section_refs: refs
      }

      with {:ok, descriptor} <- AssessmentReportContract.describe(result, binding, date) do
        sections =
          Enum.reduce(source["sections"], descriptor.sections, fn {key, section}, acc ->
            Map.put(acc, key, %{
              "text" => section["text"],
              "reference" => Map.new(refs[key], fn {k, v} -> {Atom.to_string(k), v} end)
            })
          end)

        {:ok,
         %{
           result_id: result.id,
           interpretation_id: interpretation.id,
           interpretation_digest: interpretation.digest,
           language_version: language,
           language_digest: source["digest"],
           source_digest: result.source_digest,
           locale: locale,
           generated_on: date,
           sections: sections
         }}
      end
    end

    defp create_or_ack(nil, attrs),
      do: Ash.create(AssessmentReport, attrs, action: :prepare, authorize?: false)

    defp create_or_ack(old, attrs),
      do: if(Map.take(old, Map.keys(attrs)) == attrs, do: {:ok, old}, else: @denied)
  end
end
