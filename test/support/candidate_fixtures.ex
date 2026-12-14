defmodule NewYou.CandidateFixtures do
  @moduledoc false
  def package(version \\ 1) do
    options =
      for {axis, n} <- Enum.with_index(~w(a b c d), 1), into: %{} do
        {"o#{n}", %{"meaning" => "m#{n}", "weight" => 1, "contributions" => %{axis => 1}}}
      end

    %{
      "source" => "neutral-test-v1",
      "requirements" => ~w(methodology content en af editorial),
      "version" => version,
      "scored" => ["q1"],
      "questions" => %{"q1" => %{"weight" => 1, "options" => options}},
      "policy" => %{
        "revision" => 1,
        "source" => %{"id" => "neutral-test-v1", "axes" => ~w(a b c d), "unit" => 1},
        "normalization" => %{
          "numerator" => "axis_units",
          "denominator" => "total_units",
          "zero_total" => "undefined",
          "rounding" => "none"
        },
        "ranking" => %{
          "key" => "axis_units",
          "direction" => "descending",
          "equal" => "same_group"
        },
        "tie" => "unresolved",
        "mask" => "disabled",
        "presentation" => ~w(a b c d),
        "vectors" => %{
          "raw" => [2, 1, 1, 0],
          "fractions" => [[2, 4], [1, 4], [1, 4], [0, 4]],
          "groups" => [["a"], ["b", "c"], ["d"]],
          "tie" => "unresolved",
          "mask" => false
        },
        "interpretation" => "none"
      },
      "tie_breaks" => [],
      "distance_thresholds" => [],
      "en" => locale("Test", ~w(One Two Three Four)),
      "af" => locale("Toets", ~w(Een Twee Drie Vier))
    }
  end

  def revised_package do
    package()
    |> put_in(["policy", "revision"], 2)
    |> put_in(["policy", "presentation"], ~w(d c b a))
  end

  def future_package do
    m = package()

    m =
      Enum.reduce(~w(questions en af), m, fn key, acc ->
        put_in(acc, [key, "tie"], m[key]["q1"])
      end)

    m
    |> put_in(["questions", "q1", "weight"], 2)
    |> put_in(["questions", "q1", "options", "o1", "weight"], 3)
    |> put_in(["questions", "q1", "options", "o1", "contributions"], %{"a" => 2, "b" => 1})
    |> Map.merge(%{"tie_breaks" => ["tie"], "distance_thresholds" => [2, 5]})
  end

  defp locale(text, labels) do
    options =
      for {label, n} <- Enum.with_index(labels, 1), into: %{} do
        {"o#{n}", %{"meaning" => "m#{n}", "text" => label}}
      end

    %{"q1" => %{"text" => text, "options" => options}}
  end

  def access(member, author, signer, scope) do
    now = DateTime.utc_now()

    role =
      case scope do
        :author -> :assessment_author
        :methodology -> :methodology_reviewer
        :content -> :content_reviewer
        :editorial -> :editorial_reviewer
        _ -> :language_reviewer
      end

    grant =
      Ash.create!(
        NewYou.Identity.IdentityGrant,
        %{
          subject_account_id: member.id,
          target_account_id: author.id,
          approver_account_id: signer.id,
          role: role,
          scope: scope,
          reason_code: :security_review,
          starts_at: DateTime.add(now, -60),
          expires_at: DateTime.add(now, 3600)
        },
        action: :provision_fixture_assessment,
        authorize?: false
      )

    %{credentials: member.credentials, grant_id: grant.id, author_id: author.id}
  end
end
