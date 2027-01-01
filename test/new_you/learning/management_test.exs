defmodule NewYou.Learning.ManagementTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Learning.{Course, Management}
  alias NewYouWeb.LearningManagement

  @today ~D[2026-12-28]
  @person %{"id" => "one", "name" => "Demo", "email" => "one@example.test"}
  @data %{
    "courses" => [],
    "people" => [@person],
    "attempts" => [],
    "editions" => [],
    "notes" => %{}
  }

  defp change(data, ui, event, params), do: Management.change(data, ui, event, params, @today)

  test "only confirmed synthetic rows are added once, with conflicts visible before import" do
    rows =
      "name,email\nOne,ONE@example.test\nTwo,two@example.test\nTwo,two@example.test\nBad,bad@real.org"

    assert {:ok, @data, ui} = change(@data, %{}, "manage-preview", %{"rows" => rows})

    assert Enum.map(ui["preview"], & &1["status"]) == [
             "duplicate",
             "ready",
             "duplicate",
             "invalid"
           ]

    assert {:ok, data, _} = change(@data, ui, "manage-confirm", %{})
    assert [@person, %{"name" => "Two"}] = data["people"]
    assert {:error, _} = change(data, ui, "manage-confirm", %{})

    assert {:error, _} =
             change(data, %{}, "manage-add", %{"name" => "Two", "email" => "TWO@example.test"})

    assert {:ok, ^data, %{"preview" => [%{"status" => "ready"}]}} =
             change(data, %{}, "manage-preview", %{"rows" => "Three\tthree@example.test"})
  end

  test "editions preserve snapshots and validate dates, access and membership" do
    course = course()
    data = %{@data | "courses" => [course]}
    ui = %{"publish" => course["id"]}

    params = %{
      "name" => "Summer",
      "start" => "2026-12-28",
      "access_days" => "30",
      "members" => ["one"]
    }

    for invalid <- [
          %{"start" => "bad"},
          %{"start" => "2026-02-30"},
          %{"access_days" => "-1"},
          %{"members" => ["other"]},
          %{"members" => "one"}
        ] do
      assert {:error,
              "Check the draft, edition name, start date and access days. Select at least one learner."} =
               change(data, ui, "manage-create", Map.merge(params, invalid))
    end

    assert {:ok, first, _} = change(data, ui, "manage-create", params)
    revised = %{first | "courses" => [%{course | "title" => "Revised"}]}
    assert {:ok, second, _} = change(revised, ui, "manage-create", %{params | "name" => "Winter"})

    assert [
             %{"version" => 2, "course" => %{"title" => "Revised"}},
             %{"version" => 1, "course" => ^course, "access_days" => 30}
           ] = second["editions"]
  end

  test "review uses the member's published submission, keeping reflections and notes private" do
    course = course()
    [lesson] = Course.lessons(course)
    [photo, private] = hd(lesson["topics"])["blocks"]

    edition = %{
      "id" => "ed",
      "course" => course,
      "members" => ["one"],
      "version" => 1,
      "name" => "First",
      "start" => "2026-12-28",
      "access_days" => 0
    }

    image = "data:image/png;base64,iVBORw0KGgo="

    attempt = %{
      "id" => "a",
      "edition_id" => "ed",
      "person_id" => "one",
      "responses" => %{photo["id"] => image, private["id"] => "private answer"},
      "feedback" => %{},
      "done" => [],
      "completed" => nil,
      "started" => edition["start"],
      "current" => lesson["id"],
      "bookmarks" => []
    }

    data = %{
      @data
      | "editions" => [edition],
        "attempts" => [attempt],
        "notes" => %{"one" => "private note"}
    }

    params = %{"attempt" => "a", "block" => photo["id"], "feedback" => "Good work"}

    assert {:error, _} =
             change(data, %{}, "manage-feedback", %{params | "block" => private["id"]})

    assert {:error, _} =
             change(
               %{data | "editions" => [%{edition | "members" => []}]},
               %{},
               "manage-feedback",
               params
             )

    assert {:ok, result, ui} = change(data, %{}, "manage-feedback", params)
    assert hd(result["attempts"])["feedback"] == %{photo["id"] => "Good work"}

    html =
      render_component(&LearningManagement.manage/1,
        data: result,
        ui: ui,
        person: @person,
        today: @today,
        lang: "af",
        error: nil
      )

    assert html =~ image
    assert html =~ "Good work"
    assert html =~ "Nagesien"
    opts = [data: data, ui: ui, person: @person, today: @today, lang: "en", error: nil]
    queue = render_component(&LearningManagement.manage/1, [section: "submissions"] ++ opts)
    assert queue =~ "Pending review"
    assert queue =~ image
    refute queue =~ "private answer"
    reports = render_component(&LearningManagement.manage/1, [section: "reports"] ++ opts)
    refute reports =~ image
    refute reports =~ "private answer"
    assert html =~ "Vordering"
    refute html =~ "private answer"
    refute html =~ "private note"
  end

  test "repeated edition and feedback forms associate errors only with the originating target" do
    course = course()
    [lesson] = Course.lessons(course)
    [photo, _private] = hd(lesson["topics"])["blocks"]

    edition = %{
      "id" => "ed-a",
      "course" => course,
      "members" => ["one"],
      "version" => 1,
      "name" => "First",
      "start" => "2026-12-28",
      "access_days" => 0
    }

    attempt = %{
      "id" => "a",
      "edition_id" => "ed-a",
      "person_id" => "one",
      "responses" => %{photo["id"] => "data:image/png;base64,iVBORw0KGgo="},
      "feedback" => %{},
      "done" => [],
      "completed" => nil,
      "started" => edition["start"],
      "current" => lesson["id"],
      "bookmarks" => []
    }

    data = %{
      @data
      | "people" => [@person, %{"id" => "two", "name" => "Second", "email" => "two@example.test"}],
        "editions" => [edition, %{edition | "id" => "ed-b", "name" => "Second"}],
        "attempts" => [attempt, %{attempt | "id" => "b", "edition_id" => "ed-b"}]
    }

    for lang <- ~w(en af) do
      for {event, params, reason, selector, field} <- [
            {"manage-enrol", %{"edition" => "ed-a"}, "Check the selected item and try again.",
             "#manage-edition-ed-a form[phx-submit=manage-enrol]", ~s(input[name="members[]"])},
            {"manage-feedback", %{"attempt" => "a", "block" => photo["id"]},
             "Choose a submitted image and enter feedback.", "#review-a-#{photo["id"]}",
             "textarea[name=feedback]"}
          ] do
        context =
          event
          |> NewYouWeb.LearningValidation.context(params)
          |> NewYouWeb.LearningValidation.management(reason)

        doc =
          render_component(&LearningManagement.manage/1,
            data: data,
            ui: %{},
            person: @person,
            today: @today,
            lang: lang,
            error: LearningManagement.error_message(lang, reason),
            error_context: context
          )
          |> LazyHTML.from_fragment()

        assert LazyHTML.query(doc, "#learning-error[role=alert]")
               |> LazyHTML.attribute("id") == ["learning-error"]

        assert LazyHTML.query(doc, selector) |> LazyHTML.attribute("aria-describedby") == [
                 "learning-error"
               ]

        assert LazyHTML.query(doc, "#{selector} #{field}")
               |> LazyHTML.attribute("aria-describedby") == ["learning-error"]

        assert LazyHTML.query(doc, "#manage-edition-ed-b [aria-describedby=learning-error]")
               |> Enum.to_list() == []

        assert LazyHTML.query(doc, "form[phx-submit=manage-add][aria-describedby=learning-error]")
               |> Enum.to_list() == []
      end
    end
  end

  test "publishing rejects impossible quizzes, missing media and unreachable release days" do
    params = %{
      "name" => "Demo",
      "start" => "2026-12-28",
      "access_days" => "3",
      "members" => ["one"]
    }

    for block <- [
          Course.block("quiz"),
          Course.block("image"),
          %{
            Course.block("quiz")
            | "body" => "Choose",
              "options" => ["A", "B"],
              "answer" => 2,
              "feedback" => "Good choice"
          }
        ] do
      draft =
        put_in(
          course(),
          ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
          [block]
        )

      assert {:error, _} =
               change(
                 %{@data | "courses" => [draft]},
                 %{"publish" => draft["id"]},
                 "manage-create",
                 params
               )
    end

    draft =
      put_in(
        %{course() | "mode" => "scheduled"},
        ["modules", Access.at(0), "lessons", Access.at(0), "day"],
        4
      )

    assert {:error, _} =
             change(
               %{@data | "courses" => [draft]},
               %{"publish" => draft["id"]},
               "manage-create",
               params
             )
  end

  test "publication cannot snapshot an imported quiz until its feedback is corrected" do
    path = ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"]

    quiz = %{
      Course.block("quiz")
      | "title" => "Quiz",
        "body" => "Choose one",
        "options" => ["A", "B"],
        "answer" => 0,
        "feedback" => " \t "
    }

    draft = put_in(course(), path, [quiz])
    assert {:ok, imported} = draft |> Course.export_json() |> Course.import_json()
    data = %{@data | "courses" => [imported]}
    ui = %{"publish" => imported["id"]}

    params = %{
      "name" => "Feedback proof",
      "start" => "2026-12-28",
      "access_days" => "0",
      "members" => ["one"]
    }

    assert {:error, message} = change(data, ui, "manage-create", params)
    assert message =~ "complete each block"

    corrected = update_in(imported, path ++ [Access.at(0), "feedback"], fn _ -> "Good choice" end)

    assert {:ok, published, %{}} =
             change(%{data | "courses" => [corrected]}, ui, "manage-create", params)

    assert [%{"course" => ^corrected, "version" => 1}] = published["editions"]
  end

  test "relative drip starts on enrolment even if the first lesson opens later" do
    draft =
      put_in(
        %{course() | "mode" => "relative"},
        ["modules", Access.at(0), "lessons", Access.at(0), "day"],
        2
      )

    params = %{
      "name" => "Demo",
      "start" => "2026-12-28",
      "access_days" => "0",
      "members" => ["one"]
    }

    assert {:ok, data, _} =
             change(
               %{@data | "courses" => [draft]},
               %{"publish" => draft["id"]},
               "manage-create",
               params
             )

    [ed] = data["editions"]
    [lesson] = Course.lessons(draft)
    assert [a] = data["attempts"]
    assert :future == NewYou.Learning.Progress.status(ed, a, lesson, @today)
    assert :available == NewYou.Learning.Progress.status(ed, a, lesson, Date.add(@today, 1))

    {:ok, data, _} =
      change(data, %{}, "manage-add", %{"name" => "Two", "email" => "two@example.test"})

    id = List.last(data["people"])["id"]
    join = %{"edition" => ed["id"], "members" => [id]}
    assert {:ok, updated, _} = change(data, %{}, "manage-enrol", join)
    assert hd(updated["editions"])["members"] == ["one", id]
    assert {:error, _} = change(updated, %{}, "manage-enrol", join)
    assert {:error, _} = change(data, %{}, "manage-enrol", %{join | "members" => ["unknown"]})
  end

  test "edition pause and learner suspension are independent and preserve attempts" do
    edition = %{"id" => "ed", "members" => ["one"]}
    data = %{@data | "editions" => [edition], "attempts" => [%{"done" => ["lesson"]}]}
    params = %{"edition" => "ed", "person" => "one"}
    assert Management.active?(edition, "one")
    refute Management.active?(edition, "other")
    assert {:error, _} = change(data, %{}, "manage-suspend", %{params | "person" => "other"})
    assert {:ok, suspended, _} = change(data, %{}, "manage-suspend", params)
    refute Management.active?(hd(suspended["editions"]), "one")
    assert {:ok, paused, _} = change(suspended, %{}, "manage-pause", params)
    assert {:ok, restored, _} = change(paused, %{}, "manage-restore", params)
    refute Management.active?(hd(restored["editions"]), "one")
    assert {:ok, resumed, _} = change(restored, %{}, "manage-resume", params)
    assert Management.active?(hd(resumed["editions"]), "one")
    assert resumed["attempts"] == data["attempts"]
  end

  test "reuse keeps settings without checking learners and reports exclude private fields" do
    draft = course()

    edition = %{
      "id" => "ed",
      "course" => draft,
      "members" => ["one"],
      "name" => "=SUM(1,2)",
      "version" => 1,
      "start" => "2026-12-28",
      "access_days" => 27
    }

    data = %{
      @data
      | "editions" => [edition],
        "courses" => [draft],
        "notes" => %{"one" => "private"}
    }

    assert {:ok, ^data, ui} = change(data, %{}, "manage-reuse", %{"edition" => "ed"})
    opts = [data: data, ui: ui, person: @person, today: @today, lang: "en", error: nil]
    html = render_component(&LearningManagement.manage/1, [section: "editions"] ++ opts)
    assert html =~ ~s(value="27")
    refute html =~ "checked"
    reports = render_component(&LearningManagement.manage/1, [section: "reports"] ++ opts)
    assert reports =~ "one@example.test"
    refute reports =~ "manage-create"
    [_, encoded] = Regex.run(~r/data:text\/csv;charset=utf-8;base64,([A-Za-z0-9+\/=]+)/, reports)
    csv = Base.decode64!(encoded)
    assert csv =~ "'=SUM(1,2)"
    refute csv =~ "private"
    refute csv =~ "@example.test"

    assert {:ok, ^data, filters} =
             change(data, %{}, "manage-filter", %{"query" => "unknown", "status" => "all"})

    filtered =
      render_component(
        &LearningManagement.manage/1,
        Keyword.merge(opts, section: "enrolments", ui: filters)
      )

    assert filtered =~ "No matching learners"
  end

  defp course do
    blocks =
      for type <- ["submission", "reflection"],
          do: %{Course.block(type) | "title" => "Practice", "body" => "Try it"}

    topic = %{Course.topic() | "blocks" => blocks, "title" => "Topic"}
    lesson = %{Course.lesson() | "topics" => [topic], "title" => "Lesson"}
    mod = %{Course.module() | "lessons" => [lesson], "title" => "Module"}
    %{Course.new() | "modules" => [mod], "title" => "Original", "summary" => "Practice"}
  end
end
