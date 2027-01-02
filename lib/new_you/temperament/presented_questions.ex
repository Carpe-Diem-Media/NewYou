if Mix.env() == :test do
  defmodule NewYou.Temperament.PresentedQuestions do
    @moduledoc """
    The question and option IDs shown for one pinned fictional assessment.

    Callers supply the binding from Temperament's owner checks and the saved
    locale; this module does not authorize a read. A complete selection is only
    a structural precondition, never a submission, score or delivery receipt.
    """
    alias NewYou.Temperament.{CandidatePackage, ExternalAssessmentParticipant}

    @unavailable {:error, :unavailable}

    @doc "Project exact, ordered screen choices without a translation fallback."
    @spec render(term(), term(), term()) :: {:ok, [map()]} | {:error, :unavailable}
    def render(
          %{"version" => version} = subject,
          %{id: id, version: version, digest: digest, reviews: reviews} = binding,
          locale
        )
        when map_size(binding) == 4 and is_binary(id) and is_map(reviews) and
               is_binary(digest) and byte_size(digest) == 64 and locale in ["en", "af"] do
      case CandidatePackage.validate(subject) do
        {:ok, ^digest} ->
          labels = Map.fetch!(subject, locale)
          {:ok, Enum.map(subject["scored"], &question(labels, &1))}

        _ ->
          @unavailable
      end
    end

    def render(_, _, _), do: @unavailable

    @doc "Project only the exact receipt-bound isolated external TEST attempt's approved locale."
    def render_external(
          candidate,
          %{id: id, version: version, digest: digest} = binding,
          row,
          right
        ) do
      with true <-
             candidate.id == id and candidate.version == version and candidate.digest == digest,
           true <- candidate.author_id == row.author_id and candidate.id == row.candidate_id,
           true <- ExternalAssessmentParticipant.same_attempt_right?(row, right),
           true <- ExternalAssessmentParticipant.allowed?(candidate, binding, right, row.locale) do
        labels = Map.fetch!(candidate.subject, row.locale)
        {:ok, Enum.map(candidate.subject["scored"], &question(labels, &1))}
      else
        _ -> @unavailable
      end
    end

    def render_external(_, _, _, _), do: @unavailable

    @doc """
    Match a server-read progress projection to its presentation. Answers are
    checked by ID within their own question, not by translated label or screen
    position. Optional feedback is never a scored answer. Return no answer data.
    """
    @spec validate_complete(term(), term(), term(), term()) :: :ok | {:error, :unavailable}
    def validate_complete(subject, binding, locale, saved) do
      with {:ok, _rows} <- review(subject, binding, locale, saved), do: :ok
    end

    @doc """
    Validate the complete persisted choices under the exact dedicated external
    recipient and owner-approved source. Never return the actual question or
    choice labels, and never broaden the generic neutral selector.
    """
    @spec validate_complete_external(term(), term(), term(), term()) ::
            :ok | {:error, :unavailable}
    def validate_complete_external(candidate, binding, row, right) do
      with true <- is_map(row.answers) and map_size(row.answers) in 1..128,
           {:ok, questions} <- render_external(candidate, binding, row, right),
           true <- length(questions) == map_size(row.answers),
           {:ok, _} <- selection(questions, row.answers) do
        :ok
      else
        _ -> @unavailable
      end
    end

    @doc "Read exact chosen external labels only within the already authorized owning attempt."
    def review_external(candidate, binding, row, right) do
      with true <- is_map(row.answers) and map_size(row.answers) in 1..128,
           {:ok, questions} <- render_external(candidate, binding, row, right),
           true <- length(questions) == map_size(row.answers),
           {:ok, rows} <- selection(questions, row.answers) do
        {:ok, Enum.reverse(rows)}
      else
        _ -> @unavailable
      end
    end

    @doc """
    Project ordered chosen labels for the exact already-delivered external TEST
    owner, not for ordinary held progress. The transaction must independently
    establish current committed availability, consumed right and Content authority.
    """
    def review_external_delivered(
          candidate,
          %{id: id, version: version, digest: digest} = binding,
          %{state: :delivered, delivery_id: delivered} = row,
          %{state: :consumed, consumed_delivery_id: delivered} = right
        )
        when is_binary(delivered) do
      with true <- Ash.DataLayer.in_transaction?(NewYou.Temperament.Attempt),
           true <-
             candidate.id == id and candidate.version == version and candidate.digest == digest,
           true <- candidate.author_id == row.author_id and candidate.id == row.candidate_id,
           true <- ExternalAssessmentParticipant.delivery_allowed?(candidate, binding, row, right),
           true <- is_map(row.answers) and map_size(row.answers) in 1..128,
           labels <- Map.fetch!(candidate.subject, row.locale),
           questions <- Enum.map(candidate.subject["scored"], &question(labels, &1)),
           true <- length(questions) == map_size(row.answers),
           {:ok, rows} <- selection(questions, row.answers) do
        {:ok, Enum.reverse(rows)}
      else
        _ -> @unavailable
      end
    end

    def review_external_delivered(_, _, _, _), do: @unavailable

    @doc "Project only the ordered fictional question and selected choice labels."
    @spec review(term(), term(), term(), term()) ::
            {:ok, [{String.t(), String.t()}]} | {:error, :unavailable}
    def review(subject, binding, locale, %{binding: binding, locale: locale, answers: answers})
        when is_map(answers) and not is_map_key(answers, :__struct__) and
               map_size(answers) in 1..128 do
      with {:ok, questions} <- render(subject, binding, locale),
           true <- length(questions) == map_size(answers),
           {:ok, rows} <- selection(questions, answers) do
        {:ok, Enum.reverse(rows)}
      else
        _ -> @unavailable
      end
    end

    def review(_, _, _, _), do: @unavailable

    defp question(variants, id) do
      %{"text" => label, "options" => options} = Map.fetch!(variants, id)

      choices =
        options
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {key, %{"text" => text}} -> {key, text} end)

      %{id: id, label: label, options: choices}
    end

    defp selection(questions, answers) do
      Enum.reduce_while(questions, {:ok, []}, &append_selection(&1, &2, answers))
    end

    defp append_selection(question, {:ok, rows}, answers) do
      selected = Map.get(answers, question.id)

      case Enum.find(question.options, fn {id, _text} -> id === selected end) do
        {_, text} -> {:cont, {:ok, [{question.label, text} | rows]}}
        nil -> {:halt, @unavailable}
      end
    end
  end
end
