defmodule NewYouWeb.LearningSchedule do
  use NewYouWeb, :html
  alias NewYou.Learning.Schedule
  import NewYou.Learning.Text, only: [t: 3]

  def panel(assigns) do
    assigns =
      assign(assigns,
        issues: Schedule.issues(assigns.course),
        ready: Schedule.ready?(assigns.course)
      )

    ~H"""
    <div id="learning-schedule" class="learn-stack schedule">
      <header class="studio-bar">
        <div>
          <button class="studio-link" phx-click="edit" phx-value-id={@course["id"]}>
            ← {t(@lang, "Back to editor", "Terug na redigeerder")}
          </button>
          <h2 class="studio-title">{t(@lang, "Schedule & review", "Skedule en hersiening")}</h2>
          <p>{@course["title"]}</p>
        </div>
        <div class="learn-row">
          <button class="learn-secondary" phx-click="preview">{t(@lang, "Preview", "Voorskou")}</button>
          <button class="learn-btn" phx-click="publish">{t(@lang, "Publish", "Publiseer")}</button>
        </div>
      </header>
      <div class="schedule-grid">
        <div class="learn-stack">
          <section class="learn-card learn-stack" aria-labelledby="schedule-bulk-title">
            <div>
              <h2 id="schedule-bulk-title">
                {t(@lang, "Schedule all lessons", "Skeduleer alle lesse")}
              </h2>
              <p>
                {t(
                  @lang,
                  "Set release days in course order. Saving replaces the draft lesson days below.",
                  "Stel vrystellingsdae in kursusvolgorde. Stoor vervang die konsep se lesdae hieronder."
                )}
              </p>
            </div>
            <form phx-submit="schedule-bulk" class="schedule-bulk">
              <label class="learn-field">
                {t(@lang, "Start day", "Begindag")}
                <input type="number" name="start" min="1" value="1" required />
              </label>
              <label class="learn-field">
                {t(@lang, "Days between lessons", "Dae tussen lesse")}
                <input type="number" name="interval" min="0" value="1" required />
              </label>
              <button class="learn-btn" type="submit">{t(
                @lang,
                "Save draft schedule",
                "Stoor konsepskedule"
              )}</button>
            </form>
            <p class="learn-muted">
              {t(
                @lang,
                "Day 1 is the first day. An interval of 0 releases lessons together. Release days apply to scheduled, from enrolment and hybrid access.",
                "Dag 1 is die eerste dag. 'n Interval van 0 stel lesse saam vry. Vrystellingsdae geld vir geskeduleerde, vanaf inskrywing- en hibriede toegang."
              )}
            </p>
          </section>
          <section class="learn-card" aria-labelledby="schedule-outline-title">
            <h2 id="schedule-outline-title">{t(@lang, "Release outline", "Vrystellingsraamwerk")}</h2>
            <p class="learn-muted">
              {t(
                @lang,
                "Adjust and save each lesson's release day.",
                "Pas elke les se vrystellingsdag aan en stoor dit."
              )}
            </p>
            <details :for={mod <- @course["modules"]} class="schedule-module" open>
              <summary>{mod["title"]} <span>({length(mod["lessons"])})</span></summary>
              <div :for={lesson <- mod["lessons"]} class="schedule-lesson">
                <button
                  class="studio-link schedule-lesson-title"
                  phx-click="edit"
                  phx-value-id={@course["id"]}
                  phx-value-item={lesson["id"]}
                >{lesson["title"]}</button>
                <form phx-submit="schedule-day" class="schedule-day">
                  <input type="hidden" name="item_id" value={lesson["id"]} />
                  <label for={"schedule-day-" <> lesson["id"]}>{t(
                    @lang,
                    "Release day",
                    "Vrystellingsdag"
                  )}</label>
                  <input
                    id={"schedule-day-" <> lesson["id"]}
                    type="number"
                    name="day"
                    min="1"
                    value={lesson["day"]}
                    required
                  />
                  <button class="learn-secondary" type="submit">{t(@lang, "Save", "Stoor")}</button>
                </form>
              </div>
            </details>
          </section>
        </div>
        <aside class="learn-card schedule-review" aria-labelledby="schedule-review-title">
          <h2 id="schedule-review-title">{t(@lang, "Review draft", "Hersien konsep")}</h2>
          <p :if={@ready}>
            {t(@lang, "Ready for an edition review.", "Gereed vir 'n uitgawehersiening.")}
          </p>
          <p :if={!@ready}>
            {t(
              @lang,
              "Complete these items before publishing. Edition access days are checked when publishing.",
              "Voltooi hierdie items voor publikasie. Die uitgawe se toegangsdae word tydens publikasie nagegaan."
            )}
          </p>
          <ul :if={@issues != []} class="schedule-issues">
            <li :for={issue <- @issues}>
              <button
                class="studio-link"
                phx-click="edit"
                phx-value-id={@course["id"]}
                phx-value-item={issue.id}
              >{issue_label(@lang, issue.kind)}<span :if={issue.context && issue.context != ""}>: {issue.context}</span></button>
            </li>
          </ul>
          <p :if={!@ready && @issues == []}>
            {t(
              @lang,
              "Check the course settings and content in the editor.",
              "Gaan die kursusinstellings en inhoud in die redigeerder na."
            )}
          </p>
        </aside>
      </div>
    </div>
    """
  end

  defp issue_label(lang, :course_title),
    do: t(lang, "Add a course title", "Voeg 'n kursustitel by")

  defp issue_label(lang, :cover), do: t(lang, "Add a cover image", "Voeg 'n voorbladbeeld by")

  defp issue_label(lang, :module_title),
    do: t(lang, "Add a module title", "Voeg 'n moduletitel by")

  defp issue_label(lang, :lesson_title), do: t(lang, "Add a lesson title", "Voeg 'n lestitel by")

  defp issue_label(lang, :topic_title),
    do: t(lang, "Add a topic title", "Voeg 'n onderwerptitel by")

  defp issue_label(lang, :quiz_feedback),
    do: t(lang, "Add quiz feedback", "Voeg vasvraterugvoer by")

  defp issue_label(lang, :submission_title),
    do: t(lang, "Add an image submission title", "Voeg 'n titel vir die beeldindiening by")

  defp issue_label(lang, :release_day),
    do: t(lang, "Release day exceeds course duration", "Vrystellingsdag oorskry kursusduur")

  defp issue_label(lang, :activity),
    do:
      t(lang, "Complete activity content or settings", "Voltooi aktiwiteitinhoud of -instellings")
end
