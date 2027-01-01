defmodule NewYouWeb.LearningJourney do
  @moduledoc "Learner dashboard and edition path."
  use NewYouWeb, :html

  alias NewYou.Learning.Progress
  import NewYou.Learning.Text, only: [t: 3, edition_label: 2]

  attr(:courses, :list, required: true)
  attr(:person, :map, required: true)
  attr(:today, Date, required: true)
  attr(:lang, :string, required: true)

  def home(assigns) do
    assigns =
      assign(
        assigns,
        :active,
        Enum.find(assigns.courses, & &1.next) || List.first(assigns.courses)
      )

    ~H"""
    <div class="journey-home">
      <div class="journey-greeting">
        <p class="journey-eyebrow">
          {t(@lang, "YOUR LEARNING SPACE", "JOU LEERRUIMTE")} ·
          <time datetime={Date.to_iso8601(@today)}>{Date.to_iso8601(@today)}</time>
        </p>
        <h1>{t(@lang, "Welcome back", "Welkom terug")}, {first_name(@person)}.</h1>
        <p>{t(@lang, "A little progress adds up.", "Klein treë bring jou verder.")}</p>
      </div>
      <%= if @active do %>
        <div class="journey-dashboard">
          <section class="journey-feature" aria-labelledby="journey-next-title">
            <div class="journey-feature-copy">
              <p class="journey-eyebrow">{t(@lang, "YOUR NEXT STEP", "JOU VOLGENDE TREE")}</p>
              <h2 id="journey-next-title">
                {if @active.next, do: @active.next["title"], else: @active.course["title"]}
              </h2>
              <p>{edition_label(@lang, @active.edition)}</p>
              <p :if={@active.next} class="journey-day">{day_label(@lang, @active, @today)}</p>
              <div class="journey-actions">
                <button
                  id="learn-resume"
                  class="learn-btn"
                  phx-click="start"
                  phx-value-edition={@active.edition["id"]}
                  disabled={!@active.can_open}
                >{action_label(@lang, @active)} <span aria-hidden="true">→</span></button>
                <button
                  class="journey-text-button"
                  phx-click="path"
                  phx-value-edition={@active.edition["id"]}
                >{t(@lang, "Explore course path", "Verken kursuspad")}
                <span aria-hidden="true">↗</span></button>
              </div>
            </div>
            <img
              :if={@active.course["cover"] not in [nil, ""]}
              class="journey-feature-art"
              alt=""
              src={@active.course["cover"]}
            />
          </section>
          <section class="journey-progress" aria-labelledby="journey-progress-title">
            <p class="journey-eyebrow">{t(@lang, "YOUR PROGRESS", "JOU VORDERING")}</p>
            <h2 id="journey-progress-title">{@active.course["title"]}</h2>
            <strong class="journey-percent">{@active.pct}%</strong>
            <progress
              class="learn-progress"
              max="100"
              value={@active.pct}
              aria-label={t(@lang, "Course progress", "Kursusvordering")}
            ></progress>
            <p>
              {length(@active.attempt["done"])} / {length(@active.lessons)} {t(
                @lang,
                "lessons complete",
                "lesse voltooi"
              )}
            </p>
            <button class="learn-link" phx-click="navigate" phx-value-screen="progress">{t(
              @lang,
              "View progress",
              "Sien vordering"
            )} →</button>
          </section>
        </div>
        <div class="journey-heading">
          <div>
            <p class="journey-eyebrow">{t(@lang, "KEEP GOING", "HOU AAN")}</p><h2>
              {t(@lang, "Your learning path", "Jou leerpad")}
            </h2>
          </div>
          <button class="learn-link" phx-click="navigate" phx-value-screen="library">{t(
            @lang,
            "All courses",
            "Alle kursusse"
          )} →</button>
        </div>
        <.trail journey={@active} lessons={window(@active, @today)} today={@today} lang={@lang} />
        <button class="journey-path-link" phx-click="path" phx-value-edition={@active.edition["id"]}>{t(
          @lang,
          "See the full course path",
          "Sien die volledige kursuspad"
        )} →</button>
      <% else %>
        <div class="journey-empty">
          <p>
            {t(
              @lang,
              "No editions assigned yet. Choose a learner or add an edition in Manage.",
              "Geen uitgawes toegeken nie. Kies ’n leerder of voeg ’n uitgawe in Bestuur by."
            )}
          </p><button class="learn-link" phx-click="navigate" phx-value-screen="manage">{t(
            @lang,
            "Go to Manage",
            "Gaan na Bestuur"
          )} →</button>
        </div>
      <% end %>
    </div>
    """
  end

  attr(:journey, :map, required: true)
  attr(:today, Date, required: true)
  attr(:lang, :string, required: true)

  def path(assigns) do
    ~H"""
    <div class="journey-path">
      <button class="learn-link journey-back" phx-click="navigate" phx-value-screen="home">← {t(
        @lang,
        "Today",
        "Vandag"
      )}</button>
      <header class="journey-path-header">
        <div>
          <p class="journey-eyebrow">{edition_label(@lang, @journey.edition)}</p><h1>
            {@journey.course["title"]}
          </h1><p>{@journey.course["summary"]}</p><p class="journey-day">
            {day_label(@lang, @journey, @today)}
          </p>
        </div>
        <div class="journey-path-progress">
          <strong>{@journey.pct}%</strong><span>{t(@lang, "complete", "voltooi")}</span><progress
            class="learn-progress"
            max="100"
            value={@journey.pct}
            aria-label={t(@lang, "Course progress", "Kursusvordering")}
          ></progress>
        </div>
      </header>
      <div class="journey-path-layout">
        <section class="journey-outline" aria-labelledby="journey-outline-title">
          <p class="journey-eyebrow">{t(@lang, "THE WHOLE JOURNEY", "DIE HELE REIS")}</p><h2 id="journey-outline-title">
            {t(@lang, "Course outline", "Kursusinhoud")}
          </h2>
          <section
            :for={{module, index} <- Enum.with_index(@journey.course["modules"], 1)}
            class="journey-module"
          >
            <h3><span>{String.pad_leading(to_string(index), 2, "0")}</span> {module["title"]}</h3>
            <.trail journey={@journey} lessons={module["lessons"]} today={@today} lang={@lang} />
          </section>
        </section>
        <aside class="journey-calendar" aria-labelledby="journey-calendar-title">
          <p class="journey-eyebrow">{t(@lang, "PLAN YOUR LEARNING", "BEPLAN JOU LEER")}</p><h2 id="journey-calendar-title">
            {t(@lang, "Course calendar", "Kursuskalender")}
          </h2>
          <p>
            {t(
              @lang,
              "Release dates and lessons at a glance.",
              "Vrystellingsdatums en lesse in 'n oogopslag."
            )}
          </p>
          <ol class="journey-calendar-list">
            <li :for={lesson <- @journey.lessons}>
              <% date = release_date(@journey, lesson) %>
              <% state = Progress.status(@journey.edition, @journey.attempt, lesson, @today) %>
              <time
                :if={date}
                datetime={Date.to_iso8601(date)}
              >{Date.to_iso8601(date)}</time>
              <span :if={!date}>{t(@lang, "Self-paced", "Eie tempo")}</span>
              <strong>{lesson["title"]}</strong><small>{state_label(
                @lang,
                state,
                @journey,
                lesson,
                @today
              )}</small>
            </li>
          </ol>
        </aside>
      </div>
    </div>
    """
  end

  attr(:journey, :map, required: true)
  attr(:lessons, :list, required: true)
  attr(:today, Date, required: true)
  attr(:lang, :string, required: true)

  def trail(assigns) do
    ~H"""
    <ol class="learn-trail">
      <li :for={lesson <- @lessons}>
        <% state = Progress.status(@journey.edition, @journey.attempt, lesson, @today) %>
        <button
          class="learn-stop"
          data-active={to_string(@journey.next == lesson)}
          disabled={state not in [:done, :available]}
          phx-click="open"
          phx-value-edition={@journey.edition["id"]}
          phx-value-lesson={lesson["id"]}
        >
          <span class="learn-step" data-done={to_string(state == :done)}>{if state == :done,
            do: "✓",
            else: lesson_number(@journey, lesson)}</span>
          <span class="learn-stop-title"><small>{t(@lang, "Lesson", "Les")} {lesson_number(
            @journey,
            lesson
          )}</small><strong>{lesson["title"]}</strong></span>
          <span class="learn-pill">{state_label(@lang, state, @journey, lesson, @today)}</span>
          <.icon
            name={if state in [:available, :done], do: "hero-chevron-right", else: "hero-lock-closed"}
            class="size-5"
          />
        </button>
      </li>
    </ol>
    """
  end

  defp window(%{course: %{"mode" => mode}} = journey, today)
       when mode in ~w(scheduled relative hybrid) do
    lessons = Enum.sort_by(journey.lessons, & &1["day"])
    day = Date.diff(today, start_date(journey)) + 1

    # Prefer the saved or catch-up step. Between releases, keep the last
    # released lesson alongside the next opening, even with several per day.
    first =
      if journey.next do
        Enum.find_index(lessons, &(&1["id"] == journey.next["id"]))
      else
        (Enum.find_index(lessons, &(&1["day"] > day)) || length(lessons)) - 1
      end

    Enum.slice(lessons, max(0, min(first, length(lessons) - 3)), 3)
  end

  defp window(journey, _today) do
    count = length(journey.lessons)
    index = if journey.next, do: lesson_number(journey, journey.next) - 1, else: count
    Enum.slice(journey.lessons, max(0, min(index - 1, count - 3)), 3)
  end

  defp first_name(person), do: person["name"] |> String.split() |> List.first()

  defp lesson_number(journey, lesson),
    do: Enum.find_index(journey.lessons, &(&1["id"] == lesson["id"])) + 1

  defp start_date(journey), do: Progress.access_start(journey.edition, journey.attempt)

  defp release_date(journey, lesson) do
    if journey.course["mode"] in ["scheduled", "relative", "hybrid"],
      do: Date.add(start_date(journey), lesson["day"] - 1)
  end

  defp day_label(lang, journey, today) do
    if journey.course["mode"] in ["scheduled", "relative", "hybrid"] do
      day = Date.diff(today, start_date(journey)) + 1

      if day > 0,
        do: "#{t(lang, "Day", "Dag")} #{day}",
        else: "#{t(lang, "Starts", "Begin")} #{Date.to_iso8601(start_date(journey))}"
    else
      t(lang, "Learn at your own pace", "Leer teen jou eie tempo")
    end
  end

  def action_label(lang, j) do
    cond do
      not j.can_open -> t(lang, "Unavailable", "Nie beskikbaar nie")
      !j.next -> t(lang, "Review lessons", "Hersien lesse")
      j.attempt["current"] -> t(lang, "Continue learning", "Leer verder")
      true -> t(lang, "Start course", "Begin kursus")
    end
  end

  defp state_label(lang, :done, _, _, _), do: t(lang, "Completed", "Voltooi")
  defp state_label(lang, :expired, _, _, _), do: t(lang, "Access ended", "Toegang beëindig")

  defp state_label(lang, :prerequisite, _, _, _),
    do: t(lang, "Finish previous lessons", "Voltooi vorige lesse")

  defp state_label(lang, :future, j, lesson, _) do
    date = release_date(j, lesson) || start_date(j)
    "#{t(lang, "Opens", "Open")} #{Date.to_iso8601(date)}"
  end

  defp state_label(lang, :available, j, lesson, today) do
    date = release_date(j, lesson)

    if date && Date.compare(date, today) == :lt,
      do: t(lang, "Catch up", "Haal in"),
      else: t(lang, "Available", "Beskikbaar")
  end
end
