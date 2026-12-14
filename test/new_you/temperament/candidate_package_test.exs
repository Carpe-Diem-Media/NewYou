defmodule NewYou.Temperament.CandidatePackageTest do
  use ExUnit.Case, async: true
  alias NewYou.Temperament.CandidatePackage
  import NewYou.CandidateFixtures

  test "AC034 FI02: stable semantic IDs bind both translations independently of map order" do
    original = package()
    assert {:ok, digest} = CandidatePackage.validate(original)
    assert byte_size(digest) == 64
    assert {:ok, ^digest} = CandidatePackage.validate(Jason.decode!(Jason.encode!(original)))

    reordered =
      update_in(original, ["af", "q1", "options"], fn rows ->
        rows |> Enum.reverse() |> Map.new()
      end)

    assert {:ok, ^digest} = CandidatePackage.validate(reordered)

    pair =
      Enum.reduce(~w(questions en af), original, fn key, acc ->
        put_in(acc, [key, "q2"], acc[key]["q1"])
      end)

    assert {:ok, first} = CandidatePackage.validate(%{pair | "scored" => ["q1", "q2"]})
    assert {:ok, second} = CandidatePackage.validate(%{pair | "scored" => ["q2", "q1"]})
    refute first == second

    changed = put_in(original, ["af", "q1", "text"], "Ander toets")
    assert {:ok, other} = CandidatePackage.validate(changed)
    refute other == digest

    for bad <- [
          Map.delete(original, "af"),
          put_in(original, ["af", "q1", "options", "o1", "meaning"], "m2"),
          put_in(original, ["en", "q1", "options", "o1", "text"], " "),
          put_in(original, ["en", "q1", "options"], %{}),
          put_in(original, ["af", "q1", "text"], String.duplicate("x", 1025)),
          Map.put(original, "approved", true)
        ] do
      assert {:error, :invalid_candidate} = CandidatePackage.validate(bad)
    end
  end

  test "AC004/055 FI04: only a bounded inert synthetic shape, never activation of future features" do
    m = package()

    for bad <- [
          nil,
          %{},
          %{m | "source" => "commercial"},
          %{m | "version" => 0},
          %{m | "questions" => %{}},
          %{m | "scored" => ["q1", "q1"]},
          %{m | "scored" => []},
          %{m | "tie_breaks" => ["q1"]},
          %{m | "distance_thresholds" => [1]},
          %{m | "policy" => %{}},
          put_in(m, ["questions", "q1", "weight"], 2),
          put_in(m, ["questions", "q1", "options", "o1", "weight"], 2),
          put_in(m, ["questions", "q1", "options", "o1", "contributions"], %{"a" => 1, "b" => 1}),
          put_in(m, ["questions", "q1", "options", "o1", "contributions"], %{"b" => 1}),
          put_in(m, ["questions", "q1", "options", "o1", "contributions"], %{"a" => 1.0}),
          put_in(m, ["questions", "q1", "options", "o1", "meaning"], "m2"),
          Map.put(m, "questions", Map.new(1..129, &{"q#{&1}", %{}}))
        ] do
      assert {:error, :invalid_candidate} = CandidatePackage.validate(bad)
    end
  end
end
