defmodule NewYou.Learning.ProgressTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.{Course, Progress}

  @today ~D[2026-12-28]
  setup do
    quiz = %{Course.block("quiz") | "options" => ["Yes", "No"], "answer" => 1}
    topic = %{Course.topic() | "blocks" => [quiz]}
    first = %{Course.lesson() | "topics" => [topic]}
    second = %{Course.lesson() | "day" => 2}
    mod = %{Course.module() | "lessons" => [first, second]}
    course = %{Course.new() | "mode" => "hybrid", "modules" => [mod]}

    ed = %{
      "id" => "e",
      "start" => Date.to_iso8601(@today),
      "course" => course,
      "members" => ["p"],
      "access_days" => 3
    }

    %{ed: ed, a: Progress.attempt(ed, "p", @today), first: first, second: second, quiz: quiz}
  end

  test "a previously stored unreadable image cannot satisfy a required submission", %{
    ed: edition,
    a: attempt,
    first: lesson
  } do
    block = Course.block("submission")
    edition = with_first_activity(edition, block)
    attempt = put_in(attempt, ["responses", block["id"]], "data:image/png;base64,iVBORw0KGgo=")
    assert {:error, [missing]} = Progress.complete(edition, attempt, lesson["id"], @today)
    assert missing == block["id"]
  end

  test "calendar, prerequisite, membership and expiry are independent", %{ed: e, a: a, second: l} do
    assert :future == Progress.status(e, a, l, @today)
    assert :prerequisite == Progress.status(e, a, l, Date.add(@today, 1))
    assert :expired == Progress.status(e, a, l, Date.add(@today, 3))
    assert :expired == Progress.status(%{e | "members" => []}, a, l, @today)
    assert {:error, :locked} = Progress.update(e, a, l["id"], %{}, @today)
    assert :available == Progress.status(put_in(e, ["course", "mode"], "free"), a, l, @today)
  end

  test "paused editions and suspended learners cannot update or finish lessons", %{
    ed: ed,
    a: attempt,
    first: lesson
  } do
    for locked <- [Map.put(ed, "paused", true), Map.put(ed, "suspended", ["p"])] do
      assert :expired == Progress.status(locked, attempt, lesson, @today)
      assert {:error, :locked} = Progress.update(locked, attempt, lesson["id"], %{}, @today)
      assert {:error, :locked} = Progress.complete(locked, attempt, lesson["id"], @today)
    end
  end

  test "a late joiner keeps the shared day but relative release uses their own start", %{
    ed: e,
    second: l
  } do
    day = Date.add(@today, 1)
    a = Progress.attempt(e, "p", day)
    assert :available == Progress.status(put_in(e, ["course", "mode"], "scheduled"), a, l, day)
    relative = put_in(e, ["course", "mode"], "relative")
    assert :future == Progress.status(relative, a, l, day)
    final = %{l | "day" => 3}
    assert :available == Progress.status(relative, a, final, Date.add(day, 2))
    assert :expired == Progress.status(relative, a, final, Date.add(day, 3))

    assert :expired ==
             Progress.status(
               put_in(e, ["course", "mode"], "scheduled"),
               a,
               final,
               Date.add(day, 2)
             )
  end

  test "wrong answers are retained, successful retries never duplicate progress", %{
    ed: e,
    a: a,
    first: f,
    second: l,
    quiz: q
  } do
    {:ok, a} = Progress.update(e, a, f["id"], %{q["id"] => "0", "extra" => "ignored"}, @today)
    refute Map.has_key?(a["responses"], "extra")
    assert {:error, [_]} = Progress.complete(e, a, f["id"], @today)
    {:ok, a} = Progress.update(e, a, f["id"], %{q["id"] => "1"}, @today)
    {:ok, passed} = Progress.complete(e, a, f["id"], @today)
    assert {:ok, ^passed} = Progress.complete(e, passed, f["id"], @today)
    assert 50 == Progress.percent(e, passed)
    assert :future == Progress.status(e, passed, l, @today)
    assert {:ok, finished} = Progress.complete(e, passed, l["id"], Date.add(@today, 1))
    assert finished["completed"] == "2026-12-29"
    assert 100 == Progress.percent(e, finished)
  end

  test "a choice requires one valid selection and never counts as a quiz", %{
    ed: ed,
    a: attempt,
    first: lesson
  } do
    choice = %{Course.block("choice") | "body" => "Pick one", "options" => ["A", "B"]}
    id = choice["id"]
    ed = with_first_activity(ed, choice)
    lesson_id = lesson["id"]
    assert {:error, [^id]} = Progress.complete(ed, attempt, lesson_id, @today)

    for invalid <- ["2", "-1", "01", %{"0" => "A"}] do
      assert {:ok, draft} = Progress.update(ed, attempt, lesson_id, %{id => invalid}, @today)
      refute Map.has_key?(draft["responses"], id)
      stale = put_in(attempt, ["responses", id], invalid)
      assert {:error, [^id]} = Progress.complete(ed, stale, lesson_id, @today)
    end

    for value <- ["0", "1"] do
      assert {:ok, draft} = Progress.update(ed, attempt, lesson_id, %{id => value}, @today)
      assert draft["responses"][id] == value
      assert {:ok, _} = Progress.complete(ed, draft, lesson_id, @today)
      first = hd(Course.lessons(ed["course"]))
      assert %{total: 0, percent: 100} = Progress.score(ed["course"], first, draft["responses"])
    end
  end

  test "form fields save independently of completion and require a response to each prompt", %{
    ed: ed,
    a: a,
    first: lesson
  } do
    form = %{Course.block("form") | "body" => "Practice", "options" => ["What?", "When?"]}
    id = form["id"]

    ed = with_first_activity(ed, form)

    {:ok, draft} =
      Progress.update(ed, a, lesson["id"], %{id => %{"0" => "Read", "1" => ""}}, @today)

    assert draft["responses"][id]["0"] == "Read"
    assert {:error, [^id]} = Progress.complete(ed, draft, lesson["id"], @today)

    {:ok, filled} =
      Progress.update(ed, draft, lesson["id"], %{id => %{"0" => "Read", "1" => "Today"}}, @today)

    assert {:ok, _} = Progress.complete(ed, filled, lesson["id"], @today)
  end

  defp with_first_activity(ed, block) do
    put_in(
      ed,
      [
        "course",
        "modules",
        Access.at(0),
        "lessons",
        Access.at(0),
        "topics",
        Access.at(0),
        "blocks"
      ],
      [block]
    )
  end
end
