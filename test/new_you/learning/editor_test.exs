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
end
