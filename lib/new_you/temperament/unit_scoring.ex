defmodule NewYou.Temperament.UnitScoring do
  @moduledoc """
  Pure, internal unit scoring for a pinned, neutral candidate package.

  The caller supplies a trusted version and digest separately from the package.
  A result counts fictional axes, not temperament labels or an interpretation.
  Each rank group is an unordered set: equal counts never acquire a tie-break.
  This function does not read attempts, persist results, or publish an assessment.
  """

  alias NewYou.Temperament.CandidatePackage

  @zero %{"a" => 0, "b" => 0, "c" => 0, "d" => 0}
  @invalid {:error, :invalid_scoring_input}

  @type result :: %{
          raw: %{required(String.t()) => non_neg_integer()},
          rank_groups: [MapSet.t(String.t())]
        }

  @doc """
  Count exactly one selected option per scored question by its configured axis.
  Unknown, incomplete, unsupported or differently pinned inputs yield one opaque error.
  """
  @spec score(term(), term(), term()) :: {:ok, result()} | {:error, :invalid_scoring_input}
  def score(%{"version" => version} = subject, %{version: version, digest: digest} = pin, answers)
      when map_size(pin) == 2 and is_integer(version) and
             is_binary(digest) and byte_size(digest) == 64 and
             is_map(answers) and not is_map_key(answers, :__struct__) and
             map_size(answers) in 1..128 do
    with true <-
           Enum.all?(answers, fn {id, choice} -> bounded_id?(id) and bounded_id?(choice) end),
         {:ok, ^digest} <- CandidatePackage.validate(subject),
         true <- map_size(answers) == map_size(subject["questions"]),
         {:ok, raw} <- count(subject["questions"], answers) do
      {:ok, %{raw: raw, rank_groups: group_by_count(raw)}}
    else
      _ -> @invalid
    end
  end

  def score(_, _, _), do: @invalid

  if Mix.env() == :test do
    @doc """
    Project the pinned neutral test policy's exact distribution. Each pair is
    {axis units, total units}; keep the original denominator even for zero axes.
    This is not a percentage of a participant or an interpretation.
    """
    @spec distribution(term(), term(), term()) ::
            {:ok,
             %{
               raw: %{required(String.t()) => non_neg_integer()},
               rank_groups: [MapSet.t(String.t())],
               fractions: %{required(String.t()) => {non_neg_integer(), pos_integer()}}
             }}
            | {:error, :invalid_scoring_input}
    def distribution(subject, pin, answers) do
      with {:ok, %{raw: raw} = result} <- score(subject, pin, answers) do
        # score/3 guarantees a complete, nonempty set of unit choices.
        total = raw |> Map.values() |> Enum.sum()
        shares = Map.new(raw, fn {axis, units} -> {axis, {units, total}} end)
        {:ok, Map.put(result, :fractions, shares)}
      end
    end
  end

  defp bounded_id?(id), do: is_binary(id) and byte_size(id) in 1..48

  defp count(questions, answers) do
    Enum.reduce_while(questions, {:ok, @zero}, fn {id, question}, {:ok, counts} ->
      case Map.fetch(question["options"], Map.get(answers, id)) do
        {:ok, %{"contributions" => contribution}} ->
          [{axis, 1}] = Map.to_list(contribution)
          {:cont, {:ok, Map.update!(counts, axis, &(&1 + 1))}}

        :error ->
          {:halt, @invalid}
      end
    end)
  end

  defp group_by_count(raw) do
    raw
    |> Enum.group_by(fn {_axis, n} -> n end, fn {axis, _n} -> axis end)
    |> Enum.sort_by(fn {n, _axes} -> n end, :desc)
    |> Enum.map(fn {_n, axes} -> MapSet.new(axes) end)
  end
end
