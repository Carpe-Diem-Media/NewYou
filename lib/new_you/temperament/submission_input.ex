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
      @moduledoc """
      Inert TEST calculation, not submission acceptance or interpretation.
      Use `project/1` for the supported neutral value. Opacity describes this
      interface; it does not provide access control.
      """
      @derive {Inspect, only: []}
      @enforce_keys [:projection]
      defstruct @enforce_keys

      @typep pin :: %{id: String.t(), version: pos_integer(), digest: String.t()}
      @type projection :: %{
              pin: pin(),
              source_revision: non_neg_integer(),
              distribution: %{
                raw: %{required(String.t()) => non_neg_integer()},
                fractions: %{required(String.t()) => {non_neg_integer(), pos_integer()}},
                ties: MapSet.t(MapSet.t(String.t()))
              }
            }
      @opaque t :: %__MODULE__{projection: projection()}

      @doc false
      @spec from_distribution(pin(), non_neg_integer(), map()) :: t()
      def from_distribution(pin, revision, %{raw: raw, fractions: fractions, rank_groups: groups}) do
        ties = groups |> Enum.filter(&(MapSet.size(&1) > 1)) |> MapSet.new()

        %__MODULE__{
          projection: %{
            pin: pin,
            source_revision: revision,
            distribution: %{raw: raw, fractions: fractions, ties: ties}
          }
        }
      end

      @doc "Four neutral counts and exact shares, provenance, and unordered unresolved ties only."
      @spec project(t()) :: projection()
      def project(%__MODULE__{projection: projection}), do: projection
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
        {:ok, NeutralResult.from_distribution(input.pin, input.revision, distribution)}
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
           true <- nonblank_method_id?(binding) do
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

    @doc "Read the exact fictional saved revision as labels, not IDs or submission state."
    @spec review(term(), term(), term(), term(), term()) ::
            {:ok, [{String.t(), String.t()}]} | {:error, :unavailable}
    def review(subject, binding, locale, revision, %{revision: revision} = saved)
        when is_integer(revision) and revision >= 0 and not is_map_key(saved, :__struct__) do
      with {:ok, rows} <- PresentedQuestions.review(subject, binding, locale, saved),
           true <- nonblank_method_id?(binding) do
        {:ok, rows}
      else
        _ -> @unavailable
      end
    end

    def review(_, _, _, _, _), do: @unavailable

    defp nonblank_method_id?(%{id: id}) when is_binary(id), do: String.trim(id) != ""
    defp nonblank_method_id?(_), do: false
  end
end
