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
    def prepare(
          subject,
          binding,
          locale,
          revision,
          %{revision: revision, answers: answers} = saved
        )
        when is_integer(revision) and revision >= 0 and not is_map_key(saved, :__struct__) do
      case PresentedQuestions.validate_complete(subject, binding, locale, saved) do
        :ok ->
          {:ok,
           %__MODULE__{
             pin: Map.take(binding, [:id, :version, :digest]),
             locale: locale,
             revision: revision,
             scored_answers: answers
           }}

        _ ->
          @unavailable
      end
    end

    def prepare(_, _, _, _, _), do: @unavailable
  end
end
