defmodule NewYou.Temperament.AssessmentDraftTest do
  use ExUnit.Case, async: true
  alias NewYou.Temperament.{AssessmentDraft, CandidatePackage, UnitScoring}

  setup do
    parent = CandidatePackage.neutral(7)
    pin = pin(parent)
    {:ok, draft} = AssessmentDraft.fork(parent, pin)
    %{parent: parent, pin: pin, draft: draft, form: AssessmentDraft.snapshot(draft).form}
  end

  test "changes both locale copies and prepares an explicitly versioned successor", ctx do
    original =
      {:ok,
       %{
         raw: %{"a" => 1, "b" => 0, "c" => 0, "d" => 0},
         rank_groups: [MapSet.new(["a"]), MapSet.new(~w(b c d))]
       }}

    answers = %{"q1" => "o1"}
    assert original == UnitScoring.score(ctx.parent, ctx.pin, answers)

    amended =
      ctx.form
      |> put_in(["en", "q1", "text"], "Choose a shape.")
      |> put_in(["af", "q1", "text"], "Kies ’n vorm.")
      |> put_in(["en", "q1", "options", "o1", "text"], "Square")
      |> put_in(["af", "q1", "options", "o1", "text"], "Vierkant")

    assert {:ok, edited} = AssessmentDraft.save(ctx.draft, 0, amended)
    assert %{form: ^amended, revision: 1} = AssessmentDraft.snapshot(edited)
    assert AssessmentDraft.snapshot(ctx.draft) == %{form: ctx.form, revision: 0}

    assert {:ok, %{subject: subject, pin: newer, parent_pin: previous}} =
             AssessmentDraft.prepare(edited, 1, 9)

    assert previous == ctx.pin
    assert newer == pin(subject)
    assert newer.version == 9
    refute newer.digest == ctx.pin.digest
    assert Map.take(subject, Map.keys(amended)) == amended
    assert ctx.pin == pin(ctx.parent)
    assert original == UnitScoring.score(ctx.parent, ctx.pin, answers)
    assert original == UnitScoring.score(subject, newer, answers)
  end

  test "checks the trusted version and digest independently before forking", ctx do
    assert {:ok, _} = AssessmentDraft.fork(ctx.parent, ctx.pin)

    assert {:error, :invalid_draft} =
             AssessmentDraft.fork(ctx.parent, %{ctx.pin | version: 8})

    different_parent = put_in(ctx.parent, ["en", "q1", "text"], "Choose a folder.")
    assert {:ok, _} = AssessmentDraft.fork(different_parent, pin(different_parent))
    assert {:error, :invalid_draft} = AssessmentDraft.fork(different_parent, ctx.pin)

    assert {:error, :invalid_draft} =
             AssessmentDraft.fork(ctx.parent, Map.put(ctx.pin, :extra, 0))
  end

  test "requires the supplied current revision, treats an exact save as a no-op and denies an unchanged successor",
       ctx do
    assert {:ok, same} = AssessmentDraft.save(ctx.draft, 0, ctx.form)
    assert same == ctx.draft
    assert {:error, :invalid_draft} = AssessmentDraft.prepare(same, 0, 8)
    change = put_in(ctx.form, ["en", "q1", "text"], "Choose a triangle.")
    assert {:ok, edited} = AssessmentDraft.save(same, 0, change)
    assert {:error, :stale_draft} = AssessmentDraft.save(edited, 0, change)
    assert {:error, :stale_draft} = AssessmentDraft.prepare(edited, 0, 8)
    assert {:ok, ^edited} = AssessmentDraft.save(edited, 1, change)
    assert {:error, :invalid_draft} = AssessmentDraft.prepare(edited, 1, 7)
    assert {:error, :invalid_draft} = AssessmentDraft.prepare(edited, 1, 2_147_483_648)
    assert {:ok, _} = AssessmentDraft.prepare(edited, 1, 8)
  end

  test "adds and reorders questions and cannot re-use an ID retired from that draft", ctx do
    pair = add_question(ctx.form, "q2")
    assert {:ok, expanded} = AssessmentDraft.save(ctx.draft, 0, pair)
    assert {:ok, x} = AssessmentDraft.prepare(expanded, 1, 8)
    reordered = %{pair | "scored" => ~w(q2 q1)}
    assert {:ok, rearranged} = AssessmentDraft.save(expanded, 1, reordered)
    assert {:ok, y} = AssessmentDraft.prepare(rearranged, 2, 8)
    assert x.subject["scored"] == ~w(q1 q2)
    assert y.subject["scored"] == ~w(q2 q1)
    refute x.pin.digest == y.pin.digest
    retired = drop_question(reordered, "q1")
    assert {:ok, limited} = AssessmentDraft.save(rearranged, 2, retired)
    assert {:ok, z} = AssessmentDraft.prepare(limited, 3, 8)
    assert z.subject["scored"] == ["q2"]
    assert ctx.parent["scored"] == ["q1"]
    assert {:error, :invalid_draft} = AssessmentDraft.save(limited, 3, reordered)
  end

  test "meaning tags cannot silently change or disagree across locales", ctx do
    form = put_in(ctx.form, ["af", "q1", "options", "o1", "meaning"], "other")
    assert {:error, :invalid_draft} = AssessmentDraft.save(ctx.draft, 0, form)

    uniformly_changed =
      Enum.reduce(~w(questions en af), form, fn key, acc ->
        put_in(acc, [key, "q1", "options", "o1", "meaning"], "other")
      end)

    assert {:ok, _} = CandidatePackage.represent(Map.merge(ctx.parent, uniformly_changed))
    assert {:error, :invalid_draft} = AssessmentDraft.save(ctx.draft, 0, uniformly_changed)
  end

  test "option replacements use new stable IDs and retire old IDs", ctx do
    replacement =
      Enum.reduce(~w(questions en af), ctx.form, fn key, acc ->
        update_in(acc, [key, "q1", "options"], fn options ->
          {old, remainder} = Map.pop!(options, "o1")
          Map.put(remainder, "replacement", %{old | "meaning" => "m5"})
        end)
      end)

    assert {:ok, edited} = AssessmentDraft.save(ctx.draft, 0, replacement)
    assert {:ok, next} = AssessmentDraft.prepare(edited, 1, 8)
    assert {:ok, _} = UnitScoring.score(next.subject, next.pin, %{"q1" => "replacement"})

    assert {:error, :invalid_scoring_input} =
             UnitScoring.score(next.subject, next.pin, %{"q1" => "o1"})

    assert {:error, :invalid_draft} = AssessmentDraft.save(edited, 1, ctx.form)
  end

  test "keeps question and option weight proposals for editing but never coerces them into a candidate",
       ctx do
    for draft_form <- [
          put_in(ctx.form, ["questions", "q1", "weight"], 2),
          put_in(ctx.form, ["questions", "q1", "options", "o1", "weight"], 3)
        ] do
      assert {:ok, edited} = AssessmentDraft.save(ctx.draft, 0, draft_form)
      assert %{revision: 1, form: ^draft_form} = AssessmentDraft.snapshot(edited)
      assert {:error, :invalid_candidate} = AssessmentDraft.prepare(edited, 1, 8)
    end

    assert {:error, :invalid_draft} =
             AssessmentDraft.save(
               ctx.draft,
               0,
               put_in(ctx.form, ["questions", "q1", "weight"], 0)
             )
  end

  test "rejects ungoverned fields, malformed inputs and invalid orders", ctx do
    for invalid <- [
          Map.put(ctx.form, "option_order", %{"q1" => ~w(o4 o3 o2 o1)}),
          Map.put(ctx.form, "version", 9),
          %{ctx.form | "af" => MapSet.new()},
          %{ctx.form | "scored" => ~w(q1 q1)},
          %{ctx.form | "scored" => ~w(q2)},
          %{ctx.form | "scored" => []},
          %{ctx.form | "scored" => 1},
          put_in(ctx.form, ["af", "q1", "text"], String.duplicate("x", 1025)),
          []
        ] do
      assert {:error, :invalid_draft} = AssessmentDraft.save(ctx.draft, 0, invalid)
    end
  end

  test "caps both current question size and retired identity history", ctx do
    max = Enum.reduce(2..128, ctx.form, &add_question(&2, "q#{&1}"))
    assert {:ok, full} = AssessmentDraft.save(ctx.draft, 0, max)
    assert {:error, :invalid_draft} = AssessmentDraft.save(full, 1, add_question(max, "q129"))
    empty = %{"questions" => %{}, "scored" => [], "en" => %{}, "af" => %{}}
    assert {:ok, cleared} = AssessmentDraft.save(full, 1, empty)
    assert {:error, :invalid_candidate} = AssessmentDraft.prepare(cleared, 2, 8)

    {:ok, readded} =
      AssessmentDraft.save(cleared, 2, drop_question(add_question(ctx.form, "q129"), "q1"))

    assert {:error, :invalid_draft} = AssessmentDraft.save(readded, 3, empty)
  end

  test "an exact contribution remap changes a same-version successor digest and score, not the pinned parent",
       ctx do
    change = put_in(ctx.form, ["en", "q1", "text"], "A fictional question.")

    remap =
      change
      |> put_in(["questions", "q1", "options", "o1", "contributions"], %{"d" => 1})
      |> put_in(["questions", "q1", "options", "o4", "contributions"], %{"a" => 1})

    assert {:ok, first} = AssessmentDraft.save(ctx.draft, 0, change)
    assert {:ok, second} = AssessmentDraft.save(first, 1, remap)
    assert {:ok, x} = AssessmentDraft.prepare(first, 1, 8)
    assert {:ok, y} = AssessmentDraft.prepare(second, 2, 8)
    assert x.pin.version == y.pin.version
    refute x.pin.digest == y.pin.digest

    for id <- ~w(o1 o4) do
      assert x.subject["questions"]["q1"]["options"][id]["meaning"] ==
               y.subject["questions"]["q1"]["options"][id]["meaning"]
    end

    answer = %{"q1" => "o1"}

    assert {:ok, %{raw: %{"a" => 1, "b" => 0, "c" => 0, "d" => 0}}} =
             original = UnitScoring.score(ctx.parent, ctx.pin, answer)

    assert UnitScoring.score(x.subject, x.pin, answer) == original

    assert {:ok, %{raw: %{"a" => 0, "b" => 0, "c" => 0, "d" => 1}}} =
             UnitScoring.score(y.subject, y.pin, answer)

    assert UnitScoring.score(ctx.parent, ctx.pin, answer) == original
  end

  test "rejects a retired option ID mixed into otherwise valid edits on a still-present question",
       ctx do
    replacement = swap_option(ctx.form, "o1", "fresh", "mfresh")
    assert {:ok, edited} = AssessmentDraft.save(ctx.draft, 0, replacement)
    assert {:ok, _} = AssessmentDraft.prepare(edited, 1, 8)

    clean = swap_option(replacement, "o2", "next", "mnext")
    assert {:ok, _} = AssessmentDraft.save(edited, 1, clean)

    mixed =
      put_in(swap_option(clean, "fresh", "o1", "mfirst"), ["en", "q1", "text"], "Another edit.")

    assert {:ok, _} = CandidatePackage.represent(Map.merge(ctx.parent, mixed))
    assert {:error, :invalid_draft} = AssessmentDraft.save(edited, 1, mixed)
    assert %{revision: 1, form: ^replacement} = AssessmentDraft.snapshot(edited)
  end

  defp swap_option(form, from, to, meaning) do
    Enum.reduce(~w(questions en af), form, fn key, acc ->
      update_in(acc, [key, "q1", "options"], fn options ->
        {old, remainder} = Map.pop!(options, from)
        Map.put(remainder, to, %{old | "meaning" => meaning})
      end)
    end)
  end

  defp add_question(form, id) do
    Enum.reduce(~w(questions en af), %{form | "scored" => form["scored"] ++ [id]}, fn key, acc ->
      put_in(acc, [key, id], form[key]["q1"])
    end)
  end

  defp drop_question(form, id) do
    Enum.reduce(
      ~w(questions en af),
      %{form | "scored" => List.delete(form["scored"], id)},
      fn key, acc ->
        update_in(acc, [key], &Map.delete(&1, id))
      end
    )
  end

  defp pin(subject) do
    {:ok, digest} = CandidatePackage.validate(subject)
    %{version: subject["version"], digest: digest}
  end
end
