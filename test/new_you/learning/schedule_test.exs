defmodule NewYou.Learning.ScheduleTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.{Course, Schedule}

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
end
