if Mix.env() == :test do
  defmodule NewYou.Temperament.SubmissionInput do
    @moduledoc """
    A TEST-only value for preparing complete inputs from a fictional progress projection.

    The expected method binding, locale and revision come from the caller. Matching
    them is a structural check, not proof of current authority or of accepted
    submission. The snapshot retains no approval, feedback, attempt or right data.
    """

    alias NewYou.Temperament.PresentedQuestions

    @derive {Inspect, only: []}
    @enforce_keys [:pin, :locale, :revision, :scored_answers]
    defstruct @enforce_keys

    @typep pin :: %{id: String.t(), version: pos_integer(), digest: String.t()}
    @opaque t :: %__MODULE__{
              pin: pin(),
              locale: String.t(),
              revision: non_neg_integer(),
              scored_answers: %{String.t() => String.t()}
            }

    @unavailable {:error, :unavailable}

    @doc "Prepare the exact validated fictional value; do not perform or acknowledge a submission."
    @spec prepare(term(), term(), term(), term(), term()) :: {:ok, t()} | {:error, :unavailable}
    def prepare(subject, binding, locale, revision, saved) do
      with {:ok, _rows} <- review(subject, binding, locale, revision, saved) do
        {:ok,
         %__MODULE__{
           pin: Map.take(binding, [:id, :version, :digest]),
           locale: locale,
           revision: revision,
           scored_answers: saved.answers
         }}
      end
    end

    @doc "Read the exact fictional saved revision as labels, not IDs or submission state."
    @spec review(term(), term(), term(), term(), term()) ::
            {:ok, [{String.t(), String.t()}]} | {:error, :unavailable}
    def review(subject, binding, locale, revision, %{revision: revision} = saved)
        when is_integer(revision) and revision >= 0 and not is_map_key(saved, :__struct__) do
      PresentedQuestions.review(subject, binding, locale, saved)
    end

    def review(_, _, _, _, _), do: @unavailable
  end
end
