defmodule NewYou.Content do
  @moduledoc "Owns content, editorial and locale review evidence for exact Assessment versions."
  use Ash.Domain, otp_app: :new_you
  require Ash.Query
  alias NewYou.Content.CandidateReview

  resources do
    resource CandidateReview
    resource NewYou.Content.CandidateApproval
    resource NewYou.Content.AssessmentPublication
  end

  if Mix.env() in [:dev, :test] do
    @doc """
    Resolve one exact supplied editorial locale reference after structural validation.

    This source-only owner interface does not resolve stored versions, verify their
    bytes, authorize editorial actions, or establish approval or publication.
    """
    @spec editorial_version_reference(term(), term(), term()) ::
            {:ok, NewYou.Content.EditorialVersions.locale_version()} | {:error, :unavailable}
    defdelegate editorial_version_reference(shared, locales, requested_locale),
      to: NewYou.Content.EditorialVersions,
      as: :reference
  end

  @doc "Refuse empty-scope reconciliation when either account has attributable Content evidence."
  @spec review_identity_reconciliation(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :content_scope_unavailable}
  def review_identity_reconciliation(candidate, canonical) do
    ids = [candidate, canonical]
    query = Ash.Query.filter(CandidateReview, actor_id in ^ids or author_id in ^ids)

    publishers = Ash.Query.filter(NewYou.Content.AssessmentPublication, actor_id in ^ids)

    with {:ok, false} <- Ash.exists(publishers, authorize?: false),
         {:ok, false} <- Ash.exists(query, authorize?: false) do
      {:ok,
       %{
         "candidate_id" => candidate,
         "canonical_id" => canonical,
         "policy" => "empty_content_scope",
         "commands" => []
       }}
    else
      _ ->
        {:error, :content_scope_unavailable}
    end
  end
end
