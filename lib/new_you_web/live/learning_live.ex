defmodule NewYouWeb.LearningLive do
  @moduledoc "Author and experience a course in a private, synthetic development workspace."
  use Phoenix.LiveView, log: false
  import NewYouWeb.CoreComponents, only: [icon: 1]
  alias NewYou.Learning

  alias NewYou.Learning.{
    Assessment,
    Challenge,
    Course,
    Editor,
    Examples,
    Management,
    Progress,
    Schedule,
    Study,
    SubmissionImage
  }

  alias NewYouWeb.{
    LearningAssessment,
    LearningJourney,
    LearningManagement,
    LearningNavigation,
    LearningOverview,
    LearningPlayer,
    LearningSchedule,
    LearningStudio,
    LearningValidation
  }

  import NewYou.Learning.Text, only: [t: 3, edition_label: 2]

  @management ~w(manage editions enrolments reports submissions)
  @sections ~w(home library resources certificates progress overview studio catalog quizzes awards) ++
              @management
  @catalog Course.types() ++ ~w(layout-reading layout-video layout-exercise)
  @impl true
  def mount(_, %{"workspace" => id}, socket) do
    today = today()

    case Learning.fetch(id) do
      {:ok, workspace} ->
        if connected?(socket), do: Phoenix.PubSub.subscribe(NewYou.PubSub, "learning:#{id}")
        data = if workspace, do: workspace.data, else: Examples.seed(today)

        socket =
          socket
          |> assign(
            workspace_id: id,
            workspace: workspace,
            data: data,
            lang: data["language"] || "en",
            today: today,
            error: nil,
            error_context: nil,
            notice: nil,
            person: find(data["people"], data["active"]) || hd(data["people"]),
            course: nil,
            lesson: nil,
            attempt: nil,
            edition: nil,
            preview: false,
            screen: if(socket.assigns.live_action == :studio, do: "overview", else: "home"),
            ui: %{}
          )
          |> allow_upload(:submission,
            accept: ~w(.png .jpg .jpeg),
            max_entries: 1,
            max_file_size: SubmissionImage.max_bytes()
          )

        {:ok, socket}

      _ ->
        {:ok, assign(socket, screen: "unavailable")}
    end
  end

  # An access change in Studio also applies to learner tabs in this signed workspace.
  # Never replace a pending draft or promote a stale edit to a newer lock version.
  @impl true
  def handle_info(:learning_access_changed, %{assigns: a} = socket) do
    case Learning.fetch(a.workspace_id) do
      {:ok, %{data: data} = row} ->
        person = find(data["people"], a.person["id"]) || hd(data["people"])
        socket = assign(socket, data: data, person: person)

        socket = if can_refresh?(a, data), do: assign(socket, workspace: row), else: socket

        if a.screen in ~w(player path certificate) and not a.preview and
             !find(enrolled(data, person), a.edition["id"]) do
          {:noreply, socket |> clear_uploads() |> page("library") |> unavailable()}
        else
          {:noreply, socket}
        end

      _ ->
        {:noreply, assign(socket, screen: "unavailable")}
    end
  end

  def handle_info(
        {:autosave, ref},
        %{assigns: %{screen: "editor", ui: %{"pending" => params, "autosave" => ref}}} = socket
      ) do
    socket = assign(socket, ui: Map.delete(socket.assigns.ui, "autosave"))
    {:noreply, change("editor-save", params, socket.assigns, socket)}
  end

  def handle_info({:autosave, _}, socket), do: {:noreply, socket}

  defp can_refresh?(%{screen: screen}, _)
       when screen in ~w(home library progress resources certificates), do: true

  defp can_refresh?(%{workspace: nil}, _), do: false

  defp can_refresh?(%{workspace: row}, data),
    do: Map.delete(data, "editions") == Map.delete(row.data, "editions")

  # The synthetic edition calendar uses South African local dates.
  defp today, do: DateTime.utc_now() |> DateTime.add(2, :hour) |> DateTime.to_date()
  defp find(list, id), do: Enum.find(list, &(&1["id"] == id))

  defp attempts(data, person),
    do: Enum.filter(data["attempts"], &(&1["person_id"] == person["id"]))

  defp enrolled(data, person),
    do: Enum.filter(data["editions"], &Management.active?(&1, person["id"]))

  defp current(data, person, edition, today) do
    Enum.find(attempts(data, person), &(&1["edition_id"] == edition["id"])) ||
      Progress.attempt(edition, person["id"], today)
  end

  @impl true
  def handle_event(_, _, %{assigns: %{screen: "unavailable"}} = socket), do: {:noreply, socket}

  def handle_event(event, params, socket) do
    socket =
      if event == "study-playback" do
        assign(socket, today: today())
      else
        assign(socket,
          today: today(),
          error: nil,
          error_context: LearningValidation.context(event, params),
          notice: nil
        )
      end

    result = change(event, params, socket.assigns, socket)

    if socket.assigns.screen == "player" and
         (result.assigns.screen != "player" or result.assigns.lesson != socket.assigns.lesson) do
      {:noreply, clear_uploads(result)}
    else
      {:noreply, result}
    end
  end

  defp change("editor-input", params, %{screen: "editor"} = a, socket) do
    {item, _kind, _topic} = Editor.selection(a.course, a.ui)

    if params["item_id"] == item["id"] and
         params["editor_generation"] == Integer.to_string(a.ui["reset"] || 0) do
      ref = make_ref()
      Process.send_after(self(), {:autosave, ref}, 900)

      assign(socket,
        ui:
          Map.merge(a.ui, %{
            "pending" => Map.delete(params, "editor_generation"),
            "autosave" => ref
          })
      )
    else
      socket
    end
  end

  defp change("editor-discard", _, %{screen: "editor"} = a, socket) do
    # Remount the form so the browser also drops its edited field values.
    ui = a.ui |> Map.drop(~w(pending autosave saved)) |> Map.update("reset", 1, &(&1 + 1))
    assign(socket, ui: ui)
  end

  # Apply the current form before changing selection, previewing or publishing.
  # A validation or persistence failure leaves the edit available for correction.
  defp change(event, params, %{screen: "editor", ui: %{"pending" => pending}} = a, socket)
       when event != "editor-save" do
    saved = change("editor-save", pending, a, socket)
    if saved.assigns.error, do: saved, else: change(event, params, saved.assigns, saved)
  end

  defp change("operations", _, _, socket), do: redirect(socket, to: "/dev/operations")

  defp change("navigate", %{"screen" => screen}, _, socket) when screen in @sections,
    do: page(socket, screen)

  defp change("language", _, a, socket) do
    lang = if a.lang == "en", do: "af", else: "en"
    persist(socket, Map.put(a.data, "language", lang), lang: lang)
  end

  defp change("person", %{"id" => id}, a, socket) do
    case find(a.data["people"], id) do
      nil ->
        unavailable(socket)

      person ->
        persist(socket, Map.put(a.data, "active", id),
          person: person,
          screen: "home",
          ui: %{},
          preview: false
        )
    end
  end

  defp change("new-course", _, %{screen: screen}, socket) when screen in ~w(studio overview),
    do: add_course(socket, Course.new())

  defp change("challenge", _, %{screen: screen, lang: lang}, socket)
       when screen in ~w(studio overview),
       do: add_course(socket, Challenge.course(lang))

  defp change("catalog-select", %{"type" => type}, %{screen: "catalog"}, socket)
       when type in @catalog, do: assign(socket, ui: %{"component" => type})

  defp change("component-course", %{"type" => type}, %{screen: "catalog"}, socket)
       when type in @catalog do
    course = Course.new()
    [lesson] = Course.lessons(course)

    {lesson, selected} =
      case type do
        "layout-" <> layout ->
          {%{lesson | "layout" => layout}, lesson["id"]}

        type ->
          block = Course.block(type)
          {put_in(lesson, ["topics", Access.at(0), "blocks"], [block]), block["id"]}
      end

    add_course(socket, put_in(course, ["modules", Access.at(0), "lessons"], [lesson]), selected)
  end

  defp change("assessment-" <> _ = event, params, %{screen: section} = a, socket)
       when section in ~w(awards quizzes) do
    case Assessment.change(a.data, a.ui, event, params) do
      {:ok, data, ui} ->
        notice =
          if event in ~w(assessment-quiz assessment-award),
            do: t(a.lang, "Draft settings saved.", "Konsepinstellings gestoor.")

        persist(socket, data, ui: ui, notice: notice)

      {:error, _} ->
        error(socket, "Check the course and settings.", "Gaan die kursus en instellings na.")
    end
  end

  defp change("import", %{"json" => text}, %{screen: "studio"}, socket)
       when is_binary(text) and byte_size(text) < 1_000_000 do
    case Course.import_json(text) do
      {:ok, course} ->
        add_course(socket, course)

      _ ->
        socket
        |> assign(
          error_context: LearningValidation.link(error_context(socket), ["json"], ["json"])
        )
        |> error(
          "Check the course JSON and component fields.",
          "Gaan die kursus se JSON en velde na."
        )
    end
  end

  defp change("duplicate", %{"id" => id}, %{screen: "studio"} = a, socket) do
    with %{} = course <- find(a.data["courses"], id),
         {:ok, copy} <- Course.import_json(Course.export_json(course)) do
      add_course(socket, Map.update!(copy, "title", &(&1 <> t(a.lang, " (copy)", " (kopie)"))))
    else
      _ -> unavailable(socket)
    end
  end

  defp change("edit", %{"id" => id} = params, a, socket) do
    case find(a.data["courses"], id) do
      nil ->
        unavailable(socket)

      course ->
        assign(page(socket, "editor"), course: course, ui: %{"selected" => params["item"]})
    end
  end

  defp change("schedule", _, %{screen: "editor"}, socket), do: page(socket, "schedule")

  defp change("schedule-" <> _ = event, params, %{screen: "schedule"} = a, socket) do
    save_edit(socket, Schedule.change(a.course, a.ui, event, params))
  end

  defp change("reuse-question", params, %{screen: "editor"} = a, socket) do
    save_edit(socket, Editor.copy_question(a.course, a.ui, a.data["courses"], params))
  end

  # Preview and Publish submit the selected form itself. Do not depend on a
  # preceding phx-change having reached the server, or navigate on failed saves.
  defp change("editor-save", %{"intent" => intent} = params, %{screen: "editor"} = a, socket) do
    {item, _kind, _topic} = Editor.selection(a.course, a.ui)

    if intent in ~w(preview publish) and params["item_id"] == item["id"] and
         params["editor_generation"] == Integer.to_string(a.ui["reset"] || 0) do
      pending = Map.drop(params, ["intent", "editor_generation"])
      socket = assign(socket, ui: Map.put(a.ui, "pending", pending))
      saved = change("editor-save", pending, socket.assigns, socket)
      if saved.assigns.error, do: saved, else: change(intent, %{}, saved.assigns, saved)
    else
      unavailable(socket)
    end
  end

  defp change("editor-" <> _ = event, params, %{screen: "editor"} = a, socket) do
    context = LearningValidation.context(event, params)
    socket = assign(socket, error_context: context)

    case Editor.change(a.course, a.ui, event, params) do
      {:ok, course, ui} ->
        save_edit(socket, {:ok, course, ui})

      {:error, msg} ->
        assign(socket,
          error: LearningStudio.error_message(a.lang, msg),
          error_context:
            if(event == "editor-save", do: LearningValidation.studio(context, msg), else: context)
        )
    end
  end

  defp change("publish", _, %{screen: screen} = a, socket) when screen in ~w(editor schedule) do
    assign(page(socket, "editions"), ui: %{"publish" => a.course["id"]})
  end

  defp change("manage-" <> _ = event, params, %{screen: section} = a, socket)
       when section in @management do
    case Management.change(a.data, a.ui, event, params, a.today) do
      {:ok, data, ui} ->
        notice =
          if event == "manage-create",
            do:
              t(
                a.lang,
                "Edition published in this workspace.",
                "Uitgawe in hierdie werkruimte gepubliseer."
              )

        persist(socket, data, ui: ui, notice: notice)

      {:error, msg} ->
        assign(socket,
          error: LearningManagement.error_message(a.lang, msg),
          error_context: LearningValidation.management(a.error_context, msg)
        )
    end
  end

  defp change("preview", _, %{screen: screen} = a, socket) when screen in ~w(editor schedule) do
    if Course.valid?(a.course) do
      edition = %{
        "id" => "preview",
        "course" => a.course,
        "start" => Date.to_iso8601(a.today),
        "access_days" => 0,
        "members" => [a.person["id"]]
      }

      assign(page(socket, "player"),
        preview: true,
        edition: edition,
        attempt: Progress.attempt(edition, a.person["id"], a.today),
        lesson: hd(Course.lessons(a.course))
      )
    else
      unavailable(socket)
    end
  end

  defp change("preview-lesson", %{"lesson" => id}, %{preview: true} = a, socket) do
    assign(socket, lesson: find(Course.lessons(a.course), id) || a.lesson)
  end

  defp change(event, %{"edition" => id} = params, a, socket)
       when event in ["start", "open", "certificate", "path"] do
    case find(enrolled(a.data, a.person), id) do
      nil ->
        unavailable(socket)

      edition ->
        attempt = current(a.data, a.person, edition, a.today)
        visit(event, params, edition, attempt, socket)
    end
  end

  defp change(event, params, %{screen: "player", preview: false} = a, socket)
       when event in ~w(respond complete bookmark attach validate-upload study-note study-topic study-playback) do
    case Progress.status(a.edition, a.attempt, a.lesson, a.today) do
      state when state in [:available, :done] -> interact(event, params, a, socket)
      _ -> unavailable(page(socket, "library"))
    end
  end

  defp change(_, _, _, socket), do: unavailable(socket)

  defp save_edit(socket, {:ok, course, ui}) do
    data = Map.update!(socket.assigns.data, "courses", &replace(&1, course))

    ui =
      ui
      |> Map.drop(~w(pending autosave))
      |> Map.put("saved", course != socket.assigns.course || Map.has_key?(ui, "pending"))

    persist(socket, data, course: course, ui: ui, error: nil)
  end

  defp save_edit(socket, {:error, reason}),
    do: assign(socket, error: LearningStudio.error_message(socket.assigns.lang, reason))

  defp visit("path", _, edition, _, socket), do: assign(page(socket, "path"), edition: edition)

  defp visit("certificate", _, edition, attempt, socket) do
    if attempt["completed"] && edition["course"]["certificate"] do
      assign(page(socket, "certificate"), edition: edition, attempt: attempt)
    else
      unavailable(socket)
    end
  end

  defp visit("open", params, edition, attempt, socket) do
    open(socket, edition, attempt, find(Course.lessons(edition["course"]), params["lesson"]))
  end

  defp visit("start", _, edition, attempt, socket) do
    lesson =
      Progress.next(edition, attempt, socket.assigns.today) ||
        Enum.find(Course.lessons(edition["course"]), &(&1["id"] in attempt["done"]))

    open(socket, edition, attempt, lesson)
  end

  defp interact("study-" <> _ = event, params, a, socket) do
    case Study.change(a.attempt, a.lesson, event, params) do
      {:ok, attempt} -> store_attempt(socket, attempt, [])
      {:error, :invalid} -> unavailable(socket)
    end
  end

  defp interact("bookmark", _, a, socket) do
    id = a.lesson["id"]

    attempt =
      Map.update!(a.attempt, "bookmarks", fn ids ->
        if id in ids, do: List.delete(ids, id), else: [id | ids]
      end)

    store_attempt(socket, attempt, [])
  end

  defp interact("validate-upload", params, a, socket) do
    socket = assign(socket, ui: Map.put(a.ui, "submission", params["block_id"]))

    if Enum.any?(a.uploads.submission.entries, &(not &1.valid?)) do
      socket
      |> clear_uploads()
      |> upload_error("Choose one JPEG or PNG up to 1.5 MB.", "Kies een JPEG of PNG tot 1.5 MB.")
    else
      socket
    end
  end

  defp interact("attach", %{"block_id" => id}, a, socket) do
    valid = Enum.any?(Progress.blocks(a.lesson), &(&1["id"] == id and &1["type"] == "submission"))

    if valid and a.lesson["id"] not in a.attempt["done"] and
         uploaded_entries(socket, :submission) |> elem(1) == [] do
      case consume_uploaded_entries(socket, :submission, &consume_image/2) do
        [url] when is_binary(url) ->
          store_attempt(socket, replace_submission(a.attempt, id, url), [])

        _ ->
          upload_error(
            socket,
            "Choose a readable JPEG or PNG up to 1.5 MB and 16 megapixels.",
            "Kies ’n leesbare JPEG of PNG van hoogstens 1.5 MB en 16 megapiksels."
          )
      end
    else
      unavailable(socket)
    end
  end

  defp interact(event, params, a, socket) when event in ["respond", "complete"] do
    id = a.lesson["id"]

    with ^id <- params["lesson_id"],
         responses when is_map(responses) <- Map.get(params, "response", %{}),
         {:ok, attempt} <- Progress.update(a.edition, a.attempt, id, responses, a.today) do
      if event == "respond",
        do: store_attempt(socket, attempt, ui: Map.delete(a.ui, "incorrect")),
        else: finish(socket, attempt)
    else
      _ -> unavailable(socket)
    end
  end

  defp interact(_, _, _, socket), do: unavailable(socket)

  defp replace_submission(attempt, id, url) do
    if attempt["responses"][id] == url do
      attempt
    else
      attempt
      |> put_in(["responses", id], url)
      |> Map.update!("feedback", &Map.delete(&1, id))
    end
  end

  defp clear_uploads(socket) do
    Enum.reduce(socket.assigns.uploads.submission.entries, socket, fn entry, acc ->
      cancel_upload(acc, :submission, entry.ref)
    end)
  end

  # LiveView's UploadTmpFileWriter allocates this path with Plug.Upload.random_file/1.
  # The browser supplies the file bytes, never the server path or filename.
  # sobelow_skip ["Traversal.FileModule"]
  defp consume_image(%{path: path}, _entry) do
    case File.read(path) do
      {:ok, bytes} -> {:ok, SubmissionImage.data_url(bytes)}
      {:error, _} -> {:ok, nil}
    end
  end

  defp finish(socket, attempt) do
    a = socket.assigns

    case Progress.complete(a.edition, attempt, a.lesson["id"], a.today) do
      {:ok, updated} ->
        next = Progress.next(a.edition, updated, a.today)

        screen =
          cond do
            updated["completed"] && a.edition["course"]["certificate"] -> "certificate"
            next -> "player"
            true -> "progress"
          end

        store_attempt(socket, updated,
          lesson: next,
          screen: screen,
          ui: %{},
          notice: t(a.lang, "Lesson complete.", "Les voltooi.")
        )

      {:error, missing} when is_list(missing) ->
        store_attempt(socket, attempt,
          ui: Map.put(a.ui, "incorrect", missing),
          error_context: LearningValidation.link(a.error_context, ["required"]),
          error:
            t(
              a.lang,
              "Check the answers and required activities below.",
              "Gaan die antwoorde en vereiste aktiwiteite hieronder na."
            )
        )

      _ ->
        unavailable(socket)
    end
  end

  defp open(socket, edition, attempt, lesson) do
    status = lesson && Progress.status(edition, attempt, lesson, socket.assigns.today)

    if status in [:done, :available] do
      # Reviewing completed work must not replace the last unfinished step.
      attempt = if status == :done, do: attempt, else: %{attempt | "current" => lesson["id"]}

      store_attempt(socket, attempt,
        screen: "player",
        preview: false,
        ui: %{},
        lesson: lesson,
        edition: edition
      )
    else
      error(socket, "This lesson is not available yet.", "Hierdie les is nog nie beskikbaar nie.")
    end
  end

  defp page(socket, screen), do: assign(socket, screen: screen, preview: false, ui: %{})
  defp error(socket, en, af), do: assign(socket, error: t(socket.assigns.lang, en, af))

  defp error_context(socket), do: socket.assigns.error_context

  defp upload_error(socket, en, af) do
    socket
    |> assign(error_context: LearningValidation.link(error_context(socket), ["image"], ["image"]))
    |> error(en, af)
  end

  defp unavailable(socket),
    do: error(socket, "That item is unavailable.", "Daardie item is nie beskikbaar nie.")

  defp add_course(socket, course, selected \\ nil) do
    data = Map.update!(socket.assigns.data, "courses", &[course | &1])
    persist(socket, data, course: course, screen: "editor", ui: %{"selected" => selected})
  end

  defp replace(items, item),
    do: Enum.map(items, fn old -> if old["id"] == item["id"], do: item, else: old end)

  defp store_attempt(socket, attempt, opts) do
    data =
      Map.update!(socket.assigns.data, "attempts", fn items ->
        if find(items, attempt["id"]), do: replace(items, attempt), else: [attempt | items]
      end)

    persist(socket, data, Keyword.put(opts, :attempt, attempt))
  end

  defp persist(%{assigns: %{data: data}} = socket, data, opts), do: assign(socket, opts)

  defp persist(socket, data, opts) do
    a = socket.assigns

    result =
      if a.workspace,
        do: Learning.save(a.workspace_id, a.workspace, data),
        else: Learning.create(a.workspace_id, data)

    case result do
      {:ok, row} ->
        if data["editions"] != a.data["editions"] do
          Phoenix.PubSub.broadcast_from(
            NewYou.PubSub,
            self(),
            "learning:#{a.workspace_id}",
            :learning_access_changed
          )
        end

        assign(socket, [workspace: row, data: row.data] ++ opts)

      {:error, _} ->
        error(
          socket,
          "Couldn’t save. Reload to get the latest version.",
          "Kon nie stoor nie. Herlaai vir die nuutste weergawe."
        )
    end
  end

  defp cover(%{"cover" => ""}), do: "/images/guide/hills.jpg"
  defp cover(course), do: course["cover"]

  defp journeys(data, person, today) do
    for e <- enrolled(data, person) do
      a = current(data, person, e, today)
      lessons = Course.lessons(e["course"])

      %{
        edition: e,
        course: e["course"],
        attempt: a,
        lessons: lessons,
        pct: Progress.percent(e, a),
        next: Progress.next(e, a, today),
        can_open: Enum.any?(lessons, &(Progress.status(e, a, &1, today) in [:available, :done]))
      }
    end
  end
end
