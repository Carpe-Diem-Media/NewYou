defmodule NewYouWeb.LearningOverview do
  @moduledoc false
  use NewYouWeb, :html

  alias NewYou.Learning.{Course, Management}
  alias NewYouWeb.Dashboard
  import NewYou.Learning.Text, only: [t: 3]

  @components [
    {"text", "Text", "Teks", "hero-document-text"},
    {"image", "Image", "Beeld", "hero-photo"},
    {"video", "Video", "Video", "hero-video-camera"},
    {"audio", "Audio", "Klank", "hero-speaker-wave"},
    {"table", "Table", "Tabel", "hero-table-cells"},
    {"quiz", "Quiz", "Vasvra", "hero-question-mark-circle"},
    {"choice", "Single choice", "Enkelkeuse", "hero-list-bullet"},
    {"form", "Form", "Vorm", "hero-clipboard-document-list"},
    {"reflection", "Reflection", "Besinning", "hero-chat-bubble-left-right"},
    {"action", "Action", "Aksie", "hero-check-circle"},
    {"submission", "Submission", "Indiening", "hero-arrow-up-tray"},
    {"download", "Download", "Aflaai", "hero-arrow-down-tray"},
    {"layout-reading", "Reading layout", "Leesuitleg", "hero-book-open"},
    {"layout-exercise", "Exercise layout", "Oefeninguitleg", "hero-pencil-square"},
    {"layout-video", "Video layout", "Videouitleg", "hero-play-circle"}
  ]

  def overview(assigns) do
    data = assigns.data
    editions = data["editions"]
    attempts = data["attempts"]

    completed = Enum.sum(Enum.map(editions, &edition_completed(&1, attempts)))

    enrolments = Enum.sum(Enum.map(editions, &length(&1["members"])))

    pending =
      Enum.reduce(editions, 0, fn edition, total ->
        total +
          Enum.count(
            for(
              attempt <- attempts,
              submission <- Management.submissions(edition, attempt),
              do: submission
            ),
            &is_nil(&1.feedback)
          )
      end)

    assigns = assign(assigns, completed: completed, enrolments: enrolments, pending: pending)

    ~H"""
    <div id="learning-overview" class="learning-overview learn-stack">
      <section class="lo-intro">
        <div>
          <p class="learn-kicker">{t(@lang, "Learning administration", "Leeradministrasie")}</p>
          <h2>{t(@lang, "Your learning workspace", "Jou leerwerkruimte")}</h2>
          <p>
            {t(
              @lang,
              "Create courses and keep track of learning in one place.",
              "Skep kursusse en volg leer op een plek."
            )}
          </p>
        </div>
        <div class="lo-actions">
          <button class="learn-btn" phx-click="new-course">+ {t(@lang, "New course", "Nuwe kursus")}</button>
          <button class="learn-secondary" phx-click="challenge">{t(
            @lang,
            "Create 50-day template",
            "Skep 50-dae-sjabloon"
          )}</button>
        </div>
      </section>
      <Dashboard.metrics items={[
        {t(@lang, "Courses", "Kursusse"), length(@data["courses"]),
         t(@lang, "Course drafts", "Kursuskonsepte")},
        {t(@lang, "Editions", "Uitgawes"), length(@data["editions"]),
         t(@lang, "Published editions", "Gepubliseerde uitgawes")},
        {t(@lang, "Enrolments", "Inskrywings"), @enrolments,
         t(@lang, "Across editions", "Oor uitgawes heen")},
        {t(@lang, "Completed", "Voltooi"), @completed,
         t(@lang, "Of %{count} enrolments", "Van %{count} inskrywings")
         |> String.replace("%{count}", to_string(@enrolments))}
      ]} />
      <div class="lo-columns">
        <section class="lo-panel">
          <div class="lo-heading">
            <div>
              <p class="learn-kicker">{t(@lang, "Course library", "Kursusbiblioteek")}</p><h2>
                {t(@lang, "Recent courses", "Onlangse kursusse")}
              </h2>
            </div><button class="lo-link" phx-click="navigate" phx-value-screen="studio">{t(
              @lang,
              "View all",
              "Bekyk almal"
            )} →</button>
          </div>
          <p :if={@data["courses"] == []} class="learn-muted">
            {t(
              @lang,
              "No courses yet. Create a course to get started.",
              "Nog geen kursusse nie. Skep 'n kursus om te begin."
            )}
          </p>
          <div class="lo-courses">
            <button
              :for={course <- Enum.take(@data["courses"], 4)}
              class="lo-course"
              phx-click="edit"
              phx-value-id={course["id"]}
            >
              <img src={course["cover"]} alt="" loading="lazy" />
              <span><strong>{course["title"]}</strong><small>{length(Course.lessons(course))} {t(
                @lang,
                "lessons",
                "lesse"
              )} · {NewYou.Learning.Text.draft_label(@lang, course)} · {t(
                @lang,
                "Edit course",
                "Wysig kursus"
              )}</small></span>
              <span aria-hidden="true">↗</span>
            </button>
          </div>
        </section>
        <section class="lo-panel">
          <p class="learn-kicker">{t(@lang, "Keep moving", "Volgende stappe")}</p>
          <h2>{t(@lang, "Learning activity", "Leeraktiwiteit")}</h2>
          <div class="lo-activity">
            <strong>{@completed} / {@enrolments}</strong><span>{t(
              @lang,
              "enrolments completed",
              "inskrywings voltooi"
            )}</span><progress
              class="learn-progress"
              value={@completed}
              max={max(@enrolments, 1)}
              aria-label={t(@lang, "Edition completion", "Uitgawevoltooiing")}
            ></progress><button class="lo-link" phx-click="navigate" phx-value-screen="reports">{t(
              @lang,
              "View reports",
              "Bekyk verslae"
            )} →</button>
          </div>
          <div :for={edition <- Enum.take(@data["editions"], 3)} class="lo-edition">
            <span>{edition["name"]}</span>
            <strong>{edition_completed(edition, @data["attempts"])} / {length(edition["members"])}</strong>
          </div>
          <div class="lo-review">
            <div>
              <strong>{@pending}</strong><span>{t(
                @lang,
                "submissions awaiting feedback",
                "indienings wat op terugvoer wag"
              )}</span>
            </div><button class="learn-secondary" phx-click="navigate" phx-value-screen="submissions">{t(
              @lang,
              "Review submissions",
              "Hersien indienings"
            )}</button>
          </div>
        </section>
      </div>
      <section class="lo-panel">
        <div class="lo-heading">
          <div>
            <p class="learn-kicker">{t(@lang, "Workspace", "Werkruimte")}</p><h2>
              {t(@lang, "Manage learning", "Bestuur leer")}
            </h2>
          </div>
        </div>
        <div class="lo-shortcuts">
          <button
            :for={
              {screen, en, af} <- [
                {"editions", "Editions", "Uitgawes"},
                {"enrolments", "Enrolments", "Inskrywings"},
                {"quizzes", "Quizzes", "Vasvrae"},
                {"awards", "Awards", "Toekennings"},
                {"catalog", "Component library", "Komponentbiblioteek"}
              ]
            }
            phx-click="navigate"
            phx-value-screen={screen}
          >{t(@lang, en, af)} <span aria-hidden="true">↗</span></button>
        </div>
      </section>
    </div>
    """
  end

  defp edition_completed(edition, attempts) do
    attempts
    |> Enum.filter(
      &(&1["edition_id"] == edition["id"] and &1["person_id"] in edition["members"] and
          not is_nil(&1["completed"]))
    )
    |> Enum.map(& &1["person_id"])
    |> Enum.uniq()
    |> length()
  end

  def catalog(assigns) do
    selected =
      Enum.find(@components, fn {id, _, _, _} -> id == assigns.ui["component"] end) ||
        hd(@components)

    assigns = assign(assigns, selected: selected, components: @components)

    ~H"""
    <div id="learning-catalog" class="learning-overview learn-stack">
      <div class="lo-catalog-intro">
        <p class="learn-kicker">{t(@lang, "Build a lesson", "Bou 'n les")}</p><h2>
          {t(@lang, "Component library", "Komponentbiblioteek")}
        </h2><p>
          {t(
            @lang,
            "Choose a component to see an example, then start a course with it.",
            "Kies 'n komponent om 'n voorbeeld te sien en begin dan 'n kursus daarmee."
          )}
        </p>
      </div>
      <div class="lo-catalog-grid">
        <section
          aria-label={t(@lang, "Available components", "Beskikbare komponente")}
          class="lo-component-list"
        >
          <button
            :for={{id, en, af, icon} <- @components}
            class="lo-component"
            phx-click="catalog-select"
            phx-value-type={id}
            aria-pressed={to_string(elem(@selected, 0) == id)}
          >
            <.icon name={icon} class="size-5" /><span>{t(@lang, en, af)}</span><span aria-hidden="true">→</span>
          </button>
        </section>
        <section class="lo-panel lo-preview" aria-live="polite">
          <p class="learn-kicker">{t(@lang, "Example preview", "Voorbeeldvoorskou")}</p>
          <h2>{component_name(@selected, @lang)}</h2>
          <.example type={elem(@selected, 0)} lang={@lang} />
          <button class="learn-btn" phx-click="component-course" phx-value-type={elem(@selected, 0)}>{t(
            @lang,
            "Start a course with this",
            "Begin 'n kursus hiermee"
          )} →</button>
        </section>
      </div>
    </div>
    """
  end

  defp component_name({_, en, af, _}, lang), do: t(lang, en, af)

  defp example(assigns) do
    ~H"""
    <div class="lo-example">
      <%= case @type do %>
        <% "image" -> %>
          <img
            src="/images/guide/meadow.jpg"
            alt={t(@lang, "A path through a meadow", "'n Paadjie deur 'n wei")}
          />
        <% type when type in ["video", "layout-video"] -> %>
          <div class="lo-media">
            <span aria-hidden="true">▶</span><strong>{t(
              @lang,
              "A moment to observe",
              "'n Oomblik om waar te neem"
            )}</strong>
          </div>
        <% "audio" -> %>
          <div class="lo-media">
            <span aria-hidden="true">♫</span><strong>{t(
              @lang,
              "Listen and notice",
              "Luister en let op"
            )}</strong>
          </div>
        <% "table" -> %>
          <table>
            <thead>
              <tr>
                <th>{t(@lang, "Notice", "Let op")}</th><th>
                  {t(@lang, "Next step", "Volgende stap")}
                </th>
              </tr>
            </thead><tbody>
              <tr>
                <td>{t(@lang, "A detail", "'n Detail")}</td><td>
                  {t(@lang, "Write it down", "Skryf dit neer")}
                </td>
              </tr>
            </tbody>
          </table>
        <% "quiz" -> %>
          <strong>{t(@lang, "What did you notice today?", "Wat het jy vandag opgemerk?")}</strong><p>
            ○ {t(@lang, "A colour", "'n Kleur")}
          </p><p>○ {t(@lang, "A sound", "'n Klank")}</p>
        <% "choice" -> %>
          <strong>{t(@lang, "Choose one reminder", "Kies een herinnering")}</strong>
          <p>○ {t(@lang, "A note", "'n Nota")}</p>
          <p>○ {t(@lang, "An alarm", "'n Wekker")}</p>
        <% "form" -> %>
          <strong>{t(@lang, "Your plan", "Jou plan")}</strong><p>
            {t(@lang, "What would you like to try?", "Wat wil jy probeer?")}
          </p><div class="lo-example-line"></div>
        <% "reflection" -> %>
          <strong>{t(@lang, "Take a moment to reflect", "Neem 'n oomblik om te besin")}</strong><p>
            {t(@lang, "What would you like to remember?", "Wat wil jy onthou?")}
          </p><div class="lo-example-line"></div>
        <% "action" -> %>
          <strong>{t(@lang, "Try one small action", "Probeer een klein aksie")}</strong><p>
            {t(
              @lang,
              "Choose an ordinary task you can finish today.",
              "Kies 'n gewone taak wat jy vandag kan voltooi."
            )}
          </p>
        <% "submission" -> %>
          <strong>{t(@lang, "Share an image", "Deel 'n beeld")}</strong><p>
            {t(
              @lang,
              "Choose an image to submit for feedback.",
              "Kies 'n beeld om vir terugvoer in te dien."
            )}
          </p><div class="lo-example-line">↑ {t(@lang, "Choose image", "Kies beeld")}</div>
        <% "download" -> %>
          <strong>{t(@lang, "Lesson worksheet", "Leswerkkaart")}</strong><p>
            ↓ {t(@lang, "Download the worksheet", "Laai die werkkaart af")}
          </p>
        <% "layout-exercise" -> %>
          <strong>{t(@lang, "Practice: a small action", "Oefening: 'n klein aksie")}</strong><p>
            {t(
              @lang,
              "Choose one task and note what helped you begin.",
              "Kies een taak en skryf neer wat jou gehelp het om te begin."
            )}
          </p><div class="lo-example-line"></div>
        <% _ -> %>
          <strong>{t(@lang, "Notice one detail", "Let op een detail")}</strong><p>
            {t(
              @lang,
              "Take a moment to notice a colour or shape around you. Write down what you see.",
              "Neem 'n oomblik om 'n kleur of vorm rondom jou raak te sien. Skryf neer wat jy sien."
            )}
          </p>
      <% end %>
    </div>
    """
  end
end
