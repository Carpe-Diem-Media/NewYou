if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentReview do
    @moduledoc """
    Independent synthetic content decisions on a Temperament version. A language
    decision attests equivalent intent and option meanings for that exact pair
    of translations. It cannot grant methodology or publication authority.
    """
    require Ash.Query
    alias NewYou.Content.{CandidateReview, CandidateApproval}
    alias NewYou.Temperament.Candidates
    @denied {:error, :unavailable}
    @scopes [:content, :en, :af, :editorial]
    @type scope :: :content | :en | :af | :editorial

    @doc "Compare the complete bilingual subject and record a scoped review."
    @spec review(map(), scope(), Ecto.UUID.t(), map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    def review(access, scope, id, subject, request) when scope in @scopes do
      Candidates.with_review_subject(access, scope, id, subject, request, &record_review/4)
    end

    def review(_, _, _, _, _), do: {:error, :unavailable}

    @doc "Confirm the reviewed meaning or content for this scope and digest only."
    @spec approve(map(), scope(), Ecto.UUID.t(), String.t()) ::
            {:ok, map()} | {:error, :unavailable}
    def approve(access, scope, request, digest) when scope in @scopes do
      Candidates.with_approval_subject(
        access,
        scope,
        request,
        digest,
        &load_review/1,
        &approve_once/1
      )
    end

    def approve(_, _, _, _), do: @denied

    defp load_review(request), do: Ash.get(CandidateReview, request, authorize?: false)

    @doc false
    def exact_decision(access, request) do
      with {:ok, auth} <- NewYou.Identity.PrivilegedAccess.assessment_authority(access),
           {:ok, review} <- load_review(request),
           true <- Map.take(review, Map.keys(auth)) == auth,
           {:ok, approved} <-
             Ash.exists(Ash.Query.filter(CandidateApproval, review_id == ^request),
               authorize?: false
             ) do
        {:ok, review, approved}
      else
        _ -> @denied
      end
    end

    @doc false
    def decisions(access, id) do
      with {:ok, auth} <-
             NewYou.Identity.PrivilegedAccess.assessment_authority(access, :inspect, []),
           decisions = Map.new(@scopes, &{&1, decisions(id, &1, auth.author_id)}),
           {:ok, ^auth} <-
             NewYou.Identity.PrivilegedAccess.assessment_authority(access, :inspect, []) do
        {:ok, decisions}
      else
        _ -> @denied
      end
    end

    defp decisions(id, scope, author) do
      CandidateReview
      |> Ash.Query.filter(candidate_id == ^id and scope == ^scope and author_id == ^author)
      |> Ash.Query.sort(created_at: :desc, id: :asc)
      |> Ash.Query.limit(16)
      |> Ash.read!(authorize?: false)
      |> Enum.map(fn row ->
        approved =
          Ash.exists?(Ash.Query.filter(CandidateApproval, review_id == ^row.id),
            authorize?: false
          )

        {row, approved}
      end)
    end

    defp record_review(auth, id, digest, request) do
      attrs = Map.merge(auth, %{candidate_id: id, digest: digest, id: request})

      case Ash.get(CandidateReview, request, authorize?: false, error?: false) do
        {:ok, nil} ->
          with {:ok, review} <-
                 Ash.create(CandidateReview, attrs, action: :review, authorize?: false),
               :ok <- NewYou.Audit.record_candidate_event(review, :reviewed) do
            {:ok, review}
          end

        {:ok, row} ->
          with true <- Map.take(row, Map.keys(attrs)) == attrs,
               :ok <- NewYou.Audit.require_candidate_event(row, :reviewed) do
            {:ok, row}
          end

        _ ->
          @denied
      end
    end

    defp approve_once(review) do
      query = Ash.Query.filter(CandidateApproval, review_id == ^review.id)

      case Ash.exists(query, authorize?: false) do
        {:ok, true} ->
          NewYou.Audit.require_candidate_event(review, :approved)

        {:ok, false} ->
          with {:ok, _} <-
                 Ash.create(CandidateApproval, %{review_id: review.id},
                   action: :approve,
                   authorize?: false
                 ) do
            NewYou.Audit.record_candidate_event(review, :approved)
          end

        _ ->
          @denied
      end
    end
  end
end
