defmodule NewYou.Temperament.SubmissionInputTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.{CandidatePackage, Progress, SubmissionInput}

  setup do
    subject = CandidatePackage.neutral()
    {:ok, digest} = CandidatePackage.validate(subject)

    pin = %{
      id: "fixture-candidate-private",
      version: 1,
      digest: digest,
      reviews: %{"methodology" => "fixture-review-must-not-escape"}
    }

    source = %{
      id: "fixture-attempt-must-not-escape",
      locale: "af",
      deadline: ~U[2026-10-15 12:00:00Z],
      revision: 3,
      answers: %{"q1" => "o2"},
      feedback: true
    }

    %{subject: subject, pin: pin, source: source, progress: Progress.view(source, pin)}
  end

  test "keeps only the method identity, locale, saved revision and valid choice IDs", c do
    assert {:ok, value} = SubmissionInput.prepare(c.subject, c.pin, "af", 3, c.progress)

    assert Map.from_struct(value) == %{
             pin: Map.take(c.pin, [:id, :version, :digest]),
             locale: "af",
             revision: 3,
             scored_answers: %{"q1" => "o2"}
           }

    assert {:ok, %SubmissionInput{locale: "en"}} =
             SubmissionInput.prepare(c.subject, c.pin, "en", 3, %{c.progress | locale: "en"})

    assert {:ok, ^value} =
             SubmissionInput.prepare(c.subject, c.pin, "af", 3, %{c.progress | feedback: false})
  end

  test "a later supplied revision does not change a previously built value", c do
    assert {:ok, original} = SubmissionInput.prepare(c.subject, c.pin, "af", 3, c.progress)
    changed = %{c.source | revision: 4, answers: %{"q1" => "o3"}}
    later = Progress.view(changed, c.pin)

    assert {:error, :unavailable} = SubmissionInput.prepare(c.subject, c.pin, "af", 3, later)

    assert {:ok, %SubmissionInput{revision: 4, scored_answers: %{"q1" => "o3"}}} =
             SubmissionInput.prepare(c.subject, c.pin, "af", 4, later)

    assert %SubmissionInput{revision: 3, scored_answers: %{"q1" => "o2"}} = original
  end

  test "even identical answer IDs cannot cross a different locale, revision or binding", c do
    for change <- [
          %{revision: 2},
          %{revision: 3.0},
          %{locale: "en"},
          %{binding: %{c.pin | id: "another-candidate"}},
          %{binding: %{c.pin | version: 2}},
          %{binding: %{c.pin | digest: String.duplicate("a", 64)}},
          %{binding: %{c.pin | reviews: %{}}}
        ] do
      assert {:error, :unavailable} =
               SubmissionInput.prepare(c.subject, c.pin, "af", 3, Map.merge(c.progress, change))
    end

    changed = put_in(c.subject, ["af", "q1", "text"], "Veranderde toets")
    assert {:error, :unavailable} = SubmissionInput.prepare(changed, c.pin, "af", 3, c.progress)
  end

  test "incomplete and invalid choices or malformed inputs yield one non-echoing error", c do
    for answers <- [
          %{},
          %{"q1" => "wrong-option"},
          %{"q1" => "o2", "feedback" => true},
          %{"q1" => "o2", "q2" => "o1"},
          %{"q1" => 2},
          "not-a-map-private-sentinel",
          %MapSet{}
        ] do
      assert {:error, :unavailable} =
               SubmissionInput.prepare(c.subject, c.pin, "af", 3, %{c.progress | answers: answers})
    end

    for {locale, revision} <- [{"de", 3}, {"af", -1}, {"af", nil}, {"af", 3.0}] do
      assert {:error, :unavailable} =
               SubmissionInput.prepare(c.subject, c.pin, locale, revision, %{
                 c.progress
                 | locale: locale,
                   revision: revision
               })
    end

    assert {:error, :unavailable} = SubmissionInput.prepare(c.subject, c.pin, "af", 3, nil)
  end

  test "struct containers in a candidate package yield the same opaque error", c do
    two = two_questions(c.subject)
    answers = %{"q1" => "o2", "q2" => "o3"}
    points = ["questions", "q1", "options", "o1", "contributions"]

    assert {:ok, %SubmissionInput{locale: "af", revision: 3, scored_answers: ^answers}} =
             prepare_with_own_digest(two, c, answers)

    # Each struct has the key count its position requires, so a size check alone admits it.
    for {path, container} <- [
          {["en"], MapSet.new()},
          {["af"], MapSet.new()},
          {["en", "q1", "options"], 1..4},
          {["af", "q1", "options"], 1..4},
          {points, 1..2},
          {points, MapSet.new()},
          {["questions"], MapSet.new()},
          {["questions", "q1", "options"], 1..4}
        ] do
      malformed = put_in(two, path, container)

      assert {path, prepare_with_own_digest(malformed, c, answers)} ==
               {path, {:error, :unavailable}}
    end
  end

  test "Inspect does not print the selected IDs or method pin", c do
    assert {:ok, value} = SubmissionInput.prepare(c.subject, c.pin, "af", 3, c.progress)
    inspected = inspect(value)

    for hidden <- ["q1", "o2", c.pin.id, c.pin.digest, "fixture-review", "fixture-attempt"] do
      refute String.contains?(inspected, hidden)
    end
  end

  defp two_questions(subject) do
    Enum.reduce(["questions", "en", "af"], %{subject | "scored" => ["q1", "q2"]}, fn key, acc ->
      Map.put(acc, key, %{"q1" => subject[key]["q1"], "q2" => subject[key]["q1"]})
    end)
  end

  # Pin the exact term so a digest mismatch cannot hide a container failure.
  defp prepare_with_own_digest(subject, c, answers) do
    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary(subject, [:deterministic]))
      |> Base.encode16(case: :lower)

    pin = %{c.pin | digest: digest}
    progress = Progress.view(%{c.source | answers: answers}, pin)
    SubmissionInput.prepare(subject, pin, "af", 3, progress)
  end
end
