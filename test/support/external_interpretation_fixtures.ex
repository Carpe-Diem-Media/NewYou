defmodule NewYou.ExternalInterpretationFixtures do
  @moduledoc """
  Independent TEST fixture authority input for external fictional interpretation.
  Reads the exact persisted source and enrolled original owner grants, not
  application receipt construction. Does not grant or infer real authority.
  """
  import ExUnit.Assertions
  import NewYou.Commerce.OfferFixtures, only: [proof: 1]
  alias NewYou.Content.{AssessmentInterpretationPackage, AssessmentInterpretations}
  alias NewYou.Temperament.{Candidate, CandidatePackage}

  def external_interpretation_fields(f, binding, id, package) do
    candidate = Ash.get!(Candidate, binding.id, authorize?: false)

    assert {:ok, %{method_pin: pin}} =
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id)

    authorities =
      for scope <- [:author, :methodology, :content, :en, :af, :editorial, :publish], into: %{} do
        access =
          case scope do
            :author -> f.writer
            :publish -> f.publisher
            other -> Map.fetch!(f, other)
          end

        grant = Ash.get!(NewYou.Identity.IdentityGrant, access.grant_id, authorize?: false)

        {Atom.to_string(scope),
         %{
           "actor_id" => grant.subject_account_id,
           "author_id" => grant.target_account_id,
           "grant_id" => grant.id,
           "grant_version" => grant.version,
           "scope" => Atom.to_string(scope)
         }}
      end

    %{
      scope: :assessment_external_interpretation_initial,
      candidate_id: candidate.id,
      candidate_version: candidate.version,
      candidate_digest: candidate.digest,
      method_pin: pin,
      questionnaire_source_digests: candidate.subject["receipt"]["locale_digests"],
      interpretation_id: id,
      interpretation_version: package["version"],
      interpretation_digest: AssessmentInterpretationPackage.digest(package),
      authorities: authorities,
      locale_digests: %{"en" => package["en"]["digest"], "af" => package["af"]["digest"]}
    }
  end

  def external_interpretation_review(f, binding) do
    package = AssessmentInterpretationPackage.neutral()
    id = Ecto.UUID.generate()
    fields = external_interpretation_fields(f, binding, id, package)

    assert {:ok, item} =
             AssessmentInterpretations.create_external(
               f.writer,
               binding.id,
               package,
               id,
               proof(fields)
             )

    reviews =
      for scope <- [:methodology, :content, :en, :af, :editorial], into: %{} do
        request = Ecto.UUID.generate()

        assert {:ok, %{id: ^request}} =
                 AssessmentInterpretations.review_external(
                   Map.fetch!(f, scope),
                   scope,
                   item.id,
                   item.digest,
                   request
                 )

        {Atom.to_string(scope), request}
      end

    {item, reviews}
  end

  def approve_external_interpretation(f, item, reviews) do
    for scope <- [:methodology, :content, :en, :af, :editorial] do
      assert {:ok, _} =
               AssessmentInterpretations.approve_external(
                 Map.fetch!(f, scope),
                 scope,
                 reviews[Atom.to_string(scope)],
                 item.digest
               )
    end

    assert {:ok, ^item} =
             AssessmentInterpretations.publish_external(
               f.publisher,
               item.id,
               item.digest,
               reviews
             )

    item
  end
end
