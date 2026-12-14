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

    def approvals(candidate, reviews) do
      if neutral?(candidate.subject) do
        Enum.reduce_while([:content, :en, :af, :editorial], {:ok, []}, fn scope, {:ok, acc} ->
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
           true <- NewYou.Audit.publication_recorded?(attrs) do
        Ash.create(AssessmentPublication, attrs, action: :record, authorize?: false)
      end
    end

    def current?(attrs) do
      query = Ash.Query.filter(AssessmentPublication, candidate_id == ^attrs.candidate_id)

      case Ash.read(query, authorize?: false) do
        {:ok, [row]} -> Map.take(row, Map.keys(attrs)) == attrs
        _ -> false
      end
    end
  end
end
