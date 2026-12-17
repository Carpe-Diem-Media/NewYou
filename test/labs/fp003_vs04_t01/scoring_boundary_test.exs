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
      ) do
    with true <- valid_request?(request, locale, answers),
         true <- valid_fixture?(fixture, questions, vectors),
         true <- label?(version) and label?(fixture_version) and version == fixture_version,
         {:ok, slots} <- find_slots(answers, questions, vectors) do
      {:ok, %{kind: :fictional_fixture, version: version, slots: slots}}
    else
      _ -> @unavailable
    end
  end

  def lookup(_request, _fixture), do: @unavailable

  defp valid_request?(request, locale, answers) do
    plain_map?(request) and map_size(request) == 3 and locale in ["en", "af"] and
      plain_map?(answers) and map_size(answers) == 2
  end

  defp valid_fixture?(fixture, questions, vectors) do
    plain_map?(fixture) and map_size(fixture) == 4 and
      plain_map?(questions) and map_size(questions) == 2 and
      plain_map?(vectors) and map_size(vectors) in 1..4
  end

  defp find_slots(answers, questions, vectors) do
    with true <- Enum.all?(questions, fn {id, options} -> label?(id) and options?(options) end),
         [{left_id, left}, {right_id, right}] <- Enum.sort(questions),
         true <- Enum.all?(vectors, &fixture_entry?(&1, left, right)),
         {:ok, left_answer} <- Map.fetch(answers, left_id),
         {:ok, right_answer} <- Map.fetch(answers, right_id),
         true <- label?(left_answer) and label?(right_answer) do
      Map.fetch(vectors, {left_answer, right_answer})
    end
  end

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

defmodule NewYou.Labs.FP003.SyntheticScoringBoundaryProof do
  use ExUnit.Case, async: true

  alias NewYou.Labs.FP003.SyntheticScoringBoundary, as: Boundary

  defmodule UnexpectedContainer do
    defstruct [:payload]
  end

  @fixture %{
    kind: :fictional_fixture,
    version: "fixture-v1",
    questions: %{"mock-a" => ["a0", "a1"], "mock-b" => ["b0", "b1"]},
    vectors: %{
      {"a0", "b1"} => {11, 2, 7, 5},
      {"a1", "b1"} => {4, 19, 8, 13}
    }
  }
  @request %{
    version: "fixture-v1",
    locale: "en",
    answers: %{"mock-a" => "a0", "mock-b" => "b1"}
  }

  test "passes through the caller's precomputed vector and marks it synthetic only" do
    expected = %{kind: :fictional_fixture, version: "fixture-v1", slots: {11, 2, 7, 5}}
    assert Boundary.lookup(@request, @fixture) == {:ok, expected}
    assert Boundary.lookup(%{@request | locale: "af"}, @fixture) == {:ok, expected}

    request = put_in(@request, [:answers, "mock-a"], "a1")
    assert {:ok, %{slots: {4, 19, 8, 13}}} = Boundary.lookup(request, @fixture)

    fixture = put_in(@fixture, [:vectors, {"a0", "b1"}], {98, 0, 4, 1})
    assert {:ok, %{slots: {98, 0, 4, 1}}} = Boundary.lookup(@request, fixture)
  end

  test "fails closed without an exact synthetic fixture and version" do
    for {request, fixture} <- [
          {%{@request | version: "fixture-v2"}, @fixture},
          {%{@request | locale: "af-ZA"}, @fixture},
          {%{@request | locale: nil}, @fixture},
          {@request, %{@fixture | kind: :approved}},
          {@request, %{@fixture | kind: :production}},
          {@request, Map.put(@fixture, :rights, :granted)},
          {@request, nil}
        ] do
      assert Boundary.lookup(request, fixture) == {:error, :unavailable}
    end
  end

  test "rejects incomplete, invalid, oversized and unlisted selections without echoing answers" do
    for answers <- [
          %{"mock-a" => "a0"},
          %{"mock-a" => "a0", "mock-b" => "b1", "mock-c" => "c0"},
          %{"mock-a" => "not-a", "mock-b" => "b1"},
          %{"mock-a" => "a0", "mock-b" => String.duplicate("x", 65)},
          %{"mock-a" => "a0", "mock-b" => "b0"},
          %{"mock-a" => "b1", "mock-b" => "a0"},
          [{"mock-a", "a0"}, {"mock-a", "a1"}, {"mock-b", "b1"}]
        ] do
      assert Boundary.lookup(%{@request | answers: answers}, @fixture) == {:error, :unavailable}
    end

    assert Boundary.lookup(Map.put(@request, :feedback, true), @fixture) == {:error, :unavailable}
  end

  test "rejects a struct in place of the question map" do
    questions = %UnexpectedContainer{payload: @fixture.questions}
    assert Boundary.lookup(@request, %{@fixture | questions: questions}) == {:error, :unavailable}
  end

  test "rejects a struct in place of the vector map" do
    vectors = %UnexpectedContainer{payload: @fixture.vectors}
    assert Boundary.lookup(@request, %{@fixture | vectors: vectors}) == {:error, :unavailable}
  end

  test "rejects a struct in place of the answer map" do
    answers = %UnexpectedContainer{payload: @request.answers}
    assert Boundary.lookup(%{@request | answers: answers}, @fixture) == {:error, :unavailable}
  end

  test "rejects malformed fixture vectors and fixture metadata instead of deriving scores" do
    for malformed <- [
          {1, 2, 3},
          {1, 2, 3, 4, 5},
          {-1, 2, 3, 4},
          {1, 2, 3, 1001},
          {1.0, 2, 3, 4},
          %{slot_1: 1, slot_2: 2, slot_3: 3, slot_4: 4}
        ] do
      fixture = put_in(@fixture, [:vectors, {"a0", "b1"}], malformed)
      assert Boundary.lookup(@request, fixture) == {:error, :unavailable}
    end

    for bad_questions <- [
          %{"mock-a" => ["a0", "a0"], "mock-b" => ["b0", "b1"]},
          %{"mock-a" => ["a0" | "a1"], "mock-b" => ["b0", "b1"]}
        ] do
      assert Boundary.lookup(@request, %{@fixture | questions: bad_questions}) ==
               {:error, :unavailable}
    end
  end
end
