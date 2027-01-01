defmodule NewYouWeb.LearningLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Learning.Course

  test "every meaningful learning screen has one unnested main landmark in both languages" do
    for lang <- ~w(en af) do
      {:ok, view, _} = live(build_conn(), "/dev/learn")
      if lang == "af", do: render_click(view, "language")

      for screen <- ~w(home library resources certificates progress studio manage) do
        render_click(view, "navigate", %{"screen" => screen})
        assert_main_landmark(view)
      end

      render_click(view, "navigate", %{"screen" => "studio"})
      view |> element("#learn-create") |> render_click()
      assert has_element?(view, "#learn-editor")
      assert_main_landmark(view)
      studio_action(view, "preview")
      assert has_element?(view, "#learn-player")
      assert_main_landmark(view)

      draft = draft_with([%{Course.block("text") | "body" => "Read this"}])
      open_image_lesson(view, draft)
      assert has_element?(view, "#learn-player")
      assert_main_landmark(view)
      view |> form("form[phx-submit=complete]") |> render_submit()
      assert has_element?(view, "#learn-print")
      assert_main_landmark(view)
    end
  end

  test "an imported draft without a cover cannot create an edition until corrected", %{conn: conn} do
    draft = draft_with([%{Course.block("text") | "body" => "Read this"}])
    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    render_submit(view, "import", %{"json" => Course.export_json(%{draft | "cover" => ""})})
    assert has_element?(view, "#learn-editor")
    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Missing cover") |> render_submit()
    assert has_element?(view, "[role=alert]", "cover")
    render_click(view, "navigate", %{"screen" => "library"})
    refute has_element?(view, ".learn-kicker", "Missing cover")

    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element(".learn-grid article:first-child [phx-click=edit]") |> render_click()
    view |> form("form[phx-submit=editor-save]", cover: draft["cover"]) |> render_submit()
    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Corrected cover") |> render_submit()
    render_click(view, "navigate", %{"screen" => "library"})
    assert has_element?(view, ".learn-kicker", "Corrected cover")
  end

  test "an imported quiz lacking feedback cannot create an edition until corrected", %{conn: conn} do
    quiz = %{
      Course.block("quiz")
      | "title" => "Quiz for proof",
        "body" => "Choose one",
        "options" => ["A", "B"],
        "answer" => 0,
        "feedback" => "  "
    }

    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    render_submit(view, "import", %{"json" => Course.export_json(draft_with([quiz]))})
    assert has_element?(view, "#learn-editor")

    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Missing feedback") |> render_submit()
    assert has_element?(view, "#learning-management [role=alert]", "complete each block")
    render_click(view, "navigate", %{"screen" => "library"})
    refute has_element?(view, ".learn-kicker", "Missing feedback")

    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element(".learn-grid article:first-child [phx-click=edit]") |> render_click()
    view |> element(".studio-outline .studio-select", "Untitled topic") |> render_click()
    view |> element(".studio-row .studio-select", "Quiz for proof") |> render_click()

    view
    |> form("form[phx-submit=editor-save]", feedback: "A manageable first step")
    |> render_submit()

    refute has_element?(view, "[role=alert]")
    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Corrected feedback") |> render_submit()
    render_click(view, "navigate", %{"screen" => "library"})
    assert has_element?(view, ".learn-kicker", "Corrected feedback")
    refute has_element?(view, ".learn-kicker", "Missing feedback")
  end

  test "Manage rejects malformed and impossible start dates with bilingual actionable feedback" do
    for {lang, error} <- [
          {"en",
           "Check the draft, edition name, start date and access days. Select at least one learner."},
          {"af",
           "Gaan die konsep, uitgawenaam, begindatum en toegangsdae na. Kies minstens een leerder."}
        ] do
      {:ok, view, _} = live(build_conn(), "/dev/learn")
      if lang == "af", do: render_click(view, "language")
      render_click(view, "navigate", %{"screen" => "studio"})
      draft = draft_with([%{Course.block("text") | "body" => "Read this"}])
      render_submit(view, "import", %{"json" => Course.export_json(draft)})
      render_click(view, "publish")

      [member] =
        render(view)
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s(form[phx-submit="manage-create"] input[name="members[]"][checked]))
        |> LazyHTML.attribute("value")

      params = %{"name" => "Invalid start date", "access_days" => "0", "members" => [member]}

      for invalid <- ["bad", "2026-02-30"] do
        render_submit(view, "manage-create", Map.put(params, "start", invalid))
        assert has_element?(view, "#learning-management #learning-error[role=alert]", error)

        assert has_element?(
                 view,
                 ~s(form[phx-submit=manage-create][aria-describedby=learning-error][aria-invalid=true])
               )

        for field <- ~w(name start access_days) do
          assert has_element?(
                   view,
                   ~s(form[phx-submit=manage-create] label input[name="#{field}"][aria-describedby=learning-error])
                 )

          refute has_element?(
                   view,
                   ~s(form[phx-submit=manage-create] input[name="#{field}"][aria-invalid=true])
                 )
        end

        assert has_element?(
                 view,
                 ~s(form[phx-submit=manage-create] fieldset[aria-describedby=learning-error])
               )

        refute has_element?(view, ~s(form[phx-submit=manage-add]))

        refute has_element?(
                 view,
                 ~s(form[phx-submit=manage-add][aria-describedby=learning-error])
               )

        refute has_element?(view, "article[id^=manage-edition] h3", "Invalid start date")
      end

      render_submit(
        view,
        "manage-create",
        Map.merge(params, %{"name" => "Corrected start date", "start" => "2026-12-28"})
      )

      assert has_element?(view, "article[id^=manage-edition] h3", "Corrected start date")
      refute has_element?(view, "#learning-management [role=alert]")
      refute has_element?(view, "article[id^=manage-edition] h3", "Invalid start date")
    end
  end

  test "publication rejects unnamed topic and image controls until names are supplied", %{
    conn: conn
  } do
    topics = ["modules", Access.at(0), "lessons", Access.at(0), "topics"]
    image = %{Course.block("submission") | "title" => "Sample photo", "body" => "Choose a sample"}

    first = %{
      Course.topic()
      | "title" => "Read first",
        "blocks" => [%{Course.block("text") | "body" => "Read"}]
    }

    second = %{Course.topic() | "title" => "Share a sample", "blocks" => [image]}
    complete = put_in(draft_with([image]), topics, [first, second])
    {:ok, view, _} = live(conn, "/dev/learn")

    for {path, edition} <- [
          {topics ++ [Access.at(1), "title"], "Missing topic"},
          {topics ++ [Access.at(1), "blocks", Access.at(0), "title"], "Missing activity"}
        ] do
      render_click(view, "navigate", %{"screen" => "studio"})
      invalid = put_in(complete, path, "  ")
      render_submit(view, "import", %{"json" => Course.export_json(invalid)})
      assert has_element?(view, "#learn-editor")
      render_click(view, "publish")
      view |> form("form[phx-submit=manage-create]", name: edition) |> render_submit()
      assert has_element?(view, "#learning-management [role=alert]", "complete each block")
      refute has_element?(view, "article[id^=manage-edition] h3", edition)
    end

    open_image_lesson(view, complete)
    assert has_element?(view, ~s(nav[aria-label="Topics"] a), "Read first")
    assert has_element?(view, ~s(nav[aria-label="Topics"] a), "Share a sample")
    assert has_element?(view, "select[name=block_id] option", "Sample photo")
    render_click(view, "navigate", %{"screen" => "library"})
    refute has_element?(view, ".learn-kicker", "Missing topic")
    refute has_element?(view, ".learn-kicker", "Missing activity")
    assert has_element?(view, ".learn-kicker", "Pictures")
  end

  test "Manage validation and stale workspace recovery keep their precise EN/AF messages" do
    for {lang, invalid, duplicate, recovery} <- [
          {"en", "Enter a fictional name and an address ending in @example.test.",
           "That learner is already on the list.",
           "Couldn’t save. Reload to get the latest version."},
          {"af", "Voer ’n denkbeeldige naam en ’n adres wat op @example.test eindig in.",
           "Daardie leerder is reeds op die lys.",
           "Kon nie stoor nie. Herlaai vir die nuutste weergawe."}
        ] do
      first = get(build_conn(), "/dev/learn")
      {:ok, winner, _} = live(first)
      if lang == "af", do: render_click(winner, "language")
      render_click(winner, "navigate", %{"screen" => "manage"})
      assert has_element?(winner, ~s(#desk[lang="#{lang}"]))

      add_learner(winner, "Invalid address", "sample@example.invalid")
      assert has_element?(winner, "#learning-management #learning-error[role=alert]", invalid)

      assert has_element?(
               winner,
               "form[phx-submit=manage-add][aria-describedby=learning-error][aria-invalid=true]"
             )

      for field <- ~w(name email) do
        assert has_element?(
                 winner,
                 ~s(form[phx-submit=manage-add] label input[name="#{field}"][aria-describedby=learning-error])
               )

        refute has_element?(
                 winner,
                 ~s(form[phx-submit=manage-add] input[name="#{field}"][aria-invalid=true])
               )
      end

      refute has_element?(
               winner,
               "form[phx-submit=manage-preview][aria-describedby=learning-error]"
             )

      add_learner(winner, "Before", "before@example.test")
      refute has_element?(winner, "#learning-management [role=alert]")
      refute has_element?(winner, "[aria-describedby=learning-error]")
      add_learner(winner, "Before again", "before@example.test")
      assert has_element?(winner, "#learning-management #learning-error[role=alert]", duplicate)

      assert has_element?(
               winner,
               "form[phx-submit=manage-add] input[name=email][aria-describedby=learning-error][aria-invalid=true]"
             )

      refute has_element?(
               winner,
               "form[phx-submit=manage-add] input[name=name][aria-describedby=learning-error]"
             )

      {:ok, stale, _} = live(recycle(first), "/dev/learn")
      render_click(stale, "navigate", %{"screen" => "manage"})
      assert has_element?(stale, ~s(#desk[lang="#{lang}"]))
      add_learner(winner, "Winning change", "winner@example.test")
      assert has_element?(winner, "#learning-management li", "winner@example.test")

      add_learner(stale, "Stale change", "stale@example.test")
      assert has_element?(stale, "#learning-management #learning-error[role=alert]", recovery)
      assert has_element?(stale, "form[phx-submit=manage-add][aria-describedby=learning-error]")
      refute has_element?(stale, "form[phx-submit=manage-add][aria-invalid=true]")
      refute has_element?(stale, "form[phx-submit=manage-add] input[aria-invalid=true]")

      refute has_element?(
               stale,
               "form[phx-submit=manage-preview][aria-describedby=learning-error]"
             )

      refute has_element?(stale, "#learning-management li", "stale@example.test")

      {:ok, refreshed, _} = live(recycle(first), "/dev/learn")
      render_click(refreshed, "navigate", %{"screen" => "manage"})
      assert has_element?(refreshed, "#learning-management li", "winner@example.test")
      refute has_element?(refreshed, "#learning-management li", "stale@example.test")
      add_learner(refreshed, "Retried change", "stale@example.test")
      assert has_element?(refreshed, "#learning-management li", "stale@example.test")
      refute has_element?(refreshed, "#learning-management [role=alert]")
      refute has_element?(refreshed, "[aria-describedby=learning-error]")
    end
  end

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
    studio_action(view, "preview", title: "Preview this edit")
    assert has_element?(view, ".learn-player-path h2", "Preview this edit")
    view |> element("[phx-click=edit]") |> render_click()
    studio_action(view, "publish", title: "Publish this edit")
    assert has_element?(view, "form[phx-submit=manage-create] h2", "Publish this edit")
    view |> form("form[phx-submit=manage-create]", name: "Test edition") |> render_submit()
    render_click(view, "navigate", %{"screen" => "library"})
    assert has_element?(view, "article h2", "Publish this edit")
    assert has_element?(view, "article h2", "Nuwe Jy 50-dae uitdaging")
  end

  test "preview and publish keep incomplete numbers and empty covers in the editor" do
    for {lang, course_error, title_error} <- [
          {"en", "Check the duration and cover URL.", "Enter a title."},
          {"af", "Gaan die duur en voorbladbeeld se URL na.", "Voer ’n titel in."}
        ] do
      {:ok, view, _} = live(build_conn(), "/dev/learn")
      if lang == "af", do: render_click(view, "language")
      render_click(view, "navigate", %{"screen" => "studio"})
      view |> element("#learn-create") |> render_click()

      for {field, value, error} <- [
            {:cover, "", course_error},
            {:duration, "2e", course_error},
            {:title, "", title_error}
          ],
          action <- ~w(preview publish) do
        # The actual submit carries the edit; no preceding render_change is required.
        studio_action(view, action, [{field, value}])
        assert has_element?(view, ~s(#learn-editor input[name=#{field}][value="#{value}"]))
        assert_editor_error(view, error)
        assert_editor_links(view, if(field == :title, do: :title, else: :course))
        view |> element("[phx-click=editor-discard]") |> render_click()
        refute has_element?(view, "#learning-error")
        refute has_element?(view, "[aria-describedby=learning-error]")
      end

      studio_action(view, "preview", title: "Corrected #{lang}")
      assert has_element?(view, ".learn-player-path h2", "Corrected #{lang}")
      view |> element("[phx-click=edit]") |> render_click()
      studio_action(view, "publish", title: "Published #{lang}")
      assert has_element?(view, "form[phx-submit=manage-create] h2", "Published #{lang}")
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

    view |> element(".studio-outline .studio-select", "Untitled module") |> render_click()
    assert has_element?(view, "#learn-editor")
    assert has_element?(view, ~s(input[name=title][value="Gewysig"]))
    assert has_element?(view, ~s(input[name=cover][value="bad url"]))
    assert has_element?(view, "[role=alert]", "Gaan die duur en voorbladbeeld se URL na.")
    view |> element("[phx-click=editor-discard]") |> render_click()
    assert has_element?(view, ~s(input[name=title][value="Untitled course"]))
    studio_action(view, "preview")
    assert has_element?(view, "#learn-player")
  end

  test "form actions validate the selected editor item and reject stale or unknown submissions",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/learn")
    render_click(view, "navigate", %{"screen" => "studio"})
    view |> element("#learn-create") |> render_click()

    for metadata <- [
          %{"intent" => "other"},
          %{"intent" => "preview", "item_id" => "different-item"},
          %{"intent" => "publish", "editor_generation" => "99"}
        ] do
      view
      |> form("form[phx-submit=editor-save]", title: "Must not save")
      |> render_submit(metadata)

      assert_editor_error(view, "That item is unavailable.")
      assert has_element?(view, "#learn-editor .studio-title", "Untitled course")
    end

    # Ordinary Save and its subsequent action still work.
    view |> form("form[phx-submit=editor-save]", title: "Ordinary save") |> render_submit()
    assert has_element?(view, "#learn-editor .studio-title", "Ordinary save")
    studio_action(view, "preview")
    assert has_element?(view, ".learn-player-path h2", "Ordinary save")
  end

  test "form-associated actions validate selected lesson and block fields in both languages" do
    for lang <- ~w(en af) do
      {:ok, view, _} = live(build_conn(), "/dev/learn")
      if lang == "af", do: render_click(view, "language")
      render_click(view, "navigate", %{"screen" => "studio"})
      render_submit(view, "import", %{"json" => Course.export_json(action_draft())})

      for {item, fields, reason} <- [
            {"Untitled module", [title: ""], :title},
            {"Untitled lesson", [day: "0"], :day},
            {"Untitled topic", [title: ""], :title},
            {"Form proof", [options: ""], :form},
            {"Quiz proof", [feedback: ""], :quiz},
            {"Image proof", [url: "bad url"], :media},
            {"Text proof", [body: ""], :content}
          ],
          action <- ~w(preview publish) do
        # Blocks are reached from the selected topic; outline rows stay available.
        if item in ["Form proof", "Quiz proof", "Image proof", "Text proof"],
          do:
            view |> element(".studio-outline .studio-select", "Untitled topic") |> render_click()

        view |> element(".studio-select", item) |> render_click()
        studio_action(view, action, fields)
        assert_editor_error(view, NewYouWeb.LearningStudio.error_message(lang, reason))
        assert_editor_links(view, reason)
        view |> element("[phx-click=editor-discard]") |> render_click()
        refute has_element?(view, "[aria-describedby=learning-error]")
      end

      view |> element(".studio-outline .studio-select", "Untitled topic") |> render_click()
      view |> element(".studio-select", "Quiz proof") |> render_click()
      studio_action(view, "preview", feedback: "Corrected #{lang}")
      assert has_element?(view, "#learn-player")
      view |> element("[phx-click=edit]") |> render_click()
      view |> element(".studio-outline .studio-select", "Untitled topic") |> render_click()
      view |> element(".studio-select", "Quiz proof") |> render_click()
      assert has_element?(view, "textarea[name=feedback]", "Corrected #{lang}")
      studio_action(view, "publish", feedback: "Published #{lang}")
      assert has_element?(view, "form[phx-submit=manage-create]")
    end
  end

  test "form action preserves current fields when a stale workspace save fails" do
    for {lang, error} <- [
          {"en", "Couldn’t save. Reload to get the latest version."},
          {"af", "Kon nie stoor nie. Herlaai vir die nuutste weergawe."}
        ] do
      first = get(build_conn(), "/dev/learn")
      {:ok, winner, _} = live(first)
      if lang == "af", do: render_click(winner, "language")
      render_click(winner, "navigate", %{"screen" => "studio"})
      winner |> element("#learn-create") |> render_click()

      {:ok, stale, _} = live(recycle(first), "/dev/learn")
      render_click(stale, "navigate", %{"screen" => "studio"})
      stale |> element(".learn-grid article:first-child [phx-click=edit]") |> render_click()
      studio_action(winner, "preview", title: "Winning Studio #{lang}")
      assert has_element?(winner, "#learn-player")

      studio_action(stale, "publish", title: "Stale Studio #{lang}")
      assert_editor_error(stale, error)
      assert has_element?(stale, ~s(input[name=title][value="Stale Studio #{lang}"]))

      {:ok, current, _} = live(recycle(first), "/dev/learn")
      render_click(current, "navigate", %{"screen" => "studio"})
      current |> element(".learn-grid article:first-child [phx-click=edit]") |> render_click()
      assert has_element?(current, "#learn-editor .studio-title", "Winning Studio #{lang}")
      studio_action(current, "publish", title: "Retried Studio #{lang}")
      assert has_element?(current, "form[phx-submit=manage-create] h2", "Retried Studio #{lang}")
    end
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

  test "unreadable uploads cannot complete the only required activity or earn a certificate", %{
    conn: conn
  } do
    draft =
      draft_with([
        %{Course.block("submission") | "title" => "Sample picture", "body" => "Upload a picture"}
      ])

    {:ok, view, _} = live(conn, "/dev/learn")
    open_image_lesson(view, draft)

    png =
      Base.decode64!(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
      )

    for {name, type, bytes} <- [
          {"no-end.png", "image/png", binary_part(png, 0, byte_size(png) - 12)},
          {"damaged.png", "image/png", :binary.replace(png, <<99, 100>>, <<99, 98>>)},
          {"broken.png", "image/png", <<137, 80, 78, 71, 13, 10, 26, 10, 0>>},
          {"broken.jpg", "image/jpeg", <<255, 216, 255, 0, 255, 217>>}
        ] do
      attach(view, name, type, bytes)
      assert has_element?(view, "#learning-error[role=alert]", "JPEG or PNG")
      assert has_element?(view, "form[phx-submit=attach][aria-describedby=learning-error]")

      assert has_element?(
               view,
               "input[type=file][aria-describedby=learning-error][aria-invalid=true]"
             )

      refute has_element?(view, ".learn-submitted-image")
      view |> form("form[phx-submit=complete]") |> render_submit()
      assert has_element?(view, "#learning-error[role=alert]", "required activities")
      assert has_element?(view, "form[phx-submit=attach][aria-describedby=learning-error]")
      assert has_element?(view, "input[type=file][aria-describedby=learning-error]")
      refute has_element?(view, "input[type=file][aria-invalid=true]")
      refute has_element?(view, "#learn-print")
    end

    attach(view, "valid.png", "image/png", png)
    view |> form("form[phx-submit=complete]") |> render_submit()
    assert has_element?(view, "#learn-print")
  end

  test "a second image activity stays selected during upload and feedback is visible on replay",
       %{conn: conn} do
    photos =
      for n <- 1..2,
          do: %{Course.block("submission") | "title" => "Photo #{n}", "body" => "Choose a sample"}

    {:ok, view, _} = live(conn, "/dev/learn")
    html = open_image_lesson(view, draft_with(photos))
    [_, id] = Regex.run(~r/<option value="([^"]+)">\s*Photo 2\s*<\/option>/, html)
    form = "form[phx-submit=attach]"
    view |> form(form, block_id: id) |> render_change()
    assert has_element?(view, "select[name=block_id] option[selected]", "Photo 2")

    original = File.read!("priv/static/images/guide/journal.jpg")
    attach(view, "sample.jpg", "image/jpeg", original)
    assert has_element?(view, ".learn-upload h3", "Photo 2")
    render_click(view, "navigate", %{"screen" => "manage"})
    view |> form("form[phx-submit=manage-feedback]", feedback: "Nice sample") |> render_submit()
    render_click(view, "navigate", %{"screen" => "home"})
    assert view |> element("#learn-resume") |> render_click() =~ "Nice sample"

    view |> form(form, block_id: id) |> render_change()

    attach(
      view,
      "partial.jpg",
      "image/jpeg",
      binary_part(original, 0, div(byte_size(original), 2))
    )

    assert has_element?(view, ".learn-error[role=alert]", "JPEG or PNG")
    render_click(view, "navigate", %{"screen" => "home"})
    view |> element("#learn-resume") |> render_click()
    assert has_element?(view, ".learn-upload", "Nice sample")

    assert render(element(view, ".learn-submitted-image")) =~ Base.encode64(original)

    view |> form(form, block_id: id) |> render_change()
    attach(view, "new.jpg", "image/jpeg", File.read!("priv/static/images/guide/meadow.jpg"))
    assert has_element?(view, ".learn-upload h3", "Photo 2")
    refute has_element?(view, ".learn-upload", "Nice sample")
  end

  defp add_learner(view, name, email) do
    view |> form("form[phx-submit=manage-add]", name: name, email: email) |> render_submit()
  end

  defp studio_action(view, intent, fields \\ %{}) do
    [form_id] =
      render(view)
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#learn-editor form[phx-submit=editor-save]")
      |> LazyHTML.attribute("id")

    assert has_element?(
             view,
             ~s(button[type=submit][form="#{form_id}"][name=intent][value="#{intent}"][formnovalidate])
           )

    view
    |> form("#learn-editor form[phx-submit=editor-save]", fields)
    |> render_submit(%{"intent" => intent})
  end

  defp assert_main_landmark(view) do
    doc = render(view) |> LazyHTML.from_fragment()
    assert [main] = doc |> LazyHTML.query("main, [role=main]") |> Enum.to_list()
    assert LazyHTML.attribute(main, "id") == ["workspace"]
    if has_element?(view, "#desk"), do: assert(has_element?(view, ~s(a[href="#workspace"])))
    refute has_element?(view, "main main")
  end

  defp editor_error_fields(:title), do: {["title"], ["title"]}
  defp editor_error_fields(:day), do: {["day"], ["day"]}
  defp editor_error_fields(:content), do: {["body"], ["body"]}
  defp editor_error_fields(:course), do: {~w(duration cover), []}
  defp editor_error_fields(:form), do: {~w(body options), []}
  defp editor_error_fields(:quiz), do: {~w(body options answer feedback), []}
  defp editor_error_fields(:media), do: {~w(body url), []}

  defp assert_editor_links(view, reason) do
    {fields, invalid} = editor_error_fields(reason)

    assert has_element?(view, "#learning-error[role=alert]")

    assert has_element?(
             view,
             "#learn-editor form[aria-describedby=learning-error][aria-invalid=true]"
           )

    for field <- fields do
      assert has_element?(
               view,
               ~s(#learn-editor form label [name="#{field}"][aria-describedby=learning-error])
             )

      assert has_element?(view, ~s(#learn-editor form [name="#{field}"][aria-invalid=true])) ==
               field in invalid
    end

    for field <- ~w(title summary duration cover day body options answer feedback url) -- fields do
      refute has_element?(
               view,
               ~s(#learn-editor form [name="#{field}"][aria-describedby=learning-error])
             )
    end
  end

  defp assert_editor_error(view, error) do
    assert has_element?(view, "#learn-editor")
    assert has_element?(view, ".learn-error[role=alert]", error)
    refute has_element?(view, "#learn-player")
    refute has_element?(view, "form[phx-submit=manage-create]")
  end

  defp action_draft do
    draft_with([
      %{
        Course.block("form")
        | "title" => "Form proof",
          "body" => "Write a response",
          "options" => ["Field"]
      },
      %{
        Course.block("quiz")
        | "title" => "Quiz proof",
          "body" => "Choose one",
          "options" => ["A", "B"],
          "feedback" => "Try again"
      },
      %{
        Course.block("image")
        | "title" => "Image proof",
          "body" => "Hills",
          "url" => "/images/guide/hills.jpg"
      },
      %{Course.block("text") | "title" => "Text proof", "body" => "Read this"}
    ])
  end

  defp draft_with(blocks) do
    put_in(
      %{Course.new() | "certificate" => true},
      ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
      blocks
    )
  end

  defp open_image_lesson(view, draft) do
    render_click(view, "navigate", %{"screen" => "studio"})
    render_submit(view, "import", %{"json" => Course.export_json(draft)})
    render_click(view, "publish")
    view |> form("form[phx-submit=manage-create]", name: "Pictures") |> render_submit()
    render_click(view, "navigate", %{"screen" => "home"})
    view |> element("#learn-resume") |> render_click()
  end

  defp attach(view, name, type, bytes) do
    selector = "form[phx-submit=attach]"
    file = file_input(view, selector, :submission, [%{name: name, type: type, content: bytes}])
    render_upload(file, name)
    view |> form(selector) |> render_submit()
  end
end
