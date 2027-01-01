defmodule NewYou.Learning.ContentPickerTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Learning.{Course, Editor}
  alias NewYouWeb.LearningStudio

  test "copies a draft quiz independently into the selected topic" do
    target = Course.new()

    topic =
      target["modules"] |> hd() |> Map.fetch!("lessons") |> hd() |> Map.fetch!("topics") |> hd()

    quiz = %{
      Course.block("quiz")
      | "title" => "Check",
        "body" => "Why?",
        "options" => ["Yes", "No"],
        "feedback" => "Good"
    }

    source =
      put_in(
        Course.new(),
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        [quiz]
      )

    params = %{
      "topic_id" => topic["id"],
      "source_course_id" => source["id"],
      "source_block_id" => quiz["id"]
    }

    assert {:ok, result, ui} =
             Editor.copy_question(target, %{"selected" => topic["id"]}, [source], params)

    {copy, "blocks", _} = Editor.selection(result, ui)
    assert copy["id"] != quiz["id"]
    assert Map.delete(copy, "id") == Map.delete(quiz, "id")

    assert {:error, :invalid} =
             Editor.copy_question(target, %{"selected" => target["id"]}, [source], params)

    assert {:error, :invalid} =
             Editor.copy_question(target, %{"selected" => topic["id"]}, [], params)

    assert {:error, :invalid} =
             Editor.copy_question(target, %{"selected" => topic["id"]}, [source], %{
               params
               | "source_block_id" => hd(topic["blocks"])["id"]
             })
  end

  test "offers curated and matching draft media and quiz choices in both languages" do
    course = Course.new()

    topic =
      course["modules"] |> hd() |> Map.fetch!("lessons") |> hd() |> Map.fetch!("topics") |> hd()

    quiz = %{Course.block("quiz") | "title" => "Reusable question", "body" => "Why?"}
    image = %{Course.block("image") | "url" => "https://example.com/photo.jpg"}
    video = %{Course.block("video") | "url" => "https://example.com/video.mp4"}

    source =
      put_in(
        Course.new(),
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        [quiz, image, video]
      )

    for lang <- ~w(en af) do
      html =
        render_component(&LearningStudio.editor/1,
          course: course,
          ui: %{"selected" => topic["id"]},
          courses: [source],
          lang: lang,
          error: nil,
          error_context: nil,
          uploads: %{}
        )

      assert html =~ "Reusable question"
      assert html =~ "reuse-question"

      cover =
        render_component(&LearningStudio.editor/1,
          course: course,
          ui: %{"selected" => course["id"]},
          courses: [source],
          lang: lang,
          error: nil,
          error_context: nil,
          uploads: %{}
        )

      assert cover =~ "/images/guide/hills.jpg"
      assert cover =~ "https://example.com/photo.jpg"
      refute cover =~ "https://example.com/video.mp4"
    end
  end
end
