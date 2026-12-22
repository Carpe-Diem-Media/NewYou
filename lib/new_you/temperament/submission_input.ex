if Mix.env() == :test do
  defmodule NewYou.Temperament.SubmissionInput do
    @moduledoc """
    A TEST-only value for preparing complete inputs from a fictional progress projection.

    The expected method binding, locale and revision come from the caller. Matching
    them is a structural check, not proof of current authority or of accepted
    submission. The snapshot retains no approval, feedback, attempt or right data.
    """

    alias NewYou.Temperament.{PresentedQuestions, UnitScoring}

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

    defmodule NeutralResult do
      @moduledoc "Inert neutral calculation; not submission acceptance or interpretation."
      @derive {Inspect, only: []}
      @enforce_keys [:pin, :source_revision, :distribution]
      defstruct @enforce_keys

      @type t :: %__MODULE__{
              pin: %{id: String.t(), version: pos_integer(), digest: String.t()},
              source_revision: non_neg_integer(),
              distribution: %{
                raw: %{required(String.t()) => non_neg_integer()},
                rank_groups: [MapSet.t(String.t())],
                fractions: %{required(String.t()) => {non_neg_integer(), pos_integer()}}
              }
            }
    end

    @doc """
    Calculate and retain provenance for the exact validated fictional revision.
    Do not return selected options, locale labels or optional feedback.
    A result does not accept a submission, authorize access or imply availability.
    """
    @spec score(term(), term(), term(), term(), term()) ::
            {:ok, NeutralResult.t()} | {:error, :unavailable}
    def score(subject, binding, locale, revision, progress) do
      with {:ok, input} <- prepare(subject, binding, locale, revision, progress),
           scorer_pin = Map.take(input.pin, [:version, :digest]),
           {:ok, distribution} <-
             UnitScoring.distribution(subject, scorer_pin, input.scored_answers) do
        {:ok,
         %NeutralResult{
           pin: input.pin,
           source_revision: input.revision,
           distribution: distribution
         }}
      else
        _ -> @unavailable
      end
    end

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
      with :ok <- PresentedQuestions.validate_complete(subject, binding, locale, saved),
           true <- String.trim(binding.id) != "" do
        {:ok,
         %__MODULE__{
           pin: Map.take(binding, [:id, :version, :digest]),
           locale: locale,
           revision: revision,
           scored_answers: answers
         }}
      else
        _ -> @unavailable
      end
    end

    def prepare(_, _, _, _, _), do: @unavailable
  end
end
