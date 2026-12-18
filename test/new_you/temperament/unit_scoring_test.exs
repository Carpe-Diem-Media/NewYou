defmodule NewYou.Temperament.UnitScoringTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.{CandidatePackage, UnitScoring}

  setup do
    subject = subject(4)
    %{subject: subject, pin: pin(subject)}
  end

  test "returns every dimension including zero and preserves a tie for second", ctx do
    selected = %{"q1" => "o1", "q2" => "o2", "q3" => "o1", "q4" => "o3"}

    expected =
      {:ok,
       %{
         raw: %{"a" => 2, "b" => 1, "c" => 1, "d" => 0},
         rank_groups: [MapSet.new(["a"]), MapSet.new(["b", "c"]), MapSet.new(["d"])]
       }}

    assert UnitScoring.score(ctx.subject, ctx.pin, selected) == expected
    assert UnitScoring.score(ctx.subject, ctx.pin, selected) == expected
  end

  test "reversing the allowed edition presentation does not change counts or ties", ctx do
    revised =
      put_in(ctx.subject, ["policy"], NewYou.CandidateFixtures.revised_package()["policy"])

    choices = selections(ctx.subject, ~w(o4 o1 o4 o2))
    assert ctx.subject["policy"]["presentation"] == ~w(a b c d)
    assert revised["policy"]["presentation"] == ~w(d c b a)
    assert ctx.pin.digest != pin(revised).digest

    expected =
      {:ok,
       %{
         raw: %{"a" => 1, "b" => 1, "c" => 0, "d" => 2},
         rank_groups: [MapSet.new(["d"]), MapSet.new(~w(a b)), MapSet.new(["c"])]
       }}

    assert UnitScoring.score(ctx.subject, ctx.pin, choices) == expected
    assert UnitScoring.score(revised, pin(revised), choices) == expected
  end

  test "top ties and a four-way tie remain unordered groups", ctx do
    for {choices, expected} <- [
          {~w(o1 o2 o2 o1), [MapSet.new(~w(a b)), MapSet.new(~w(c d))]},
          {~w(o1 o2 o3 o4), [MapSet.new(~w(a b c d))]}
        ] do
      assert {:ok, %{rank_groups: ^expected}} =
               UnitScoring.score(ctx.subject, ctx.pin, selections(ctx.subject, choices))
    end
  end

  test "four equal zeroes cannot masquerade as a result for unanswered questions", ctx do
    assert UnitScoring.score(ctx.subject, ctx.pin, %{}) == {:error, :invalid_scoring_input}
  end

  test "option contribution, not option ordinal or locale display order, chooses the axis" do
    subject = subject(1)

    subject =
      subject
      |> put_in(["questions", "q1", "options", "o1", "contributions"], %{"d" => 1})
      |> put_in(["questions", "q1", "options", "o4", "contributions"], %{"a" => 1})

    expected =
      {:ok,
       %{
         raw: %{"a" => 0, "b" => 0, "c" => 0, "d" => 1},
         rank_groups: [MapSet.new(["d"]), MapSet.new(~w(a b c))]
       }}

    for {locale, display_ids, label} <- [
          {"en", ~w(o2 o3 o4 o1), "One"},
          {"af", ~w(o1 o4 o3 o2), "Een"}
        ] do
      chosen =
        Enum.find(display_ids, fn id -> subject[locale]["q1"]["options"][id]["text"] == label end)

      assert expected == UnitScoring.score(subject, pin(subject), %{"q1" => chosen})
    end
  end

  test "version and digest must independently agree with the trusted pin", ctx do
    choices = selections(ctx.subject, ~w(o1 o2 o3 o4))
    assert {:ok, _} = UnitScoring.score(ctx.subject, ctx.pin, choices)

    for wrong <- [
          %{ctx.pin | version: 2},
          %{ctx.pin | digest: String.duplicate("a", 64)},
          Map.put(ctx.pin, :unused, true),
          %{version: 1},
          %{}
        ] do
      assert UnitScoring.score(ctx.subject, wrong, choices) == {:error, :invalid_scoring_input}
    end

    changed = put_in(ctx.subject, ["af", "q1", "text"], "Fiktiewe hersiening")
    assert {:ok, _} = UnitScoring.score(changed, pin(changed), choices)
    assert UnitScoring.score(changed, ctx.pin, choices) == {:error, :invalid_scoring_input}
  end

  test "future weights and changed locale semantic identities are not unit-scoring approval",
       ctx do
    choices = selections(ctx.subject, ~w(o1 o2 o3 o4))

    for different <- [
          put_in(ctx.subject, ["questions", "q1", "weight"], 2),
          put_in(ctx.subject, ["questions", "q1", "options", "o1", "weight"], 2),
          put_in(ctx.subject, ["questions", "q1", "options", "o1", "contributions"], %{"a" => 2}),
          put_in(ctx.subject, ["af", "q1", "options", "o1", "meaning"], "different")
        ] do
      # Exact candidate bytes are pinned; failure must be validation, not a stale digest.
      assert UnitScoring.score(different, content_pin(different), choices) ==
               {:error, :invalid_scoring_input}
    end
  end

  test "rejects incomplete, foreign, feedback-only, oversized or malformed selections without echoing values",
       ctx do
    valid = selections(ctx.subject, ~w(o1 o2 o3 o4))
    assert {:ok, _} = UnitScoring.score(ctx.subject, ctx.pin, valid)
    foreign = valid |> Map.delete("q1") |> Map.put("q5", "o1")
    feedback = valid |> Map.delete("q1") |> Map.put("feedback", "neutral-note")

    for invalid <- [
          Map.delete(valid, "q1"),
          foreign,
          feedback,
          Map.put(valid, "q1", "wrong"),
          Map.put(valid, "q1", String.duplicate("x", 49)),
          Map.put(valid, "q1", 1),
          Map.put(valid, "q1", %{}),
          nil,
          [],
          MapSet.new(valid)
        ] do
      assert UnitScoring.score(ctx.subject, ctx.pin, invalid) == {:error, :invalid_scoring_input}
    end
  end

  test "maximum neutral bank is accepted; one extra question or selection is not" do
    subject = subject(128)
    answers = Map.new(subject["scored"], &{&1, "o4"})

    assert {:ok, %{raw: %{"d" => 128, "a" => 0, "b" => 0, "c" => 0}}} =
             UnitScoring.score(subject, pin(subject), answers)

    assert UnitScoring.score(subject, pin(subject), Map.put(answers, "q129", "o4")) ==
             {:error, :invalid_scoring_input}

    # Test the bank limit at its owning seam; with 129 corresponding answers the
    # scoring boundary can (and should) reject by answer count before validation.
    large = subject(129)
    large_answers = Map.put(answers, "q129", "o4")
    assert Map.keys(large_answers) |> MapSet.new() == MapSet.new(large["scored"])
    assert {:error, :invalid_candidate} = CandidatePackage.validate(large)

    assert UnitScoring.score(large, content_pin(large), large_answers) ==
             {:error, :invalid_scoring_input}
  end

  test "non-package terms and non-plain locale containers are refused", ctx do
    two = subject(2)
    good_answers = selections(two, ~w(o1 o2))
    assert {:ok, _} = UnitScoring.score(two, pin(two), good_answers)
    assert UnitScoring.score(nil, ctx.pin, good_answers) == {:error, :invalid_scoring_input}
    bad = %{two | "en" => MapSet.new()}

    assert UnitScoring.score(bad, content_pin(bad), good_answers) ==
             {:error, :invalid_scoring_input}
  end

  defp selections(subject, options), do: subject["scored"] |> Enum.zip(options) |> Map.new()

  defp subject(count) do
    seed = CandidatePackage.neutral()
    ids = Enum.map(1..count, &"q#{&1}")

    Enum.reduce(["questions", "en", "af"], %{seed | "scored" => ids}, fn key, acc ->
      Map.put(acc, key, Map.new(ids, &{&1, seed[key]["q1"]}))
    end)
  end

  defp content_pin(subject) do
    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary(subject, [:deterministic]))
      |> Base.encode16(case: :lower)

    %{version: subject["version"], digest: digest}
  end

  defp pin(subject) do
    {:ok, digest} = CandidatePackage.validate(subject)
    %{version: subject["version"], digest: digest}
  end
end
