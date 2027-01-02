defmodule NewYou.Temperament.AssessmentReportContractTest do
  use ExUnit.Case, async: true
  alias NewYou.Temperament.AssessmentReportContract

  @keys ~w(strengths vulnerabilities stress_response eating_and_health_patterns
    communication_style practical_health_strategies faith_reflection next_recommended_product
    limitations_and_disclaimer)

  defp scope do
    refs =
      Map.new(@keys, fn key ->
        {key,
         %{
           id: key,
           digest: String.duplicate("a", 64),
           locale: "en",
           language_version: "en1",
           interpretation_content_version: "report1"
         }}
      end)

    %{
      locale: "en",
      language_version: "en1",
      interpretation_content_version: "report1",
      section_refs: refs
    }
  end

  defp result do
    %{
      id: "result1",
      candidate_version: 1,
      method_version: 1,
      locale: "en",
      projection: %{
        "raw" => %{"a" => 2, "b" => 2, "c" => 0, "d" => 0},
        "fractions" => %{"a" => [2, 4], "b" => [2, 4], "c" => [0, 4], "d" => [0, 4]},
        "rank_groups" => [["a", "b"], ["c", "d"]]
      }
    }
  end

  test "complete structurally pinned twelve sections retain original versions and unresolved ties" do
    assert {:ok, report} = AssessmentReportContract.describe(result(), scope(), ~D[2027-01-02])
    assert map_size(report.sections) == 12
    assert report.sections["primary_temperament"] == %{"state" => "unresolved"}
    assert report.sections["secondary_temperament"] == %{"state" => "unresolved"}
    assert report.sections["exact_score_breakdown"] == result().projection
    assert report.result_ref == "result1" and report.locale == "en"
    assert report.assessment_version == 1 and report.scoring_version == 1
    assert report.language_version == "en1" and report.interpretation_content_version == "report1"
    assert report.generated_on == ~D[2027-01-02]
  end

  test "missing, mismatched locale/versions or incorrect ranked groups never complete a descriptor" do
    for key <- @keys do
      missing = update_in(scope().section_refs, &Map.delete(&1, key))

      assert {:error, :unavailable} =
               AssessmentReportContract.describe(result(), missing, ~D[2027-01-02])
    end

    stale = put_in(scope().section_refs["faith_reflection"].interpretation_content_version, "old")
    foreign = put_in(scope().section_refs["limitations_and_disclaimer"].locale, "af")
    wrong = put_in(result().projection["rank_groups"], [["a"], ["b"], ["c", "d"]])

    for binding <- [stale, foreign] do
      assert {:error, :unavailable} =
               AssessmentReportContract.describe(result(), binding, ~D[2027-01-02])
    end

    assert {:error, :unavailable} =
             AssessmentReportContract.describe(wrong, scope(), ~D[2027-01-02])

    for invalid <- [
          put_in(result().candidate_version, 2_147_483_648),
          put_in(result().projection["rank_groups"], List.duplicate(["a"], 500)),
          put_in(result().id, "result\0invalid")
        ] do
      assert {:error, :unavailable} =
               AssessmentReportContract.describe(invalid, scope(), ~D[2027-01-02])
    end

    assert {:error, :unavailable} =
             AssessmentReportContract.describe(result(), scope(), "not-date")
  end
end
