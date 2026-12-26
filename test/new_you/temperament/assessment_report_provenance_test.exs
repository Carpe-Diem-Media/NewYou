defmodule NewYou.Temperament.AssessmentReportProvenanceTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.AssessmentReportProvenance

  @unavailable {:error, :unavailable}
  @context_keys [:result_ref, :locale, :assessment_version, :scoring_version]
  @pin_keys [:report_ref, :language_version, :interpretation_content_version]

  test "absence remains explicit and the original does not change" do
    for language <- ["en", "af"] do
      {scope, original, _} = fixtures(language)

      assert {:ok, %{original: ^original, successor: nil}} =
               AssessmentReportProvenance.prepare(%{scope | successor: nil}, original, nil)

      assert AssessmentReportProvenance.prepare(scope, original, nil) == @unavailable
    end
  end

  test "a separately pinned successor preserves both exact reports, generation dates and versions" do
    for language <- ["en", "af"] do
      {scope, original, successor} = fixtures(language)

      assert {:ok, %{original: ^original, successor: ^successor}} =
               AssessmentReportProvenance.prepare(scope, original, successor)
    end
  end

  test "a mismatch in every required context and version field fails without a fallback" do
    for language <- ["en", "af"] do
      {scope, original, successor} = fixtures(language)

      for key <- @context_keys ++ @pin_keys do
        changed_original = Map.put(original, key, "fictional-different")
        changed_successor = Map.put(successor, key, "fictional-different")

        assert AssessmentReportProvenance.prepare(scope, changed_original, successor) ==
                 @unavailable

        assert AssessmentReportProvenance.prepare(scope, original, changed_successor) ==
                 @unavailable
      end

      assert AssessmentReportProvenance.prepare(%{scope | successor: nil}, original, successor) ==
               @unavailable
    end
  end

  test "an explicitly pinned successor still cannot reuse the original report identifier" do
    {scope, original, successor} = fixtures("en")
    successor = %{successor | report_ref: original.report_ref}
    scope = %{scope | successor: Map.take(successor, @pin_keys)}

    assert AssessmentReportProvenance.prepare(scope, original, successor) == @unavailable
  end

  test "identifier bounds and nonblank checks hold even when all three records agree" do
    {scope, original, successor} = fixtures("af")

    for {key, valid, invalid} <- [
          {:result_ref, String.duplicate("x", 128), String.duplicate("x", 129)},
          {:assessment_version, "fictional-assessment-v2", " "}
        ] do
      prepare_matching = fn value ->
        AssessmentReportProvenance.prepare(
          Map.put(scope, key, value),
          Map.put(original, key, value),
          Map.put(successor, key, value)
        )
      end

      valid_original = Map.put(original, key, valid)
      valid_successor = Map.put(successor, key, valid)

      assert {:ok, %{original: ^valid_original, successor: ^valid_successor}} =
               prepare_matching.(valid)

      assert prepare_matching.(invalid) == @unavailable
    end
  end

  test "malformed shapes, generation dates, unknown locale or extra inputs stay unavailable" do
    {scope, original, successor} = fixtures("af")

    assert AssessmentReportProvenance.prepare(
             %{scope | locale: "fr"},
             %{original | locale: "fr"},
             %{successor | locale: "fr"}
           ) == @unavailable

    for malformed_scope <- [
          nil,
          Map.put(scope, :extra, "fictional-extra")
        ] do
      assert AssessmentReportProvenance.prepare(malformed_scope, original, successor) ==
               @unavailable
    end

    for malformed_report <- [
          %{},
          Map.put(successor, :answers, "fictional-not-report-provenance"),
          %{successor | generated_on: %{~D[2026-02-02] | month: 13}},
          %{successor | generated_on: "2026-02-02"}
        ] do
      assert AssessmentReportProvenance.prepare(scope, original, malformed_report) ==
               @unavailable
    end
  end

  defp fixtures(locale) do
    context = %{
      result_ref: "fictional-result",
      locale: locale,
      assessment_version: "fictional-assessment-v1",
      scoring_version: "fictional-scoring-v1"
    }

    original =
      Map.merge(context, %{
        report_ref: "fictional-original",
        language_version: "fictional-language-original",
        interpretation_content_version: "fictional-content-original",
        generated_on: ~D[2026-02-01]
      })

    successor = %{
      original
      | report_ref: "fictional-successor",
        language_version: "fictional-language-revised",
        interpretation_content_version: "fictional-content-revised",
        generated_on: ~D[2026-02-02]
    }

    scope =
      Map.merge(context, %{
        original: Map.take(original, @pin_keys),
        successor: Map.take(successor, @pin_keys)
      })

    {scope, original, successor}
  end
end
