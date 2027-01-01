defmodule NewYouWeb.LearningPlayerTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYouWeb.LearningPlayer

  defp assigns do
    blocks = [
      %{
        "id" => "q",
        "type" => "quiz",
        "title" => "Question",
        "body" => "Pick one",
        "options" => ["One", "Two"],
        "answer" => 1,
        "feedback" => "Try again",
        "url" => ""
      },
      %{
        "id" => "r",
        "type" => "reflection",
        "title" => "Reflection",
        "body" => "Write",
        "options" => [],
        "answer" => 0,
        "feedback" => "",
        "url" => ""
      }
    ]

    lesson = %{
      "id" => "l1",
      "title" => "First",
      "day" => 1,
      "layout" => "exercise",
      "topics" => [%{"id" => "t", "title" => "Practice", "blocks" => blocks}]
    }

    next = %{lesson | "id" => "l2", "title" => "Next", "day" => 2}

    course = %{
      "id" => "c",
      "title" => "Course",
      "certificate" => true,
      "mode" => "linear",
      "modules" => [%{"id" => "m", "title" => "Module", "lessons" => [lesson, next]}]
    }

    edition = %{
      "id" => "e",
      "name" => "Edition",
      "course" => course,
      "start" => "2026-01-01",
      "access_days" => 0,
      "members" => ["p"]
    }

    attempt = %{
      "id" => "a",
      "edition_id" => "e",
      "person_id" => "p",
      "started" => "2026-01-01",
      "current" => "l1",
      "done" => [],
      "responses" => %{"q" => "0", "r" => "Private answer"},
      "completed" => nil,
      "bookmarks" => []
    }

    %{
      lang: "en",
      person: %{"name" => "Learner"},
      today: ~D[2026-01-01],
      edition: edition,
      attempt: attempt,
      lesson: lesson,
      uploads: %{},
      ui: %{"incorrect" => ["q"]},
      error: nil,
      preview: false
    }
  end

  test "renders progress, saved responses, and quiz feedback with a single lesson form" do
    html = render_component(&LearningPlayer.player/1, assigns())
    assert html =~ "First"
    assert html =~ "Practice"
    assert html =~ "Private answer"
    assert html =~ "Try again"
    assert html =~ ~s(name="response[q]")
    assert html =~ ~s(value="0")
    assert html =~ ~s(phx-submit="complete")
    assert html =~ "Complete the previous"
  end

  test "quiz and required activity errors link to their own controls in both languages" do
    attrs = assigns()
    [topic] = attrs.lesson["topics"]
    [quiz, reflection] = topic["blocks"]
    quiz = %{quiz | "feedback" => ""}

    form = %{
      "id" => "f",
      "type" => "form",
      "title" => "Form",
      "body" => "Write",
      "options" => ["Field"]
    }

    action = %{"id" => "a1", "type" => "action", "title" => "Action", "body" => "Complete"}

    lesson = %{
      attrs.lesson
      | "topics" => [%{topic | "blocks" => [quiz, form, action, reflection]}]
    }

    for {lang, message, feedback} <- [
          {"en", "Check the answers and required activities below.", "Try again."},
          {"af", "Gaan die antwoorde en vereiste aktiwiteite hieronder na.", "Probeer weer."}
        ] do
      props = %{
        attrs
        | lesson: lesson,
          lang: lang,
          ui: %{"incorrect" => ["q", "f", "a1"]},
          error: message
      }

      props =
        Map.put(props, :error_context, %{
          event: "complete",
          target: nil,
          fields: ["required"],
          invalid: []
        })

      html = render_component(&LearningPlayer.player/1, props)
      doc = LazyHTML.from_fragment(html)

      assert LazyHTML.query(doc, "#learning-error[role=alert]")
             |> LazyHTML.text()
             |> String.trim() == message

      assert LazyHTML.query(doc, "#learn-answer-error-q[role=alert]")
             |> LazyHTML.text()
             |> String.trim() == feedback

      assert LazyHTML.query(
               doc,
               ~s(fieldset.learn-quiz[aria-describedby=learn-answer-error-q][aria-invalid=true])
             )
             |> LazyHTML.attribute("aria-describedby") == ["learn-answer-error-q"]

      assert LazyHTML.query(
               doc,
               ~s(label input[name="response[q]"][aria-describedby=learn-answer-error-q])
             )
             |> LazyHTML.attribute("aria-describedby") == [
               "learn-answer-error-q",
               "learn-answer-error-q"
             ]

      assert LazyHTML.query(
               doc,
               ~s(fieldset[aria-describedby=learning-error][aria-invalid=true] label input[name="response[f][0]"])
             )
             |> LazyHTML.attribute("aria-describedby") == ["learning-error"]

      assert LazyHTML.query(
               doc,
               ~s(label input[type=checkbox][name="response[a1]"][aria-describedby=learning-error][aria-invalid=true])
             )
             |> LazyHTML.attribute("aria-describedby") == ["learning-error"]

      assert LazyHTML.query(doc, ~s(textarea[name="response[r]"]))
             |> LazyHTML.attribute("aria-describedby") == []

      corrected = render_component(&LearningPlayer.player/1, %{props | ui: %{}, error: nil})
      refute corrected =~ "aria-describedby=\"learning-error\""
      refute corrected =~ "aria-describedby=\"learn-answer-error-q\""
      refute corrected =~ "aria-invalid=\"true\""
    end
  end

  test "preview is read only and allows draft navigation" do
    html = render_component(&LearningPlayer.player/1, %{assigns() | preview: true})
    assert html =~ ~s(phx-click="preview-lesson")
    refute html =~ ~s(phx-submit="complete")
    refute html =~ ~s(phx-click="bookmark")
  end

  test "outline numbers continue across modules independently of release days" do
    attrs = assigns()
    first = attrs.lesson
    second = %{first | "id" => "l2", "title" => "Second"}
    third = %{first | "id" => "l3", "title" => "Third", "day" => 7}

    modules = [
      %{"title" => "Start", "lessons" => [first]},
      %{"title" => "More", "lessons" => [second, third]}
    ]

    attrs =
      attrs
      |> put_in([:edition, "course", "modules"], modules)
      |> put_in([:edition, "course", "mode"], "scheduled")
      |> put_in([:attempt, "done"], ["l1"])

    for {lang, label, day} <- [{"en", "Lesson", "Release day"}, {"af", "Les", "Vrystellingsdag"}] do
      html = render_component(&LearningPlayer.player/1, %{attrs | lesson: second, lang: lang})
      assert html =~ "#{label} 2"
      assert html =~ "#{day} 1"
      assert html =~ "#{day} 7"

      assert Regex.scan(~r/class="learn-path-number"[^>]*>(\d+)</, html, capture: :all_but_first) ==
               [["1"], ["2"], ["3"]]
    end
  end

  test "preview and playback keep one video and transcript in topic order in each layout" do
    attrs = assigns()
    [topic] = attrs.lesson["topics"]

    video = %{
      "id" => "v",
      "type" => "video",
      "title" => "Demo",
      "url" => "https://example.org/demo.mp4",
      "body" => "Follow along"
    }

    for layout <- ~w(reading video exercise), preview <- [true, false] do
      lesson = %{
        attrs.lesson
        | "layout" => layout,
          "topics" => [
            %{"id" => "intro", "title" => "Intro", "blocks" => [video]},
            topic
          ]
      }

      html =
        render_component(&LearningPlayer.player/1, %{attrs | lesson: lesson, preview: preview})

      assert html =~ ~s(data-layout="#{layout}")
      assert [before, after_video] = String.split(html, "<video")
      assert before =~ ~s(id="topic-intro")
      assert after_video =~ ~r/Transcript.*Follow along.*id="topic-t".*response\[q\]/s
      refute html =~ "Release day"
    end
  end

  test "certificate identifies learner and course and offers printing" do
    attrs = assigns() |> put_in([:attempt, "completed"], "2026-01-02")
    html = render_component(&LearningPlayer.certificate/1, attrs)
    assert html =~ "Learner"
    assert html =~ "Course"
    assert html =~ "2026-01-02"
    assert html =~ ~s(id="learn-print")
  end
end
