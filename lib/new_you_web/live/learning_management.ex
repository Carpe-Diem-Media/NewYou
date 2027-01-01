defmodule NewYouWeb.LearningManagement do
  @moduledoc false
  use NewYouWeb, :html
  alias NewYou.Learning.{Management, Progress}
  alias NewYouWeb.LearningValidation
  import NewYou.Learning.Text, only: [course_label: 2, t: 3, learner_label: 1]

  def manage(assigns) do
    course = Enum.find(assigns.data["courses"], &(&1["id"] == assigns.ui["publish"]))
    section = Map.get(assigns, :section, "manage")

    assigns =
      assign(assigns,
        section: section,
        draft: course,
        reuse: Enum.find(assigns.data["editions"], &(&1["id"] == assigns.ui["reuse"])),
        summaries:
          Enum.map(assigns.data["editions"], &Management.summary(&1, assigns.data["attempts"])),
        publishing: section in ["manage", "editions"],
        enrolling: section in ["manage", "enrolments"]
      )
      |> assign_new(:error_context, fn -> nil end)

    ~H"""
    <div class="learn-stack learn-management" id="learning-management">
      <p :if={@error} id="learning-error" class="learn-error" role="alert">{@error}</p>
      <.publication
        :if={@publishing && @draft}
        reuse={@reuse}
        draft={@draft}
        people={@data["people"]}
        person={@person}
        today={@today}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
      <form
        :if={@publishing && !@draft && @data["courses"] != []}
        class="learn-card learn-row"
        phx-submit="manage-publish"
        {LearningValidation.form_attrs(@error, @error_context, "manage-publish")}
      >
        <label class="learn-field">
          {t(@lang, "Course draft", "Kursuskonsep")}
          <select name="id">
            <option :for={course <- @data["courses"]} value={course["id"]}>
              {course_label(@lang, course)}
            </option>
          </select>
        </label>
        <button class="learn-btn">{t(@lang, "New edition", "Nuwe uitgawe")}</button>
      </form>
      <.roster
        :if={@enrolling}
        people={@data["people"]}
        preview={@ui["preview"]}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
      <h2 :if={@section == "manage"}>
        {t(@lang, "Progress and submissions", "Vordering en indienings")}
      </h2>
      <p :if={@data["editions"] == []} class="learn-muted">
        {t(
          @lang,
          "Publish an edition to see learner progress here.",
          "Publiseer ’n uitgawe om leerders se vordering hier te sien."
        )}
      </p>
      <.comparison
        :if={@section in ["reports", "manage"] && @summaries != []}
        summaries={@summaries}
        lang={@lang}
      />
      <form
        :if={@enrolling && @summaries != []}
        class="learn-manage-fields"
        id="manage-filter"
        phx-change="manage-filter"
        phx-submit="manage-filter"
        {LearningValidation.form_attrs(@error, @error_context, "manage-filter")}
      >
        <label class="learn-field">
          {t(@lang, "Search enrolments", "Soek inskrywings")}
          <input type="search" name="query" phx-debounce="200" value={@ui["query"]} />
        </label>
        <label class="learn-field">
          {t(@lang, "Filter learners", "Filtreer leerders")}
          <select name="status">
            <option :for={{key, label} <- filters(@lang)} value={key} selected={@ui["status"] == key}>
              {label}
            </option>
          </select>
        </label>
      </form>
      <.report
        :for={row <- @summaries}
        edition={row.edition}
        row={row}
        data={@data}
        lang={@lang}
        ui={@ui}
        enrolling={@enrolling}
        publishing={@publishing}
        section={@section}
        error={@error}
        error_context={@error_context}
      />
    </div>
    """
  end

  defp filters(lang) do
    [
      {"all", t(lang, "All learners", "Alle leerders")},
      {"active", t(lang, "Active", "Aktief")},
      {"suspended", t(lang, "Suspended", "Opgeskort")},
      {"completed", t(lang, "Completed", "Voltooi")}
    ]
  end

  defp comparison(assigns) do
    ~H"""
    <section class="learn-card learn-stack">
      <div class="learn-row">
        <h2>{t(@lang, "Edition comparison", "Vergelyk uitgawes")}</h2>
        <a
          class="learn-secondary"
          download="learning.csv"
          href={"data:text/csv;charset=utf-8;base64," <> Base.encode64(Management.csv(@summaries, @lang))}
        >
          {t(@lang, "Download CSV", "Laai CSV af")}
        </a>
      </div>
      <div :for={row <- @summaries} class="learn-manage-comparison">
        <strong>{row.edition["name"]} · v{row.edition["version"]}</strong>
        <progress class="learn-progress" value={row.rate} max="100" aria-label={row.edition["name"]}>{row.rate}%</progress>
        <span>{row.completed}/{row.enrolled} {t(@lang, "completed", "voltooi")} · {row.rate}%</span>
      </div>
    </section>
    """
  end

  @doc "Localizes a management validation error before it is assigned to the workspace."
  @spec error_message(String.t(), String.t()) :: String.t()
  def error_message(lang, message) do
    translation =
      case message do
        "Check the cover image, complete each block and make sure release days fit the course and access period." ->
          "Gaan die voorbladbeeld na, voltooi elke komponent en maak seker die vrystellingsdae pas by die kursus en toegangstydperk."

        "That learner is already on the list." ->
          "Daardie leerder is reeds op die lys."

        "Enter a fictional name and an address ending in @example.test." ->
          "Voer ’n denkbeeldige naam en ’n adres wat op @example.test eindig in."

        "Check the draft, edition name, start date and access days. Select at least one learner." ->
          "Gaan die konsep, uitgawenaam, begindatum en toegangsdae na. Kies minstens een leerder."

        "Preview the list again and check for new learners." ->
          "Bekyk die lys weer en kyk of daar nuwe leerders is."

        "Choose a submitted image and enter feedback." ->
          "Kies ’n ingediende beeld en voer terugvoer in."

        _ ->
          "Gaan jou keuse na en probeer weer."
      end

    t(lang, message, translation)
  end

  defp publication(assigns) do
    ~H"""
    <form
      id={"manage-create-#{@draft["id"]}#{@reuse && @reuse["id"]}"}
      class="learn-card learn-stack"
      phx-submit="manage-create"
      {LearningValidation.form_attrs(@error, @error_context, "manage-create")}
    >
      <div>
        <p class="learn-kicker">{t(@lang, "New edition", "Nuwe uitgawe")}</p>
        <h2>{@draft["title"]}</h2>
        <p class="learn-muted">
          {t(
            @lang,
            "Later edits to the draft won’t change this edition.",
            "Latere wysigings aan die konsep sal nie hierdie uitgawe verander nie."
          )}
        </p>
      </div>
      <div class="learn-manage-fields">
        <label class="learn-field">
          {t(@lang, "Edition name", "Uitgawenaam")}
          <input
            name="name"
            maxlength="100"
            required
            value={@reuse["name"] || @draft["title"]}
            {LearningValidation.field_attrs(@error, @error_context, "manage-create", "name")}
          />
        </label>
        <label class="learn-field">
          {t(@lang, "Start date", "Begindatum")}
          <input
            type="date"
            name="start"
            value={@reuse["start"] || Date.to_iso8601(@today)}
            required
            {LearningValidation.field_attrs(@error, @error_context, "manage-create", "start")}
          />
        </label>
        <label class="learn-field">
          {t(@lang, "Access days (0 for unlimited)", "Toegangsdae (0 vir onbeperk)")}
          <input
            type="number"
            name="access_days"
            min="0"
            value={@reuse["access_days"] || 0}
            required
            {LearningValidation.field_attrs(@error, @error_context, "manage-create", "access_days")}
          />
        </label>
      </div>
      <fieldset {LearningValidation.field_attrs(@error, @error_context, "manage-create", "members")}>
        <legend>{t(@lang, "Select learners", "Kies leerders")}</legend>
        <div class="learn-manage-fields">
          <label :for={person <- @people} class="learn-manage-member">
            <input
              type="checkbox"
              name="members[]"
              value={person["id"]}
              checked={!@reuse && person["id"] == @person["id"]}
              {LearningValidation.field_attrs(@error, @error_context, "manage-create", "members")}
            />
            <span>{person["name"]}<small>{person["email"]}</small></span>
          </label>
        </div>
      </fieldset>
      <div class="learn-row">
        <button class="learn-btn">{t(@lang, "Publish edition", "Publiseer uitgawe")}</button>
        <button
          type="button"
          class="learn-secondary"
          phx-click="manage-cancel"
          phx-value-key="publish"
        >{t(@lang, "Cancel", "Kanselleer")}</button>
      </div>
    </form>
    """
  end

  defp roster(assigns) do
    ~H"""
    <section class="learn-card learn-stack">
      <h2>
        {t(@lang, "Demo learners", "Demoleerders")} <span class="learn-pill">{length(@people)}</span>
      </h2>
      <p class="learn-muted">
        {t(
          @lang,
          "Use fictional names and @example.test addresses only. No invitations are sent.",
          "Gebruik slegs denkbeeldige name en @example.test-adresse. Geen uitnodigings word gestuur nie."
        )}
      </p>
      <form
        class="learn-manage-fields"
        phx-submit="manage-add"
        id={"manage-add-#{length(@people)}"}
        autocomplete="off"
        {LearningValidation.form_attrs(@error, @error_context, "manage-add")}
      >
        <label class="learn-field">{t(@lang, "Name", "Naam")}<input
          name="name"
          required
          maxlength="80"
          {LearningValidation.field_attrs(@error, @error_context, "manage-add", "name")}
        /></label>
        <label class="learn-field">{t(@lang, "Demo email", "Demo-e-pos")}<input
          type="email"
          name="email"
          placeholder="demo@example.test"
          required
          {LearningValidation.field_attrs(@error, @error_context, "manage-add", "email")}
        /></label>
        <button class="learn-secondary">{t(@lang, "Add learner", "Voeg leerder by")}</button>
      </form>
      <details>
        <summary>{t(@lang, "View learners", "Bekyk leerders")}</summary>
        <ul>
          <li :for={person <- @people}>{person["name"]} · {person["email"]}</li>
        </ul>
      </details>
      <form
        :if={!@preview}
        class="learn-stack"
        phx-submit="manage-preview"
        {LearningValidation.form_attrs(@error, @error_context, "manage-preview")}
      >
        <label class="learn-field">
          {t(
            @lang,
            "Paste CSV or spreadsheet rows with name and email",
            "Plak CSV- of sigbladrye met naam en e-pos"
          )}
          <textarea
            name="rows"
            rows="3"
            required
            placeholder={"Alex,alex@example.test\nSam,sam@example.test"}
            {LearningValidation.field_attrs(@error, @error_context, "manage-preview", "rows")}
          ></textarea>
        </label>
        <div>
          <button class="learn-secondary">{t(@lang, "Preview import", "Bekyk invoer")}</button>
        </div>
      </form>
      <div :if={@preview} class="learn-stack">
        <h3>{t(@lang, "Review import", "Gaan invoer na")}</h3>
        <ol class="learn-manage-preview">
          <li :for={row <- @preview}>
            {row["name"]} {row["email"]}
            <span class="learn-pill">{status(@lang, row["status"])}</span>
          </li>
        </ol>
        <div class="learn-row">
          <button
            class="learn-btn"
            phx-click="manage-confirm"
            {LearningValidation.form_attrs(@error, @error_context, "manage-confirm")}
            disabled={!Enum.any?(@preview, &(&1["status"] == "ready"))}
          >
            {t(@lang, "Add new learners", "Voeg nuwe leerders by")} ({Enum.count(
              @preview,
              &(&1["status"] == "ready")
            )})
          </button>
          <button class="learn-secondary" phx-click="manage-cancel" phx-value-key="preview">{t(
            @lang,
            "Cancel",
            "Kanselleer"
          )}</button>
        </div>
      </div>
    </section>
    """
  end

  defp status(lang, "ready"), do: t(lang, "New", "Nuut")
  defp status(lang, "duplicate"), do: t(lang, "Duplicate · skipped", "Duplikaat · oorgeslaan")
  defp status(lang, "invalid"), do: t(lang, "Invalid · skipped", "Ongeldig · oorgeslaan")

  defp report(assigns) do
    edition = assigns.edition

    members = Enum.filter(assigns.data["people"], &(&1["id"] in edition["members"]))

    query =
      if assigns.enrolling, do: String.downcase(String.trim(assigns.ui["query"] || "")), else: ""

    status = if assigns.enrolling, do: assigns.ui["status"]

    rows =
      for person <- members,
          id = person["id"],
          attempt <- [assigns.row.attempts[id]],
          String.contains?(String.downcase(learner_label(person)), query),
          matches?(status, edition, id, attempt),
          images = images(assigns.section, edition, attempt),
          assigns.section != "submissions" or images != [] do
        %{person: person, attempt: attempt, images: images}
      end

    assigns =
      assign(assigns,
        available: assigns.data["people"] -- members,
        rows: rows,
        filtered: query != "" or status in ["active", "suspended", "completed"],
        reusable: Enum.any?(assigns.data["courses"], &(&1["id"] == edition["course"]["id"])),
        paused: Map.get(edition, "paused", false)
      )

    ~H"""
    <article class="learn-card learn-stack" id={"manage-edition-#{@edition["id"]}"}>
      <header>
        <p class="learn-kicker">
          {@edition["course"]["title"]} · {t(@lang, "Version", "Weergawe")} {@edition["version"]}
        </p>
        <h3>{@edition["name"]}</h3>
        <p class="learn-muted">
          {t(@lang, "Starts", "Begin")} {@edition["start"]} · {if @edition["access_days"] == 0,
            do: t(@lang, "Unlimited access", "Onbeperkte toegang"),
            else:
              t(
                @lang,
                "#{@edition["access_days"]} days of access",
                "#{@edition["access_days"]} dae toegang"
              )}
        </p>
      </header>
      <div class="learn-row">
        <span class="learn-pill">{@row.enrolled} {t(@lang, "enrolled", "ingeskryf")}</span>
        <span class="learn-pill">{@row.started} {t(
          @lang,
          "started",
          "begin"
        )}</span>
        <span class="learn-pill">{@row.completed} {t(@lang, "completed", "voltooi")}</span>
      </div>
      <div class="learn-row">
        <strong :if={@paused}>{t(@lang, "Access paused", "Toegang onderbreek")}</strong>
        <button
          :if={@publishing}
          class="learn-secondary"
          phx-click={if @paused, do: "manage-resume", else: "manage-pause"}
          phx-value-edition={@edition["id"]}
          {LearningValidation.form_attrs(@error, @error_context, ["manage-resume", "manage-pause"], @edition["id"])}
        >
          {if @paused,
            do: t(@lang, "Resume access", "Hervat toegang"),
            else: t(@lang, "Pause access", "Onderbreek toegang")}
        </button>
        <button
          :if={@publishing && @reusable}
          class="learn-secondary"
          phx-click="manage-reuse"
          phx-value-edition={@edition["id"]}
          {LearningValidation.form_attrs(@error, @error_context, "manage-reuse", @edition["id"])}
        >
          {t(@lang, "Reuse settings", "Hergebruik instellings")}
        </button>
      </div>
      <details
        :if={@enrolling && @available != []}
        open={
          map_size(
            LearningValidation.form_attrs(@error, @error_context, "manage-enrol", @edition["id"])
          ) > 0
        }
      >
        <summary>{t(@lang, "Enrol more learners", "Skryf nog leerders in")}</summary>
        <form
          class="learn-stack"
          phx-submit="manage-enrol"
          {LearningValidation.form_attrs(@error, @error_context, "manage-enrol", @edition["id"])}
        >
          <input type="hidden" name="edition" value={@edition["id"]} />
          <label :for={p <- @available} class="learn-choice">
            <input
              type="checkbox"
              name="members[]"
              value={p["id"]}
              {LearningValidation.field_attrs(@error, @error_context, "manage-enrol", "members", @edition["id"])}
            /> {learner_label(p)}
          </label>
          <button class="learn-btn">{t(@lang, "Enrol selected learners", "Skryf gekose leerders in")}</button>
        </form>
      </details>
      <details
        :if={@section in ["manage", "reports", "enrolments"]}
        open={@filtered || @section == "manage"}
      >
        <summary>{t(@lang, "Learner progress", "Vordering van leerders")} ({length(@rows)})</summary>
        <p :if={@rows == []} role="status">
          {t(@lang, "No matching learners", "Geen ooreenstemmende leerders nie")}
        </p>
        <.member
          :for={row <- @rows}
          row={row}
          edition={@edition}
          lang={@lang}
          enrolling={@enrolling}
          error={@error}
          error_context={@error_context}
        />
      </details>
      <p :if={@section == "submissions" && @rows == []} class="learn-muted">
        {t(@lang, "No submissions yet", "Nog geen indienings nie")}
      </p>
      <.member
        :for={row <- @rows}
        :if={@section == "submissions"}
        row={row}
        edition={@edition}
        lang={@lang}
        enrolling={false}
        error={@error}
        error_context={@error_context}
      />
    </article>
    """
  end

  defp matches?("active", edition, id, _), do: Management.active?(edition, id)
  defp matches?("suspended", edition, id, _), do: id in Map.get(edition, "suspended", [])
  defp matches?("completed", _, _, attempt), do: attempt["completed"] != nil
  defp matches?(_, _, _, _), do: true

  defp images(section, edition, attempt)
       when section in ["manage", "submissions"] and is_map(attempt) do
    Management.submissions(edition, attempt) |> Enum.sort_by(&(&1.feedback != nil))
  end

  defp images(_, _, _), do: []

  defp member(assigns) do
    %{person: person, attempt: attempt, images: images} = assigns.row

    assigns =
      assign(assigns,
        person: person,
        attempt: attempt,
        images: images,
        suspended: person["id"] in Map.get(assigns.edition, "suspended", []),
        percent: if(attempt, do: Progress.percent(assigns.edition, attempt), else: 0)
      )

    ~H"""
    <section class="learn-manage-result learn-stack">
      <div class="learn-manage-fields">
        <strong>{learner_label(@person)}</strong>
        <progress
          class="learn-progress"
          value={@percent}
          max="100"
          aria-label={learner_label(@person)}
        >{@percent}%</progress>
        <span>{if @attempt, do: "#{@percent}%", else: t(@lang, "Not started", "Nog nie begin nie")}</span>
      </div>
      <div :if={@enrolling} class="learn-row">
        <span :if={@suspended} class="learn-pill">{t(@lang, "Suspended", "Opgeskort")}</span>
        <button
          class="learn-secondary"
          phx-value-person={@person["id"]}
          phx-value-edition={@edition["id"]}
          phx-click={if @suspended, do: "manage-restore", else: "manage-suspend"}
          {LearningValidation.form_attrs(
            @error,
            @error_context,
            ["manage-restore", "manage-suspend"],
            {@edition["id"], @person["id"]}
          )}
        >
          {if @suspended,
            do: t(@lang, "Restore access", "Herstel toegang"),
            else: t(@lang, "Suspend access", "Skort toegang op")}
        </button>
      </div>
      <form
        :for={image <- @images}
        class="learn-manage-review"
        phx-submit="manage-feedback"
        id={"review-#{@attempt["id"]}-#{image.id}"}
        {LearningValidation.form_attrs(@error, @error_context, "manage-feedback", {@attempt["id"], image.id})}
      >
        <input type="hidden" name="attempt" value={@attempt["id"]} />
        <input type="hidden" name="block" value={image.id} />
        <img
          src={image.image}
          alt={t(@lang, "Image submitted by ", "Beeld ingedien deur ") <> learner_label(@person)}
          loading="lazy"
        />
        <div class="learn-stack">
          <span class="learn-pill">{if image.feedback,
            do: t(@lang, "Reviewed", "Nagesien"),
            else: t(@lang, "Pending review", "Wag op nasien")}</span>
          <strong>{image.lesson} · {image.title}</strong>
          <label class="learn-field">
            {t(@lang, "Feedback for ", "Terugvoer vir ")}{learner_label(@person)}
            <textarea
              name="feedback"
              required
              maxlength="1000"
              {LearningValidation.field_attrs(@error, @error_context, "manage-feedback", "feedback", {@attempt["id"], image.id})}
            >{image.feedback}</textarea>
          </label>
          <div>
            <button class="learn-secondary">{if image.feedback,
              do: t(@lang, "Update feedback", "Werk terugvoer by"),
              else: t(@lang, "Save feedback", "Stoor terugvoer")}</button>
          </div>
        </div>
      </form>
    </section>
    """
  end
end
