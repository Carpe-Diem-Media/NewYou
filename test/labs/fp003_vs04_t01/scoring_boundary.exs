defmodule NewYou.Labs.FP003.SyntheticScoringBoundary do
  @moduledoc """
  A standalone proof helper that looks up caller-supplied fictional vectors.
  It does not calculate scores, verify approvals, or authorize any operation.
  """

  @unavailable {:error, :unavailable}

  defguardp plain_map?(value) when is_map(value) and not is_map_key(value, :__struct__)

  def lookup(
        %{version: version, locale: locale, answers: answers} = request,
        %{
          kind: :fictional_fixture,
          version: fixture_version,
          questions: questions,
          vectors: vectors
        } =
          fixture
      )
      when plain_map?(request) and map_size(request) == 3 and
             plain_map?(fixture) and map_size(fixture) == 4 and
             locale in ["en", "af"] and
             is_binary(version) and byte_size(version) in 1..64 and
             is_binary(fixture_version) and byte_size(fixture_version) in 1..64 and
             version == fixture_version and
             plain_map?(answers) and map_size(answers) == 2 and
             plain_map?(questions) and map_size(questions) == 2 and
             plain_map?(vectors) and map_size(vectors) in 1..4 do
    with true <- Enum.all?(questions, fn {id, options} -> label?(id) and options?(options) end),
         [{left_id, left}, {right_id, right}] <- Enum.sort(questions),
         true <- Enum.all?(vectors, &fixture_entry?(&1, left, right)),
         {:ok, left_answer} <- Map.fetch(answers, left_id),
         {:ok, right_answer} <- Map.fetch(answers, right_id),
         true <- label?(left_answer) and label?(right_answer),
         {:ok, slots} <- Map.fetch(vectors, {left_answer, right_answer}) do
      {:ok, %{kind: :fictional_fixture, version: version, slots: slots}}
    else
      _ -> @unavailable
    end
  end

  def lookup(_request, _fixture), do: @unavailable

  defp label?(value), do: is_binary(value) and byte_size(value) in 1..64

  defp options?([first, second]), do: label?(first) and label?(second) and first != second
  defp options?(_), do: false

  defp fixture_entry?({{left_answer, right_answer}, {a, b, c, d}}, left, right) do
    label?(left_answer) and label?(right_answer) and
      left_answer in left and right_answer in right and
      Enum.all?([a, b, c, d], &(is_integer(&1) and &1 in 0..1000))
  end

  defp fixture_entry?(_, _, _), do: false
end
