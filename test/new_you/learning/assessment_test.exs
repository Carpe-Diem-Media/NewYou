defmodule NewYou.Learning.AssessmentTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.{Assessment, Course, Progress}

  test "legacy files load with defaults and new settings are strictly validated" do
    legacy = Map.drop(Course.new(), ~w(award pass_percent))
    assert Course.valid?(legacy)
    assert {:ok, copy} = Course.import_json(Course.export_json(legacy))
    assert copy["pass_percent"] == 100
    assert copy["award"]["template"] == "classic"
    refute Course.valid?(Map.delete(copy, "award"))
    refute Course.valid?(put_in(copy, ["award", "extra"], true))
    refute Course.valid?(put_in(copy, ["award", "template"], "unknown"))
    refute Course.valid?(put_in(copy, ["award", "title"], 42))

    for value <- [0, 101, "50", 90.5],
        do: refute(Course.valid?(Map.put(copy, "pass_percent", value)))
  end

  test "selection, preview and settings are scoped to a draft" do
    first = Course.new()
    second = Map.drop(Course.new(), ~w(award pass_percent))
    data = %{"courses" => [first, second], "editions" => [%{"course" => second}]}
    id = second["id"]

    assert {:ok, ^data, ui} =
             Assessment.change(data, %{}, "assessment-course", %{"course_id" => id})

    assert {:ok, updated, ui} =
             Assessment.change(data, ui, "assessment-quiz", %{
               "course_id" => id,
               "pass_percent" => "75"
             })

    params = %{
      "course_id" => id,
      "certificate" => "true",
      "title" => "Award",
      "issuer" => "School",
      "message" => "Well done",
      "template" => "modern"
    }

    assert {:ok, ^updated, preview} = Assessment.change(updated, ui, "assessment-preview", params)
    assert {:ok, saved, _} = Assessment.change(updated, preview, "assessment-award", params)
    assert [^first, draft] = saved["courses"]
    assert draft["pass_percent"] == 75
    assert draft["certificate"]
    assert draft["award"] == Map.take(params, ~w(title issuer message template))
    assert saved["editions"] == data["editions"]

    assert {:error, :invalid} =
             Assessment.change(data, ui, "assessment-award", %{
               params
               | "course_id" => first["id"]
             })

    assert {:error, :invalid} =
             Assessment.change(data, ui, "assessment-award", %{params | "message" => []})

    assert {:error, :invalid} =
             Assessment.change(data, ui, "assessment-quiz", %{
               "course_id" => id,
               "pass_percent" => "50%"
             })
  end

  test "lesson scoring spans topics, requires every answer and preserves required actions" do
    q = fn -> %{Course.block("quiz") | "options" => ["Yes", "No"]} end
    a = q.()
    b = q.()
    action = Course.block("action")

    lesson = %{
      Course.lesson()
      | "topics" => [
          %{Course.topic() | "blocks" => [a]},
          %{Course.topic() | "blocks" => [b, action]}
        ]
    }

    course =
      Map.merge(Course.new(), %{
        "modules" => [%{Course.module() | "lessons" => [lesson]}],
        "pass_percent" => 50
      })

    today = ~D[2026-12-28]

    edition = %{
      "course" => course,
      "id" => "e",
      "members" => ["p"],
      "start" => "2026-12-28",
      "access_days" => 0
    }

    attempt = Progress.attempt(edition, "p", today)
    id = lesson["id"]
    {:ok, partial} = Progress.update(edition, attempt, id, %{a["id"] => "0"}, today)
    assert {:error, missing} = Progress.complete(edition, partial, id, today)
    assert b["id"] in missing
    {:ok, answered} = Progress.update(edition, partial, id, %{b["id"] => "1"}, today)
    assert %{percent: 50, passed?: true} = Progress.score(course, lesson, answered["responses"])
    assert {:error, [required]} = Progress.complete(edition, answered, id, today)
    assert required == action["id"]
    {:ok, ready} = Progress.update(edition, answered, id, %{action["id"] => "yes"}, today)
    assert {:ok, _} = Progress.complete(edition, ready, id, today)
    legacy = put_in(edition, ["course"], Map.drop(course, ~w(award pass_percent)))
    assert {:error, [_]} = Progress.complete(legacy, ready, id, today)
    {:ok, retry} = Progress.update(legacy, ready, id, %{b["id"] => "0"}, today)
    assert {:ok, _} = Progress.complete(legacy, retry, id, today)
  end
end
