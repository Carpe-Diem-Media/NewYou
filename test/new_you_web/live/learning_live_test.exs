defmodule NewYouWeb.LearningLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "reviewing a finished lesson preserves the saved unfinished lesson after reload", %{
    conn: conn
  } do
    first = get(conn, "/dev/learn")
    {:ok, view, _} = live(first)
    view |> element(".learn-trail li:nth-child(3) button") |> render_click()
    view |> element(".learn-path-list li:first-child button") |> render_click()
    assert has_element?(view, ".learn-player-heading h1", "Notice one detail")
    {:ok, returning, _} = live(recycle(first), "/dev/learn")
    returning |> element("#learn-resume") |> render_click()
    assert has_element?(returning, ".learn-player-heading h1", "Learn from a simple example")
  end

  test "preview and publication apply the current edit to the draft before leaving", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element(".learn-grid article:first-child [phx-click=edit]") |> render_click()
    view |> form("form[phx-submit=editor-save]", title: "Preview this edit") |> render_change()
    view |> element("[phx-click=preview]") |> render_click()
    assert has_element?(view, ".learn-player-path h2", "Preview this edit")
    view |> element("[phx-click=edit]") |> render_click()
    view |> form("form[phx-submit=editor-save]", title: "Publish this edit") |> render_change()
    view |> element("[phx-click=publish]") |> render_click()
    assert has_element?(view, "form[phx-submit=manage-create] h2", "Publish this edit")
    view |> form("form[phx-submit=manage-create]", name: "Test edition") |> render_submit()
    render_click(view, "navigate", %{"screen" => "library"})
    assert has_element?(view, "article h2", "Publish this edit")
    assert has_element?(view, "article h2", "Nuwe Jy 50-dae uitdaging")
  end

  test "preview and publish keep incomplete numbers and empty covers in the editor", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element("#learn-create") |> render_click()

    for {field, value} <- [cover: "", duration: "2e"], action <- ~w(preview publish) do
      view |> form("form[phx-submit=editor-save]", [{field, value}]) |> render_change()
      view |> element("[phx-click=#{action}]") |> render_click()
      assert has_element?(view, ~s(#learn-editor input[name=#{field}][value="#{value}"]))
      assert has_element?(view, ".learn-error[role=alert]")
      view |> element("[phx-click=editor-discard]") |> render_click()
    end
  end

  test "an invalid pending change blocks navigation and can be discarded in Afrikaans", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "language")
    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element("#learn-create") |> render_click()

    view
    |> form("form[phx-submit=editor-save]", title: "Gewysig", cover: "bad url")
    |> render_change()

    view |> element("[phx-click=publish]") |> render_click()
    assert has_element?(view, "#learn-editor")
    assert has_element?(view, ~s(input[name=title][value="Gewysig"]))
    assert has_element?(view, ~s(input[name=cover][value="bad url"]))
    assert has_element?(view, "[role=alert]", "Gaan die duur en voorbladbeeld se URL na.")
    view |> element("[phx-click=editor-discard]") |> render_click()
    assert has_element?(view, ~s(input[name=title][value="Untitled course"]))
    view |> element("[phx-click=preview]") |> render_click()
    assert has_element?(view, "#learn-player")
  end

  test "learner workspace opens the current step, and the creator starts a persistent draft", %{
    conn: conn
  } do
    {:ok, view, html} = live(conn, "/dev/learn")
    assert html =~ "Nuwe Jy"
    view |> element("#learn-resume") |> render_click()
    assert has_element?(view, "#learn-player")
    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element("#learn-create") |> render_click()
    assert has_element?(view, "#learn-editor")
  end

  test "saved work survives reload, retries produce one certificate and another browser is isolated",
       %{conn: conn} do
    first = get(conn, "/dev/learn")
    {:ok, view, _} = live(first)
    html = view |> element("#learn-resume") |> render_click()
    [_, lesson] = Regex.run(~r/name="lesson_id" value="([^"]+)"/, html)
    [_, action] = Regex.run(~r/name="response\[([^\]]+)\]" value="yes"/, html)
    params = %{"lesson_id" => lesson, "response" => %{action => "yes"}}
    render_change(view, "respond", params)
    {:ok, view, _} = live(recycle(first), "/dev/learn")
    view |> element("#learn-resume") |> render_click()
    assert has_element?(view, "input[type=checkbox][checked]")
    quiz_html = render_submit(view, "complete", params)
    [_, next] = Regex.run(~r/name="lesson_id" value="([^"]+)"/, quiz_html)
    [_, quiz] = Regex.run(~r/name="response\[([^\]]+)\]" value="0"/, quiz_html)
    refute render_submit(view, "complete", params) =~ "Certificate of completion"

    answer = fn choice ->
      render_submit(view, "complete", %{"lesson_id" => next, "response" => %{quiz => choice}})
    end

    assert answer.("0") =~ "A specific, manageable action"
    assert answer.("1") =~ "Certificate of completion"
    {:ok, returning, _} = live(recycle(first), "/dev/learn")
    assert render_click(returning, "navigate", %{"screen" => "certificates"}) =~ "Nuwe Jy"
    {:ok, other, _} = live(build_conn(), "/dev/learn")
    refute render_click(other, "navigate", %{"screen" => "certificates"}) =~ "Nuwe Jy"
  end

  test "a second image activity stays selected during upload and feedback is visible on replay",
       %{conn: conn} do
    alias NewYou.Learning.Course

    photos =
      for n <- 1..2,
          do: %{Course.block("submission") | "title" => "Photo #{n}", "body" => "Choose a sample"}

    draft =
      put_in(
        Course.new(),
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        photos
      )

    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    render_submit(view, "import", %{"json" => Course.export_json(draft)})
    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Pictures") |> render_submit()
    render_click(view, "navigate", %{"screen" => "home"})
    html = view |> element("#learn-resume") |> render_click()
    [_, id] = Regex.run(~r/<option value="([^"]+)">\s*Photo 2\s*<\/option>/, html)
    form = "form[phx-submit=attach]"
    view |> form(form, block_id: id) |> render_change()
    assert has_element?(view, "select[name=block_id] option[selected]", "Photo 2")

    file =
      file_input(view, form, :submission, [
        %{
          name: "sample.jpg",
          type: "image/jpeg",
          content: File.read!("priv/static/images/guide/journal.jpg")
        }
      ])

    render_upload(file, "sample.jpg")
    view |> form(form) |> render_submit()
    assert has_element?(view, ".learn-upload h3", "Photo 2")
    render_click(view, "navigate", %{"screen" => "manage"})
    view |> form("form[phx-submit=manage-feedback]", feedback: "Nice sample") |> render_submit()
    render_click(view, "navigate", %{"screen" => "home"})
    assert view |> element("#learn-resume") |> render_click() =~ "Nice sample"

    view |> form(form, block_id: id) |> render_change()

    replacement =
      file_input(view, form, :submission, [
        %{
          name: "new.jpg",
          type: "image/jpeg",
          content: File.read!("priv/static/images/guide/meadow.jpg")
        }
      ])

    render_upload(replacement, "new.jpg")
    view |> form(form) |> render_submit()
    assert has_element?(view, ".learn-upload h3", "Photo 2")
    refute has_element?(view, ".learn-upload", "Nice sample")
  end
end
