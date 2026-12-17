defmodule NewYou.CandidateFixtures do
  @moduledoc false
  alias NewYou.Proof.P813HoldFixture
  alias NewYou.Content.AssessmentReview
  alias NewYou.Temperament

  def package(version \\ 1), do: NewYou.Temperament.CandidatePackage.neutral(version)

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

  def access(member, author, signer, scope, seconds \\ 3600) do
    now = DateTime.utc_now()

    role =
      case scope do
        :publish -> :assessment_publisher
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
          expires_at: DateTime.add(now, seconds)
        },
        action: :provision_fixture_assessment,
        authorize?: false
      )

    %{credentials: member.credentials, grant_id: grant.id, author_id: author.id}
  end

  def parties(language_seconds \\ 3600) do
    author = P813HoldFixture.factor_member()
    reviewer = P813HoldFixture.factor_member()

    signer = P813HoldFixture.member()

    for actor <- [author, reviewer],
        do: {:ok, :ok} = P813HoldFixture.step_up(actor, :assessment_review)

    grants =
      for scope <- [:methodology, :content, :en, :af, :editorial],
          into: %{},
          do:
            {scope,
             access(
               reviewer,
               author,
               signer,
               scope,
               if(scope == :en, do: language_seconds, else: 3600)
             )}

    Map.merge(grants, %{
      author: author,
      signer: signer,
      writer: access(author, author, signer, :author),
      reviewer: reviewer
    })
  end

  def approved(f, subject, pending \\ nil) do
    {:ok, c} = Temperament.create_candidate(f.writer, subject, Ecto.UUID.generate())

    reviews =
      for scope <- [:methodology, :content, :en, :af, :editorial], into: %{} do
        request = Ecto.UUID.generate()
        actor = Map.fetch!(f, scope)

        decide(actor, c, scope, request, subject, pending)

        {Atom.to_string(scope), request}
      end

    Map.put(c, :reviews, reviews)
  end

  defp decide(actor, c, scope, request, subject, pending) do
    if scope == :methodology do
      {:ok, _} = Temperament.review_candidate(actor, c.id, subject, request)
      {:ok, _} = Temperament.approve_candidate(actor, request, c.digest)
    else
      {:ok, _} = AssessmentReview.review(actor, scope, c.id, subject, request)

      unless scope == pending,
        do: {:ok, _} = AssessmentReview.approve(actor, scope, request, c.digest)
    end
  end

  def with_publisher(f) do
    actor = P813HoldFixture.factor_member()
    {:ok, :ok} = P813HoldFixture.step_up(actor, :assessment_review)
    Map.put(f, :publisher, access(actor, f.author, f.signer, :publish))
  end
end
