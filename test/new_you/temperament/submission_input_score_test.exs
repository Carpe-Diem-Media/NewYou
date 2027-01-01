defmodule NewYou.Temperament.SubmissionInputScoreTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.{CandidatePackage, Progress, SubmissionInput}
  alias NewYou.Temperament.SubmissionInput.NeutralResult

  setup do
    %{subject: subject, binding: binding} = method(1)

    answers = %{"q1" => "o1", "q2" => "o2", "q3" => "o1", "q4" => "o3"}

    row = %{
      id: "fictional-attempt-not-in-result",
      locale: "en",
      deadline: ~U[2026-10-15 12:00:00Z],
      revision: 8,
      answers: answers,
      feedback: false
    }

    %{subject: subject, binding: binding, row: row}
  end

  test "composes exact native input and scoring with immutable provenance and ties", c do
    assert {:ok, result} = calculate(c)

    expected = %{
      raw: %{"a" => 2, "b" => 1, "c" => 1, "d" => 0},
      fractions: %{"a" => {2, 4}, "b" => {1, 4}, "c" => {1, 4}, "d" => {0, 4}},
      ties: MapSet.new([MapSet.new(["b", "c"])])
    }

    assert NeutralResult.project(result) === %{
             pin: Map.take(c.binding, [:id, :version, :digest]),
             source_revision: 8,
             distribution: expected
           }

    assert {:ok, ^result} = calculate(c)
  end

  test "separate equal-score groups have no relative rank in the neutral projection", c do
    across = %{c.row | answers: %{"q1" => "o1", "q2" => "o2", "q3" => "o1", "q4" => "o2"}}
    assert {:ok, result} = calculate(%{c | row: across})

    assert NeutralResult.project(result).distribution === %{
             raw: %{"a" => 2, "b" => 2, "c" => 0, "d" => 0},
             fractions: %{"a" => {2, 4}, "b" => {2, 4}, "c" => {0, 4}, "d" => {0, 4}},
             ties: MapSet.new([MapSet.new(~w(a b)), MapSet.new(~w(c d))])
           }
  end

  test "the same option IDs score against their own question mappings", %{row: row} do
    bank = method(3)

    # In q1, o1 contributes to a and o2 to b. Only q2 reverses that
    # association. Labels, option IDs and unit weights stay unchanged.
    subject =
      bank.subject
      |> put_in(["questions", "q2", "options", "o1", "contributions"], %{"b" => 1})
      |> put_in(["questions", "q2", "options", "o2", "contributions"], %{"a" => 1})

    {:ok, pin} = CandidatePackage.validate(subject)
    binding = %{bank.binding | digest: pin}
    swapped = %{row.answers | "q1" => "o2", "q2" => "o1"}

    # The selected option IDs have identical frequencies in both revisions.
    # Only their association with q1 and q2 determines the different totals.
    for locale <- ["en", "af"] do
      first = %{row | locale: locale}
      second = %{first | answers: swapped, revision: first.revision + 1}
      assert {:ok, before} = calculate(%{subject: subject, binding: binding, row: first})
      assert {:ok, after_edit} = calculate(%{subject: subject, binding: binding, row: second})

      assert NeutralResult.project(before).distribution.raw == %{
               "a" => 3,
               "b" => 0,
               "c" => 1,
               "d" => 0
             }

      assert NeutralResult.project(after_edit).distribution.raw == %{
               "a" => 1,
               "b" => 2,
               "c" => 1,
               "d" => 0
             }
    end
  end

  test "matching saved and expected bindings still need a nonblank fictional method ID", c do
    assert {:ok, valid} = calculate(c)
    assert NeutralResult.project(valid).pin.id === c.binding.id

    for id <- ["", " \t "] do
      binding = %{c.binding | id: id}
      progress = Progress.view(c.row, binding)

      assert {:error, :unavailable} =
               SubmissionInput.prepare(c.subject, binding, c.row.locale, c.row.revision, progress)

      assert {:error, :unavailable} = calculate(%{c | binding: binding})
    end
  end

  test "matching EN and AF semantic choices and optional feedback give the same result", c do
    assert {:ok, result} = calculate(c)
    assert {:ok, ^result} = calculate(%{c | row: %{c.row | locale: "af", feedback: true}})

    assert {:error, :unavailable} =
             SubmissionInput.score(
               c.subject,
               c.binding,
               "af",
               8,
               Progress.view(c.row, c.binding)
             )
  end

  test "a later bank version or saved revision cannot replace an exact result", c do
    assert {:ok, original} = calculate(c)
    %{subject: next, binding: pin} = method(2)

    assert {:error, :unavailable} =
             SubmissionInput.score(next, pin, "en", 8, Progress.view(c.row, c.binding))

    progressed = %{c.row | answers: %{c.row.answers | "q4" => "o4"}, revision: 9}

    assert {:error, :unavailable} =
             SubmissionInput.score(
               c.subject,
               c.binding,
               "en",
               8,
               Progress.view(progressed, c.binding)
             )

    assert {:ok, revised} = calculate(%{c | subject: next, binding: pin, row: progressed})
    projection = NeutralResult.project(revised)
    assert projection.pin.version == 2
    assert projection.source_revision == 9
    assert projection.distribution.raw == %{"a" => 2, "b" => 1, "c" => 0, "d" => 1}
    assert {:ok, ^original} = calculate(c)
  end

  test "a later larger fictional bank cannot reinterpret a historical pinned distribution", c do
    historical = method(1, 25)
    future = method(2, 37)

    for locale <- ["en", "af"] do
      old_row = %{c.row | locale: locale, answers: fictional_answers([13, 6, 6, 0])}

      new_row = %{
        old_row
        | revision: old_row.revision + 1,
          answers: fictional_answers([10, 10, 10, 7])
      }

      old = Map.put(historical, :row, old_row)
      new = Map.put(future, :row, new_row)

      assert {:ok, original} = calculate(old)

      assert NeutralResult.project(original) === %{
               pin: Map.take(historical.binding, [:id, :version, :digest]),
               source_revision: old_row.revision,
               distribution: %{
                 raw: %{"a" => 13, "b" => 6, "c" => 6, "d" => 0},
                 fractions: %{"a" => {13, 25}, "b" => {6, 25}, "c" => {6, 25}, "d" => {0, 25}},
                 ties: MapSet.new([MapSet.new(~w(b c))])
               }
             }

      assert {:ok, later} = calculate(new)

      assert NeutralResult.project(later) === %{
               pin: Map.take(future.binding, [:id, :version, :digest]),
               source_revision: new_row.revision,
               distribution: %{
                 raw: %{"a" => 10, "b" => 10, "c" => 10, "d" => 7},
                 fractions: %{"a" => {10, 37}, "b" => {10, 37}, "c" => {10, 37}, "d" => {7, 37}},
                 ties: MapSet.new([MapSet.new(~w(a b c))])
               }
             }

      # Both complete projections are internally valid, but not interchangeable.
      assert {:error, :unavailable} =
               SubmissionInput.score(
                 future.subject,
                 future.binding,
                 locale,
                 old_row.revision,
                 Progress.view(old_row, historical.binding)
               )

      assert {:error, :unavailable} =
               SubmissionInput.score(
                 historical.subject,
                 historical.binding,
                 locale,
                 new_row.revision,
                 Progress.view(new_row, future.binding)
               )

      assert {:ok, ^original} = calculate(old)
      assert {:ok, ^later} = calculate(new)
    end
  end

  test "fictitious stale pins or bad selections return only unavailability", c do
    progress = Progress.view(c.row, c.binding)
    altered = put_in(c.subject, ["af", "q1", "text"], "ander toets weergawe")
    assert {:ok, alternate_pin} = CandidatePackage.validate(altered)
    refute alternate_pin == c.binding.digest

    for {subject, supplied} <- [
          {altered, progress},
          {c.subject, %{progress | binding: %{c.binding | id: "foreign-fixture"}}},
          {c.subject, %{progress | answers: %{"q1" => "o2"}}},
          {c.subject, Map.update!(progress, :answers, &Map.put(&1, "q2", "not-an-option"))},
          {c.subject, Map.update!(progress, :answers, &Map.put(&1, "feedback", "not-scored"))},
          {c.subject, nil}
        ] do
      assert {:error, :unavailable} =
               SubmissionInput.score(subject, c.binding, "en", 8, supplied)
    end
  end

  test "separate future weight or method shape is not automatically eligible", c do
    invalid = put_in(c.subject, ["questions", "q1", "weight"], 2)
    assert {:ok, ^invalid} = CandidatePackage.represent(invalid)
    changed = %{c.binding | digest: digest(invalid)}
    assert {:error, :unavailable} = calculate(%{c | subject: invalid, binding: changed})
  end

  test "returned value does not expose selected IDs, private metadata or scores in inspection",
       c do
    assert {:ok, result} = calculate(c)
    inspected = inspect(result)

    for canary <- [
          c.row.id,
          c.binding.id,
          c.binding.digest,
          "fictional-review",
          "q1",
          "o1",
          "raw"
        ] do
      refute String.contains?(inspected, canary)
    end
  end

  defp calculate(c) do
    SubmissionInput.score(
      c.subject,
      c.binding,
      c.row.locale,
      c.row.revision,
      Progress.view(c.row, c.binding)
    )
  end

  defp fictional_answers(units) do
    ~w(o1 o2 o3 o4)
    |> Enum.zip(units)
    |> Enum.flat_map(fn {option, count} -> List.duplicate(option, count) end)
    |> Enum.with_index(1)
    |> Map.new(fn {option, index} -> {"q#{index}", option} end)
  end

  defp method(version, count \\ 4) do
    seed = CandidatePackage.neutral(version)
    ids = Enum.map(1..count, &"q#{&1}")

    subject =
      Enum.reduce(~w(questions en af), %{seed | "scored" => ids}, fn field, acc ->
        Map.put(acc, field, Map.new(ids, &{&1, seed[field]["q1"]}))
      end)

    binding = %{
      id: "fictional-method-#{version}",
      version: version,
      digest: digest(subject),
      reviews: %{"methodology" => "fictional-review"}
    }

    %{subject: subject, binding: binding}
  end

  defp digest(subject) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary(subject, [:deterministic]))
    |> Base.encode16(case: :lower)
  end
end
