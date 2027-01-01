defmodule NewYouWeb.LearningLive do
  @moduledoc "Author and experience a course in a private, synthetic development workspace."
  use Phoenix.LiveView, log: false
  import NewYouWeb.CoreComponents, only: [icon: 1]
  alias NewYou.Learning
  alias NewYou.Learning.{Course, Editor, Examples, Management, Progress, SubmissionImage}
  alias NewYouWeb.{LearningStudio, LearningManagement, LearningPlayer, LearningValidation}
  import NewYou.Learning.Text, only: [t: 3, learner_label: 1, edition_label: 2]

  @sections ~w(home library resources certificates progress studio manage)
  @impl true
  def mount(_, %{"workspace" => id}, socket) do
    today = today()

    case Learning.fetch(id) do
      {:ok, workspace} ->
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
            screen: "home",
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

  # The synthetic edition calendar uses South African local dates.
  defp today, do: DateTime.utc_now() |> DateTime.add(2, :hour) |> DateTime.to_date()
  defp find(list, id), do: Enum.find(list, &(&1["id"] == id))

  defp attempts(data, person),
    do: Enum.filter(data["attempts"], &(&1["person_id"] == person["id"]))

  defp enrolled(data, person), do: Enum.filter(data["editions"], &(person["id"] in &1["members"]))

  defp current(data, person, edition, today) do
    Enum.find(attempts(data, person), &(&1["edition_id"] == edition["id"])) ||
      Progress.attempt(edition, person["id"], today)
  end

  @impl true
  def handle_event(_, _, %{assigns: %{screen: "unavailable"}} = socket), do: {:noreply, socket}

  def handle_event(event, params, socket) do
    socket =
      assign(socket,
        today: today(),
        error: nil,
        error_context: LearningValidation.context(event, params),
        notice: nil
      )

    result = change(event, params, socket.assigns, socket)

    if socket.assigns.screen == "player" and
         (result.assigns.screen != "player" or result.assigns.lesson != socket.assigns.lesson) do
      {:noreply, clear_uploads(result)}
    else
      {:noreply, result}
    end
  end

  defp change("editor-input", params, %{screen: "editor"} = a, socket) do
    assign(socket, ui: Map.put(a.ui, "pending", params))
  end

  defp change("editor-discard", _, %{screen: "editor"} = a, socket) do
    # Remount the form so the browser also drops its edited field values.
    ui = a.ui |> Map.delete("pending") |> Map.update("reset", 1, &(&1 + 1))
    assign(socket, ui: ui)
  end

  # Apply the current form before changing selection, previewing or publishing.
  # A validation or persistence failure leaves the edit available for correction.
  defp change(event, params, %{screen: "editor", ui: %{"pending" => pending}} = a, socket)
       when event != "editor-save" do
    saved = change("editor-save", pending, a, socket)
    if saved.assigns.error, do: saved, else: change(event, params, saved.assigns, saved)
  end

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

  defp change("new-course", _, %{screen: "studio"}, socket), do: add_course(socket, Course.new())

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

  defp change("edit", %{"id" => id}, a, socket) do
    case find(a.data["courses"], id) do
      nil -> unavailable(socket)
      course -> assign(page(socket, "editor"), course: course)
    end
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
        data = Map.update!(a.data, "courses", fn courses -> replace(courses, course) end)
        persist(socket, data, course: course, ui: Map.delete(ui, "pending"))

      {:error, msg} ->
        assign(socket,
          error: LearningStudio.error_message(a.lang, msg),
          error_context:
            if(event == "editor-save", do: LearningValidation.studio(context, msg), else: context)
        )
    end
  end

  defp change("publish", _, %{screen: "editor"} = a, socket) do
    assign(page(socket, "manage"), ui: %{"publish" => a.course["id"]})
  end

  defp change("manage-" <> _ = event, params, %{screen: "manage"} = a, socket) do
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

  defp change("preview", _, %{screen: "editor"} = a, socket) do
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
       when event in ["start", "open", "certificate"] do
    case find(enrolled(a.data, a.person), id) do
      nil ->
        unavailable(socket)

      edition ->
        attempt = current(a.data, a.person, edition, a.today)
        visit(event, params, edition, attempt, socket)
    end
  end

  defp change(event, params, %{screen: "player", preview: false} = a, socket)
       when event in ~w(respond complete bookmark attach validate-upload) do
    case Progress.status(a.edition, a.attempt, a.lesson, a.today) do
      state when state in [:available, :done] -> interact(event, params, a, socket)
      _ -> unavailable(page(socket, "library"))
    end
  end

  defp change(_, _, _, socket), do: unavailable(socket)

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

  defp add_course(socket, course) do
    data = Map.update!(socket.assigns.data, "courses", &[course | &1])
    persist(socket, data, course: course, screen: "editor", ui: %{})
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

  defp links(lang) do
    [
      {"home", "hero-home", t(lang, "Today", "Vandag")},
      {"library", "hero-book-open", t(lang, "My learning", "My kursusse")},
      {"progress", "hero-chart-bar", t(lang, "Progress", "Vordering")},
      {"resources", "hero-bookmark", t(lang, "Saved lessons", "Gestoorde lesse")},
      {"certificates", "hero-trophy", t(lang, "Certificates", "Sertifikate")},
      {"studio", "hero-square-3-stack-3d", t(lang, "Creator Studio", "Skepperstudio")},
      {"manage", "hero-user-group", t(lang, "Manage", "Bestuur")}
    ]
  end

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

  defp action_label(lang, j) do
    cond do
      not j.can_open -> t(lang, "Unavailable", "Nie beskikbaar nie")
      !j.next -> t(lang, "Review lessons", "Hersien lesse")
      j.attempt["current"] -> t(lang, "Continue learning", "Leer verder")
      true -> t(lang, "Start course", "Begin kursus")
    end
  end

  defp path(assigns) do
    ~H"""
    <ol class="learn-trail">
      <li :for={{l, i} <- Enum.with_index(@journey.lessons, 1)}>
        <% state = Progress.status(@journey.edition, @journey.attempt, l, @today) %>
        <button
          class="learn-stop"
          data-active={to_string(@journey.next == l)}
          disabled={state not in [:done, :available]}
          phx-click="open"
          phx-value-edition={@journey.edition["id"]}
          phx-value-lesson={l["id"]}
        >
          <span class="learn-step" data-done={to_string(state == :done)}>
            <%= if state==:done do %>
              <.icon name="hero-check" class="size-6" />
            <% else %>
              {i}
            <% end %>
          </span>
          <span class="learn-stop-title"><small>{t(@lang, "Lesson", "Les")} {i}</small><strong>{l[
            "title"
          ]}</strong></span>
          <span class="learn-pill">{state_label(@lang, state, l)}</span>
          <.icon
            name={if state in [:available, :done], do: "hero-chevron-right", else: "hero-lock-closed"}
            class="size-5"
          />
        </button>
      </li>
    </ol>
    """
  end

  defp state_label(lang, :done, _), do: t(lang, "Completed", "Voltooi")
  defp state_label(lang, :available, _), do: t(lang, "Available", "Beskikbaar")
  defp state_label(lang, :expired, _), do: t(lang, "Access ended", "Toegang beëindig")

  defp state_label(lang, :prerequisite, _),
    do: t(lang, "Finish previous lessons", "Voltooi vorige lesse")

  defp state_label(lang, :future, l),
    do: t(lang, "Opens on day ", "Open op dag ") <> to_string(l["day"])
end
