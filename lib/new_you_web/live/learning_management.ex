defmodule NewYouWeb.LearningManagement do
  @moduledoc false
  use NewYouWeb, :html
  alias NewYou.Learning.{Management, Progress}
  alias NewYouWeb.LearningValidation
  import NewYou.Learning.Text, only: [t: 3, learner_label: 1]

  def manage(assigns) do
    course = Enum.find(assigns.data["courses"], &(&1["id"] == assigns.ui["publish"]))

    assigns =
      assigns
      |> assign(:draft, course)
      |> assign_new(:error_context, fn -> nil end)

    ~H"""
    <div class="learn-stack learn-management" id="learning-management">
      <header>
        <p class="learn-kicker">{t(@lang, "Administration", "Administrasie")}</p>
        <h1>{t(@lang, "Editions and learners", "Uitgawes en leerders")}</h1>
      </header>
      <p :if={@error} id="learning-error" class="learn-error" role="alert">{@error}</p>
      <.publication
        :if={@draft}
        draft={@draft}
        people={@data["people"]}
        person={@person}
        today={@today}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
      <form
        :if={!@draft && @data["courses"] != []}
        class="learn-card learn-row"
        phx-submit="manage-publish"
        {LearningValidation.form_attrs(@error, @error_context, "manage-publish")}
      >
        <label class="learn-field">
          {t(@lang, "Course draft", "Kursuskonsep")}
          <select name="id">
            <option :for={course <- @data["courses"]} value={course["id"]}>{course["title"]}</option>
          </select>
        </label>
        <button class="learn-btn">{t(@lang, "New edition", "Nuwe uitgawe")}</button>
      </form>
      <.roster
        people={@data["people"]}
        preview={@ui["preview"]}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
      <h2>{t(@lang, "Progress and submissions", "Vordering en indienings")}</h2>
      <p :if={@data["editions"] == []} class="learn-muted">
        {t(
          @lang,
          "Publish an edition to see learner progress here.",
          "Publiseer ’n uitgawe om leerders se vordering hier te sien."
        )}
      </p>
      <.report
        :for={edition <- @data["editions"]}
        edition={edition}
        data={@data}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
    </div>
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
      id={"manage-create-#{@draft["id"]}"}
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
            value={@draft["title"]}
            {LearningValidation.field_attrs(@error, @error_context, "manage-create", "name")}
          />
        </label>
        <label class="learn-field">
          {t(@lang, "Start date", "Begindatum")}
          <input
            type="date"
            name="start"
            value={Date.to_iso8601(@today)}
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
            value="0"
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
              checked={person["id"] == @person["id"]}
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

    attempts =
      for a <- assigns.data["attempts"],
          a["edition_id"] == edition["id"],
          a["person_id"] in edition["members"],
          into: %{},
          do: {a["person_id"], a}

    assigns =
      assign(assigns,
        available: Enum.reject(assigns.data["people"], &(&1["id"] in edition["members"])),
        attempts: attempts,
        completed: Enum.count(attempts, fn {_, a} -> a["completed"] != nil end)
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
        <span class="learn-pill">{length(@edition["members"])} {t(@lang, "enrolled", "ingeskryf")}</span>
        <span class="learn-pill">{Enum.count(@attempts, fn {_, a} -> a["current"] != nil end)} {t(
          @lang,
          "started",
          "begin"
        )}</span>
        <span class="learn-pill">{@completed} {t(@lang, "completed", "voltooi")}</span>
      </div>
      <details :if={@available != []}>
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
      <.member
        :for={person <- @data["people"]}
        :if={person["id"] in @edition["members"]}
        person={person}
        attempt={@attempts[person["id"]]}
        edition={@edition}
        lang={@lang}
        error={@error}
        error_context={@error_context}
      />
    </article>
    """
  end

  defp member(assigns) do
    attempt = assigns.attempt

    assigns =
      assign(assigns,
        percent: if(attempt, do: Progress.percent(assigns.edition, attempt), else: 0),
        images: if(attempt, do: Management.submissions(assigns.edition, attempt), else: [])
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
