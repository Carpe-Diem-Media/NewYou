defmodule NewYouWeb.LearningAssessment do
  @moduledoc "Course quiz settings, question index and certificate designer."
  use NewYouWeb, :html

  alias NewYou.Learning.{Assessment, Course, Progress}
  alias NewYouWeb.LearningPlayer
  import NewYou.Learning.Text, only: [course_label: 2, t: 3]

  def panel(assigns) do
    assigns = assign(assigns, :course, Assessment.selected(assigns.data, assigns.ui))

    ~H"""
    <section class="learn-stack">
      <p :if={!@course} class="learn-card">
        {t(@lang, "Create a course in the studio first.", "Skep eers ’n kursus in die ateljee.")}
      </p>
      <%= if @course do %>
        <form class="learn-stack" id="assessment-course" phx-change="assessment-course">
          <label class="learn-field">
            {t(@lang, "Course", "Kursus")}
            <select name="course_id">
              <option
                :for={course <- @data["courses"]}
                value={course["id"]}
                selected={course["id"] == @course["id"]}
              >
                {course_label(@lang, course)}
              </option>
            </select>
          </label>
          <p class="learn-muted">
            {t(
              @lang,
              "Changes apply to future editions only.",
              "Veranderinge geld net vir toekomstige uitgawes."
            )}
          </p>
        </form>
        <div id={"assessment-#{@course["id"]}"} class="learn-stack">
          <.quizzes
            :if={@section == "quizzes"}
            course={@course}
            lang={@lang}
            query={@ui["quiz_search"] || ""}
          />
          <.awards
            :if={@section == "awards"}
            course={Map.merge(@course, @ui["award_preview"] || %{})}
            lang={@lang}
          />
        </div>
      <% end %>
    </section>
    """
  end

  defp quizzes(assigns) do
    query = String.downcase(String.trim(assigns.query))

    questions =
      for lesson <- Course.lessons(assigns.course),
          block <- Progress.blocks(lesson),
          block["type"] == "quiz",
          Enum.any?(
            [lesson["title"], block["title"], block["body"]],
            &String.contains?(String.downcase(&1), query)
          ),
          do: {lesson, block}

    assigns = assign(assigns, :questions, questions)

    ~H"""
    <form id="assessment-quiz" class="learn-card learn-stack" phx-submit="assessment-quiz">
      <input type="hidden" name="course_id" value={@course["id"]} />
      <label class="learn-field">
        {t(@lang, "Pass mark per lesson (%)", "Slaagpunt per les (%)")}
        <input
          type="number"
          required
          name="pass_percent"
          min="1"
          max="100"
          value={@course["pass_percent"]}
        />
      </label>
      <p>
        {t(
          @lang,
          "Learners must answer every question. They can retry until they pass.",
          "Leerders moet elke vraag beantwoord. Hulle kan weer probeer totdat hulle slaag."
        )}
      </p>
      <div><button class="learn-btn">{t(@lang, "Save pass mark", "Stoor slaagpunt")}</button></div>
    </form>
    <form id="assessment-search" phx-change="assessment-search" phx-submit="assessment-search">
      <label class="learn-field">
        {t(@lang, "Search questions or lessons", "Soek vrae of lesse")}
        <input type="search" name="query" value={@query} maxlength="200" phx-debounce="200" />
      </label>
    </form>
    <div class="learn-section-title">
      <h2 aria-live="polite">{t(@lang, "Questions", "Vrae")} ({length(@questions)})</h2>
      <button class="learn-secondary" phx-click="edit" phx-value-id={@course["id"]}>{t(
        @lang,
        "Open course editor",
        "Maak kursusredigeerder oop"
      )}</button>
    </div>
    <p :if={@questions == []} class="learn-muted">
      {if String.trim(@query) == "",
        do:
          t(
            @lang,
            "Add a quiz block to a lesson in the editor.",
            "Voeg ’n vasvrablok by ’n les in die redigeerder."
          ),
        else: t(@lang, "No matching questions.", "Geen ooreenstemmende vrae nie.")}
    </p>
    <article :for={{lesson, question} <- @questions} class="learn-card learn-section-title">
      <div>
        <p class="learn-kicker">{lesson["title"]}</p>
        <h3>{question["title"]}</h3>
        <p>{question["body"]}</p>
      </div>
      <button
        class="learn-secondary"
        phx-click="edit"
        phx-value-id={@course["id"]}
        phx-value-item={question["id"]}
      >{t(@lang, "Edit question", "Redigeer vraag")}</button>
    </article>
    """
  end

  defp awards(assigns) do
    assigns = assign(assigns, :award, assigns.course["award"])

    ~H"""
    <div class="learn-award-layout">
      <form
        id="assessment-award"
        class="learn-card learn-stack"
        phx-change="assessment-preview"
        phx-submit="assessment-award"
      >
        <input type="hidden" name="course_id" value={@course["id"]} />
        <label class="learn-row">
          <input type="hidden" name="certificate" value="false" />
          <input type="checkbox" name="certificate" value="true" checked={@course["certificate"]} />
          {t(@lang, "Award a completion certificate", "Ken ’n voltooiingsertifikaat toe")}
        </label>
        <label class="learn-field">
          {t(@lang, "Certificate title", "Sertifikaattitel")}
          <input
            name="title"
            maxlength="100"
            value={@award["title"]}
            placeholder={t(@lang, "Certificate of completion", "Sertifikaat van voltooiing")}
          />
        </label>
        <label class="learn-field">
          {t(@lang, "Issuer", "Uitreiker")}
          <input name="issuer" maxlength="100" value={@award["issuer"]} placeholder="NewYou" />
        </label>
        <label class="learn-field">
          {t(@lang, "Message", "Boodskap")}
          <textarea name="message" maxlength="300">{@award["message"]}</textarea>
        </label>
        <label class="learn-field">
          {t(@lang, "Template", "Sjabloon")}
          <select name="template">
            <option value="classic" selected={@award["template"] == "classic"}>
              {t(@lang, "Classic", "Klassiek")}
            </option>
            <option value="modern" selected={@award["template"] == "modern"}>
              {t(@lang, "Modern", "Modern")}
            </option>
          </select>
        </label>
        <button class="learn-btn">{t(@lang, "Save certificate", "Stoor sertifikaat")}</button>
      </form>
      <div class="learn-stack">
        <h2>{t(@lang, "Preview", "Voorskou")}</h2>
        <LearningPlayer.diploma
          lang={@lang}
          course={@course}
          name={t(@lang, "Learner name", "Leerder se naam")}
          completed={nil}
          edition={nil}
          reference={t(@lang, "Preview", "Voorskou")}
        />
      </div>
    </div>
    """
  end
end
