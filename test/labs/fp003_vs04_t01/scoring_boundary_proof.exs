ExUnit.start()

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
