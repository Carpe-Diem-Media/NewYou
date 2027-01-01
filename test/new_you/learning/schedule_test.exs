defmodule NewYou.Learning.ScheduleTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.{Course, Editor, Management, Schedule}

  test "bulk schedules ordered lessons across modules and adjusts one lesson" do
    course = Course.new()
    first = hd(course["modules"])
    second = Course.module()
    course = %{course | "modules" => [first, second]}
    id = hd(second["lessons"])["id"]

    assert {:ok, scheduled, %{}} =
             Schedule.change(course, %{}, "schedule-bulk", %{"start" => "2", "interval" => "3"})

    assert Enum.map(Course.lessons(scheduled), & &1["day"]) == [2, 5]

    assert {:ok, adjusted, %{}} =
             Schedule.change(scheduled, %{}, "schedule-day", %{"item_id" => id, "day" => "9"})

    assert Enum.map(Course.lessons(adjusted), & &1["day"]) == [2, 9]
    assert course == %{course | "modules" => [first, second]}
  end

  test "rejects invalid numbers and unknown lesson without changing course" do
    course = Course.new()

    assert {:error, :invalid} =
             Schedule.change(course, %{}, "schedule-bulk", %{"start" => "0", "interval" => "1"})

    assert {:error, :invalid} =
             Schedule.change(course, %{}, "schedule-bulk", %{"start" => "1", "interval" => "-1"})

    assert {:error, :invalid} =
             Schedule.change(course, %{}, "schedule-day", %{"item_id" => "missing", "day" => "3"})
  end

  test "review follows course readiness and points to incomplete items" do
    course = Course.new()
    lesson = hd(Course.lessons(course))
    block = hd(hd(lesson["topics"])["blocks"])
    incomplete = %{course | "title" => "", "cover" => ""}
    assert not Schedule.ready?(incomplete)

    assert Enum.map(Schedule.issues(incomplete), &{&1.id, &1.kind}) == [
             {course["id"], :course_title},
             {course["id"], :cover},
             {block["id"], :activity}
           ]

    ready =
      put_in(
        course,
        [
          "modules",
          Access.at(0),
          "lessons",
          Access.at(0),
          "topics",
          Access.at(0),
          "blocks",
          Access.at(0),
          "body"
        ],
        "Content"
      )

    assert Schedule.ready?(ready)
    assert Schedule.issues(ready) == []
    unreachable = %{ready | "mode" => "scheduled", "duration" => 1}

    unreachable =
      put_in(unreachable, ["modules", Access.at(0), "lessons", Access.at(0), "day"], 2)

    refute Schedule.ready?(unreachable)
    assert [%{id: id, kind: :release_day}] = Schedule.issues(unreachable)
    assert id == lesson["id"]
  end

  test "review points to each missing publication field and its repaired draft" do
    course = Course.new()
    lesson_path = ["modules", Access.at(0), "lessons", Access.at(0)]
    lesson = get_in(course, lesson_path)
    topic_path = lesson_path ++ ["topics", Access.at(0)]
    topic = get_in(course, topic_path)

    quiz =
      Map.merge(Course.block("quiz"), %{
        "title" => "A question",
        "body" => "Choose one answer",
        "options" => ["First", "Second"],
        "feedback" => "The first is correct"
      })

    submission =
      Map.merge(Course.block("submission"), %{
        "title" => "Sample image",
        "body" => "Attach a practice image"
      })

    choice =
      Map.merge(Course.block("choice"), %{
        "title" => "Your choice",
        "body" => "Choose one option",
        "options" => ["One", "Two"]
      })

    blocks_path = topic_path ++ ["blocks"]
    ready = put_in(course, blocks_path, [quiz, submission, choice])
    assert Course.valid?(ready)
    assert Schedule.ready?(ready)
    assert Schedule.issues(ready) == []

    quiz_path = blocks_path ++ [Access.at(0)]
    submission_path = blocks_path ++ [Access.at(1)]

    cases = [
      {topic_path, "title", :topic_title, %{"title" => topic["title"]}},
      {quiz_path, "feedback", :quiz_feedback,
       %{
         "title" => quiz["title"],
         "body" => quiz["body"],
         "options" => Enum.join(quiz["options"], "\n"),
         "answer" => Integer.to_string(quiz["answer"] + 1),
         "feedback" => quiz["feedback"]
       }},
      {submission_path, "title", :submission_title,
       %{"title" => submission["title"], "body" => submission["body"]}}
    ]

    today = ~D[2027-01-01]

    params = %{
      "name" => "Practice edition",
      "start" => Date.to_iso8601(today),
      "access_days" => "0",
      "members" => ["practice-learner"]
    }

    for {item_path, field, kind, repair} <- cases do
      incomplete = put_in(ready, item_path ++ [field], "  ")
      assert {:ok, imported} = Course.import_json(Course.export_json(incomplete))
      id = get_in(imported, item_path)["id"]
      assert Course.valid?(imported)
      refute Schedule.ready?(imported)
      assert Schedule.issues(imported) == [%{id: id, kind: kind, context: lesson["title"]}]

      data = %{
        "courses" => [imported],
        "people" => [%{"id" => "practice-learner"}],
        "editions" => [],
        "attempts" => []
      }

      assert {:ok, ^data, ui} =
               Management.change(data, %{}, "manage-publish", %{"id" => imported["id"]}, today)

      assert {:error, _} = Management.change(data, ui, "manage-create", params, today)
      assert data["editions"] == []

      assert {:ok, repaired, %{"selected" => ^id}} =
               Editor.change(imported, %{}, "editor-save", Map.put(repair, "id", id))

      assert Schedule.ready?(repaired)
      assert Schedule.issues(repaired) == []
      assert get_in(repaired, item_path ++ [field]) == get_in(ready, item_path ++ [field])

      assert {:ok, published, _} =
               Management.change(
                 %{data | "courses" => [repaired]},
                 ui,
                 "manage-create",
                 params,
                 today
               )

      assert [%{"course" => ^repaired}] = published["editions"]
    end

    scheduled =
      ready
      |> Map.merge(%{"mode" => "scheduled", "duration" => 3})
      |> put_in(lesson_path ++ ["day"], 2)

    assert Schedule.ready?(scheduled)
    assert Schedule.issues(scheduled) == []
    refute Course.ready?(scheduled, 1)
    assert Course.ready?(scheduled, 2)
  end
end
