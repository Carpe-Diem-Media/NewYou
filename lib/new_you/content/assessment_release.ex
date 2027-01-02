if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentRelease do
    @moduledoc false
    require Ash.Query
    alias NewYou.Content.{AssessmentPublication, CandidateApproval, CandidateReview}

    # Approval cannot classify arbitrary free text as non-specialist. Only the
    # closed neutral vocabulary is publishable in this synthetic exercise.
    defp neutral?(subject) do
      Enum.all?(
        [{"en", "Test", ~w(One Two Three Four)}, {"af", "Toets", ~w(Een Twee Drie Vier)}],
        fn {locale, prompt, labels} ->
          Enum.all?(subject[locale], fn {_, question} ->
            question["text"] == prompt and neutral_labels?(question["options"], labels)
          end)
        end
      )
    end

    defp neutral_labels?(options, labels) do
      Enum.all?(Enum.with_index(labels, 1), fn {label, n} ->
        options["o#{n}"] == %{"meaning" => "m#{n}", "text" => label}
      end)
    end

    # The original vocabulary remains closed. External TEST material qualifies
    # only through a distinct, exact owner-bound local receipt; review decisions
    # alone never classify arbitrary uploaded wording.
    defp eligible_source?(%{subject: %{"source" => "neutral-test-v1"} = subject}),
      do: neutral?(subject)

    defp eligible_source?(%{
           subject: %{"source" => "external-test-v1"} = subject,
           author_id: author_id,
           digest: digest
         }),
         do:
           NewYou.Temperament.CandidatePackage.validate_application(subject, author_id) ==
             {:ok, digest}

    defp eligible_source?(_), do: false

    @scopes [:content, :en, :af, :editorial]

    def reviewer_ids(reviews) do
      ids = Enum.map(@scopes, &reviews[Atom.to_string(&1)])
      query = Ash.Query.filter(CandidateReview, id in ^ids)

      with {:ok, rows} <- Ash.read(query, authorize?: false),
           do: {:ok, Enum.map(rows, & &1.actor_id)}
    end

    def approvals(candidate, reviews) do
      if eligible_source?(candidate) do
        Enum.reduce_while(@scopes, {:ok, []}, fn scope, {:ok, acc} ->
          load_approval(candidate, reviews, scope, acc)
        end)
      else
        :error
      end
    end

    defp load_approval(candidate, reviews, scope, acc) do
      id = reviews[Atom.to_string(scope)]

      with {:ok, %CandidateReview{scope: ^scope} = review} <-
             Ash.get(CandidateReview, id, authorize?: false),
           true <-
             review.candidate_id == candidate.id and review.digest == candidate.digest and
               review.author_id == candidate.author_id,
           {:ok, true} <-
             Ash.exists(Ash.Query.filter(CandidateApproval, review_id == ^id),
               authorize?: false
             ),
           :ok <- NewYou.Audit.require_candidate_event(review, :reviewed),
           :ok <- NewYou.Audit.require_candidate_event(review, :approved) do
        {:cont, {:ok, [review | acc]}}
      else
        _ -> {:halt, :error}
      end
    end

    def record(attrs) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentPublication),
           true <- NewYou.Temperament.Publications.recorded?(attrs),
           {:ok, events} <- history(attrs.candidate_id),
           true <- allowed?(attrs, events) do
        Ash.create(AssessmentPublication, attrs, action: :record, authorize?: false)
      else
        _ -> {:error, :unavailable}
      end
    end

    defp allowed?(%{stage: :published} = attrs, []) do
      with {:ok, candidate} <-
             Ash.get(NewYou.Temperament.Candidate, attrs.candidate_id, authorize?: false),
           true <-
             candidate.version == attrs.version and candidate.digest == attrs.digest and
               candidate.author_id == attrs.author_id,
           {:ok, _} <- approvals(candidate, attrs.reviews) do
        true
      else
        _ -> false
      end
    end

    defp allowed?(%{stage: stage} = attrs, events) when stage in [:retired, :withdrawn] do
      stages = Enum.map(events, & &1.stage) |> Enum.sort()
      keys = [:candidate_id, :author_id, :version, :digest, :reviews]

      (stages == [:published] or (stage == :withdrawn and stages == [:published, :retired])) and
        Enum.all?(events, &(Map.take(&1, keys) == Map.take(attrs, keys)))
    end

    defp allowed?(_, _), do: false

    defp history(id),
      do:
        Ash.read(Ash.Query.filter(AssessmentPublication, candidate_id == ^id), authorize?: false)

    def recorded?(attrs) do
      case history(attrs.candidate_id) do
        {:ok, events} -> Enum.any?(events, &(Map.take(&1, Map.keys(attrs)) == attrs))
        _ -> false
      end
    end

    def current?(attrs) do
      case history(attrs.candidate_id) do
        {:ok, [row]} -> Map.take(row, Map.keys(attrs)) == attrs
        _ -> false
      end
    end
  end
end
