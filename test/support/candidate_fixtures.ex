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
        "normalization" => "synthetic-share-v1",
        "order" => "synthetic-groups-v1",
        "tie" => "unresolved",
        "mask" => "disabled",
        "presentation" => "fixed",
        "vectors" => "neutral-v1",
        "interpretation" => "none"
      },
      "tie_breaks" => [],
      "distance_thresholds" => [],
      "en" => locale("Test", ~w(One Two Three Four)),
      "af" => locale("Toets", ~w(Een Twee Drie Vier))
    }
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
