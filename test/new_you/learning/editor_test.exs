defmodule NewYou.Learning.EditorTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.{Course, Editor}

  test "a nested block can be added, edited, moved and removed without changing its sibling" do
    topic = Map.put(Course.topic(), "blocks", [Course.block("text")])
    lesson = Map.put(Course.lesson(), "topics", [topic])
    mod = Map.put(Course.module(), "lessons", [lesson])
    course = Map.put(Course.new(), "modules", [mod])

    assert {:ok, added, ui} =
             Editor.change(course, %{}, "editor-add", %{"id" => topic["id"], "type" => "quiz"})

    id = ui["selected"]

    fields = %{
      "id" => id,
      "title" => "Check",
      "body" => "Which?",
      "options" => "One\r\nTwo",
      "answer" => "2",
      "feedback" => "Well done"
    }

    assert {:error, _} = Editor.change(added, ui, "editor-save", %{fields | "answer" => "3"})
    assert {:ok, edited, ui} = Editor.change(added, ui, "editor-save", fields)
    assert {:ok, moved, ui} = Editor.change(edited, ui, "editor-up", %{"id" => id})

    assert [%{"answer" => 1, "options" => ["One", "Two"]}, %{"type" => "text"}] =
             hd(hd(Course.lessons(moved))["topics"])["blocks"]

    assert {:ok, ^course, _} = Editor.change(moved, ui, "editor-remove", %{"id" => id})
    assert {:error, _} = Editor.change(course, ui, "editor-remove", %{"id" => topic["id"]})
  end

  test "authors ungraded choices without a correct answer or feedback" do
    course = Course.new()
    topic = hd(hd(Course.lessons(course))["topics"])
    params = %{"id" => topic["id"], "type" => "choice"}
    assert {:ok, added, ui} = Editor.change(course, %{}, "editor-add", params)
    fields = %{"id" => ui["selected"], "title" => "Cue", "body" => "Pick one", "options" => "A"}
    assert {:error, :choice} = Editor.change(added, ui, "editor-save", fields)
    fields = %{fields | "options" => " A\r\nB "}
    assert {:ok, edited, _} = Editor.change(added, ui, "editor-save", fields)
    choice = List.last(hd(hd(Course.lessons(edited))["topics"])["blocks"])
    assert choice["options"] == ["A", "B"]
    assert Course.ready_block?(choice)
    refute Course.ready_block?(%{choice | "options" => ["A"]})
    refute Course.ready_block?(%{choice | "options" => ["A", " "]})
  end

  test "rejects unknown targets, malformed params and unsupported blocks" do
    course = Course.new()

    for params <- [
          %{},
          %{"id" => []},
          %{"id" => "missing"},
          %{"id" => course["id"], "type" => "script"}
        ] do
      assert {:error, _} = Editor.change(course, %{}, "editor-add", params)
    end
  end

  test "course settings preserve zero duration and cannot replace the outline" do
    course = Course.new()

    params = %{
      "item_id" => course["id"],
      "duration" => "0",
      "mode" => "linear",
      "title" => "Draft",
      "summary" => "Welcome",
      "cover" => course["cover"],
      "modules" => []
    }

    assert {:ok, updated, _} = Editor.change(course, %{}, "editor-save", params)
    assert updated["modules"] == course["modules"]
    assert updated["mode"] == "linear"
    assert Course.valid?(updated)
  end

  test "the library renders each editor and rejects unsafe media" do
    course = Course.new()
    topic = hd(hd(Course.lessons(course))["topics"])

    for type <- Editor.types() do
      assert {:ok, draft, ui} =
               Editor.change(course, %{}, "editor-add", %{"id" => topic["id"], "type" => type})

      html =
        NewYouWeb.LearningStudio.editor(%{
          __changed__: nil,
          course: draft,
          ui: ui,
          lang: "en",
          error: nil,
          uploads: %{}
        })
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()

      assert html =~ "studio-form-" <> ui["selected"]
      assert html =~ ~s(name="body")

      if type in ~w(audio image video download) do
        params = %{
          "id" => ui["selected"],
          "title" => "Sample",
          "body" => "Description",
          "url" => "javascript:alert(1)"
        }

        assert {:error, _} = Editor.change(draft, ui, "editor-save", params)

        assert {:ok, valid, _} =
                 Editor.change(draft, ui, "editor-save", %{
                   params
                   | "url" => "https://example.org/sample"
                 })

        assert Course.valid?(valid)
      end
    end
  end

  test "modules, lessons and topics move within their own parent" do
    course = Course.new()
    mod = hd(course["modules"])
    lesson = hd(mod["lessons"])

    for {parent, key} <- [{course, "modules"}, {mod, "lessons"}, {lesson, "topics"}] do
      assert {:ok, added, ui} = Editor.change(course, %{}, "editor-add", %{"id" => parent["id"]})
      id = ui["selected"]
      assert {:ok, moved, ui} = Editor.change(added, ui, "editor-up", %{"id" => id})
      {updated, _, _} = Editor.selection(moved, %{"selected" => parent["id"]})
      assert hd(updated[key])["id"] == id
      assert {:ok, ^added, _} = Editor.change(moved, ui, "editor-down", %{"id" => id})
      assert {:ok, ^course, _} = Editor.change(moved, ui, "editor-remove", %{"id" => id})
    end
  end

  test "duplicate renews every descendant id and keeps content" do
    course = Course.new()
    mod = hd(course["modules"])
    assert {:ok, result, _} = Editor.change(course, %{}, "editor-duplicate", %{"id" => mod["id"]})
    assert [original, copy] = result["modules"]
    assert original == mod
    assert copy["title"] == mod["title"]
    assert copy["id"] != mod["id"]
    assert hd(copy["lessons"])["id"] != hd(mod["lessons"])["id"]
    assert Course.valid?(result)
  end

  test "moves lessons and topics between parents without emptying their source" do
    course = Course.new()
    first = hd(course["modules"])
    lesson = hd(first["lessons"])
    assert {:ok, course, _} = Editor.change(course, %{}, "editor-add", %{"id" => course["id"]})
    second = List.last(course["modules"])
    move = %{"id" => lesson["id"], "target_id" => second["id"], "position" => "0"}
    assert {:error, :last_item} = Editor.change(course, %{}, "editor-move", move)
    assert {:ok, course, _} = Editor.change(course, %{}, "editor-add", %{"id" => first["id"]})
    assert {:ok, moved, _} = Editor.change(course, %{}, "editor-move", move)
    assert hd(List.last(moved["modules"])["lessons"])["id"] == lesson["id"]
    assert Course.valid?(moved)
    source_lesson = hd(hd(moved["modules"])["lessons"])
    topic = hd(source_lesson["topics"])

    assert {:ok, moved, _} =
             Editor.change(moved, %{}, "editor-add", %{"id" => source_lesson["id"]})

    assert {:ok, moved, _} =
             Editor.change(moved, %{}, "editor-move", %{
               "id" => topic["id"],
               "target_id" => lesson["id"],
               "position" => "0"
             })

    assert hd(hd(List.last(moved["modules"])["lessons"])["topics"])["id"] == topic["id"]
    assert Course.valid?(moved)

    assert {:error, _} =
             Editor.change(moved, %{}, "editor-move", %{
               "id" => topic["id"],
               "target_id" => second["id"],
               "position" => "0"
             })
  end

  test "pointer positions reorder within a parent and reject invalid destinations" do
    course = Course.new()
    assert {:ok, course, ui} = Editor.change(course, %{}, "editor-add", %{"id" => course["id"]})
    second = ui["selected"]
    first = hd(course["modules"])["id"]

    assert {:ok, reordered, _} =
             Editor.change(course, ui, "editor-move", %{
               "id" => second,
               "target_id" => course["id"],
               "position" => "0"
             })

    assert Enum.map(reordered["modules"], & &1["id"]) == [second, first]

    assert {:ok, original, _} =
             Editor.change(reordered, ui, "editor-move", %{
               "item_id" => second,
               "target_id" => course["id"],
               "position" => "end"
             })

    assert original == course

    assert {:error, :invalid} =
             Editor.change(course, ui, "editor-move", %{
               "id" => second,
               "target_id" => course["id"],
               "position" => "999"
             })
  end
end
