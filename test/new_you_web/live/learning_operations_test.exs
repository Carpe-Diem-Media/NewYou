defmodule NewYouWeb.LearningOperationsTest do
  use NewYouWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  @studio "/dev/learn/studio"

  test "Operations opens a dedicated Learning Studio, using the existing dashboard and workspace",
       %{conn: conn} do
    {:ok, operations, _} = live(conn, "/dev/operations")
    assert has_element?(operations, ~s(#destinations a[href="#{@studio}"]), "Learning Studio")
    operations |> element("button", "Care team") |> render_click()
    refute has_element?(operations, ~s(a[href="#{@studio}"]))

    first = get(build_conn(), @studio)
    assert first.status == 200
    assert get_resp_header(first, "cache-control") == ["no-store"]
    assert get_resp_header(first, "referrer-policy") == ["no-referrer"]
    assert first.resp_body =~ ~s(data-live-url="/dev/learn/studio")
    {:ok, view, _} = live(first)
    assert has_element?(view, "#desk h1", "Overview")

    for section <-
          ~w(studio catalog quizzes awards editions enrolments reports submissions overview) do
      view |> element("#destinations [phx-value-screen=#{section}]") |> render_click()
      assert has_element?(view, "#destinations [phx-value-screen=#{section}][aria-current=page]")
    end

    visit(view, "studio")
    view |> element("#learn-create") |> render_click()
    view |> form("form[phx-submit=editor-save]", title: "A working draft") |> render_change()
    visit(view, "home")
    assert has_element?(view, "#learn-resume")
    {:ok, same, _} = live(recycle(first), "/dev/learn")
    visit(same, "studio")
    assert has_element?(same, ".learn-grid h2", "A working draft")
    {:ok, other, _} = live(build_conn(), @studio)
    visit(other, "studio")
    refute has_element?(other, ".learn-grid h2", "A working draft")
  end

  test "the studio entry rejects query strings and unregistered paths", %{conn: conn} do
    assert get(conn, @studio <> "?edition=demo").status == 404
    assert get(conn, @studio <> "/unknown").status == 404
  end

  test "catalog selection opens the correct item and cannot inject a component", %{conn: conn} do
    {:ok, view, _} = live(conn, @studio)
    visit(view, "catalog")
    render_click(view, "component-course", %{"type" => "html"})
    refute has_element?(view, "#learn-editor")
    render_click(view, "component-course", %{"type" => "quiz"})
    assert has_element?(view, "#learn-editor textarea[name=options]")
  end

  test "a complete challenge template can be edited, published, and opened on its shared calendar",
       %{conn: conn} do
    {:ok, view, _} = live(conn, @studio)
    visit(view, "studio")
    view |> element("#learn-challenge") |> render_click()
    assert has_element?(view, "input[name=duration][value='50']")
    view |> element("[phx-click=schedule]") |> render_click()
    view |> form("form[phx-submit=schedule-bulk]", start: "2", interval: "1") |> render_submit()
    assert has_element?(view, ".schedule-issues")
    view |> form("form[phx-submit=schedule-bulk]", start: "1", interval: "1") |> render_submit()
    refute has_element?(view, ".schedule-issues")
    view |> element("[phx-click=publish]") |> render_click()
    view |> form("form[phx-submit=manage-create]", name: "First group") |> render_submit()
    visit(view, "library")
    assert has_element?(view, ".learn-grid article:first-child", "First group")
    view |> element(".learn-grid article:first-child [phx-click=path]") |> render_click()
    assert has_element?(view, "[phx-click=open][disabled]")
    visit(view, "library")
    view |> element(".learn-grid article:first-child [phx-click=start]") |> render_click()
    assert has_element?(view, "#learn-player")
  end

  test "notes and topic checkmarks persist privately on the active attempt", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/learn")
    view |> element("#learn-resume") |> render_click()
    view |> form("form[phx-change=study-note]", note: "A private test note") |> render_change()
    view |> element(".learn-study-topic button") |> render_click()
    assert has_element?(view, ".learn-study-topic button[aria-pressed=true]")
    visit(view, "resources")
    assert has_element?(view, "#study-library", "A private test note")
    view |> element("#study-library button") |> render_click()
    assert has_element?(view, ".learn-study-topic button[aria-pressed=true]")
    view |> element(".learn-study-topic button") |> render_click()
    assert has_element?(view, ".learn-study-topic button[aria-pressed=false]")

    for screen <- ~w(overview reports submissions enrolments) do
      visit(view, screen)
      refute render(view) =~ "A private test note"
    end
  end

  test "topic checks remain optional on completed lessons and persist when reopened", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/dev/learn")
    view |> element("#learn-resume") |> render_click()

    html = render(view)
    [_, lesson_id] = Regex.run(~r/name="lesson_id" value="([^"]+)"/, html)
    [_, action_id] = Regex.run(~r/name="response\[([^\]]+)\]" value="yes"/, html)

    assert has_element?(view, ".learn-study-topic button[aria-pressed=false]")
    assert has_element?(view, ".learn-study-topic", "Optional")
    assert has_element?(view, ".learn-study-topic", "does not affect lesson completion")

    view
    |> form("form[phx-submit=complete]", %{
      "lesson_id" => lesson_id,
      "response" => %{action_id => "yes"}
    })
    |> render_submit()

    assert has_element?(
             view,
             "#learn-player .learn-path-step[aria-current=step]",
             "Learn from a simple example"
           )

    view
    |> element("#learn-player [phx-click=open]", "Choose one small action")
    |> render_click()

    assert has_element?(view, ".learn-path-step[aria-current=step] small", "Completed")
    assert has_element?(view, ".learn-study-topic button[aria-pressed=false]")
    assert has_element?(view, ".learn-study-topic button", "☐")
    refute render(view) =~ "Activity not completed"

    view |> element(".learn-study-topic button") |> render_click()
    assert has_element?(view, ".learn-study-topic button[aria-pressed=true]")
    assert has_element?(view, ".learn-study-topic button", "☑")

    view
    |> element("#learn-player [phx-click=open]", "Learn from a simple example")
    |> render_click()

    view
    |> element("#learn-player [phx-click=open]", "Choose one small action")
    |> render_click()

    assert has_element?(view, ".learn-study-topic button[aria-pressed=true]")
  end

  test "pausing an edition closes its lesson in another tab, and restoring it preserves progress",
       %{conn: conn} do
    first = get(conn, "/dev/learn")
    {:ok, learning, _} = live(first)
    learning |> element("#learn-resume") |> render_click()
    learning |> form("form[phx-change=study-note]", note: "Remember this") |> render_change()
    {:ok, admin, _} = live(recycle(first), @studio)
    visit(admin, "editions")
    admin |> element("article:first-of-type [phx-click=manage-pause]") |> render_click()
    refute has_element?(learning, "#learn-player")
    refute render(learning) =~ "Nuwe Jy demo edition"
    admin |> element("[phx-click=manage-resume]") |> render_click()
    visit(learning, "home")
    learning |> element("#learn-resume") |> render_click()
    assert has_element?(learning, "textarea[name=note]", "Remember this")
  end

  test "same-title drafts are distinct in the quiz, award and publishing pickers", %{conn: conn} do
    {:ok, view, _} = live(conn, @studio)
    view |> element("[phx-click=challenge]") |> render_click()

    visit(view, "overview")
    view |> element("[phx-click=challenge]") |> render_click()

    for {screen, selector} <- [
          {"quizzes", "#assessment-course"},
          {"awards", "#assessment-course"},
          {"editions", "form[phx-submit=manage-publish]"}
        ] do
      visit(view, screen)
      assert has_element?(view, selector <> " option", "Nuwe Jy 50-dae uitdaging · 50 lessons")
      assert has_element?(view, selector <> " option", "Nuwe Jy 50-dae uitdaging · 3 lessons")

      choices =
        render(view)
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(selector <> " option")
        |> Enum.map(&LazyHTML.text/1)

      assert length(choices) == 4
      assert Enum.uniq(choices) == choices
    end
  end

  test "studio quiz and certificate settings are pinned on publication", %{conn: conn} do
    {:ok, view, _} = live(conn, @studio)
    visit(view, "quizzes")
    view |> form("#assessment-quiz", pass_percent: 80) |> render_submit()
    visit(view, "awards")

    view
    |> form("#assessment-award", title: "Sample award", template: "modern")
    |> render_change()

    assert has_element?(view, ".learn-certificate[data-template=modern]", "Sample award")

    view
    |> form("#assessment-award", title: "Sample award", template: "modern")
    |> render_submit()

    visit(view, "editions")
    view |> form("form[phx-submit=manage-publish]") |> render_submit()

    view
    |> form("form[phx-submit=manage-create]", name: "Assessment group", start: "2025-01-01")
    |> render_submit()

    visit(view, "quizzes")
    view |> form("#assessment-quiz", pass_percent: 100) |> render_submit()
    visit(view, "awards")

    view
    |> form("#assessment-award", title: "Next edition", template: "classic")
    |> render_submit()

    visit(view, "library")
    view |> element(".learn-grid article:first-child [phx-click=start]") |> render_click()
    assert has_element?(view, "#learn-player")
    view |> form("form[phx-submit=complete]") |> render_submit()
    answer(view, "yes")
    assert has_element?(view, "#learn-player [role=status]", "Pass mark · 80%")
    answer(view, "1")
    assert has_element?(view, ".learn-certificate[data-template=modern]", "Sample award")
  end

  defp answer(view, value) do
    [_, id] = Regex.run(~r/name="response\[([^\]]+)\]" value="#{value}"/, render(view))
    view |> form("form[phx-submit=complete]", %{"response" => %{id => value}}) |> render_submit()
  end

  defp visit(view, screen), do: render_click(view, "navigate", %{"screen" => screen})
end
