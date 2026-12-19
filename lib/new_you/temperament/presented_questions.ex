if Mix.env() == :test do
  defmodule NewYou.Temperament.PresentedQuestions do
    @moduledoc """
    The question and option IDs shown for one pinned fictional assessment.

    Callers supply the binding from Temperament's owner checks and the saved
    locale; this module does not authorize a read. A complete selection is only
    a structural precondition, never a submission, score or delivery receipt.
    """
    alias NewYou.Temperament.CandidatePackage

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

    @doc """
    Match a server-read progress projection to its presentation. Answers are
    checked by ID within their own question, not by translated label or screen
    position. Optional feedback is never a scored answer. Return no answer data.
    """
    @spec validate_complete(term(), term(), term(), term()) :: :ok | {:error, :unavailable}
    def validate_complete(subject, binding, locale, %{
          binding: binding,
          locale: locale,
          answers: answers
        })
        when is_map(answers) and not is_map_key(answers, :__struct__) and
               map_size(answers) in 1..128 do
      with {:ok, questions} <- render(subject, binding, locale),
           true <- length(questions) == map_size(answers),
           true <- Enum.all?(questions, &selected?(&1, answers)) do
        :ok
      else
        _ -> @unavailable
      end
    end

    def validate_complete(_, _, _, _), do: @unavailable

    defp question(variants, id) do
      %{"text" => label, "options" => options} = Map.fetch!(variants, id)

      choices =
        options
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {key, %{"text" => text}} -> {key, text} end)

      %{id: id, label: label, options: choices}
    end

    defp selected?(%{id: question, options: options}, answers) do
      selected = Map.get(answers, question)
      Enum.any?(options, fn {id, _text} -> id === selected end)
    end
  end
end
