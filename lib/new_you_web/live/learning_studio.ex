defmodule NewYouWeb.LearningStudio do
  use NewYouWeb, :html
  alias NewYou.Learning.Editor
  import NewYou.Learning.Text, only: [t: 3]

  @labels %{
    "course" => {"Course settings", "Kursusinstellings"},
    "modules" => {"Module", "Module"},
    "lessons" => {"Lesson", "Les"},
    "topics" => {"Topic", "Onderwerp"},
    "text" => {"Text", "Teks"},
    "image" => {"Image", "Beeld"},
    "video" => {"Video", "Video"},
    "audio" => {"Audio", "Klank"},
    "table" => {"Table", "Tabel"},
    "quiz" => {"Quiz", "Vasvra"},
    "form" => {"Form", "Vorm"},
    "reflection" => {"Reflection", "Besinning"},
    "action" => {"Action", "Aksie"},
    "submission" => {"Submission", "Indiening"},
    "download" => {"Download", "Aflaai"},
    "reading" => {"Reading", "Lees"},
    "exercise" => {"Exercise", "Oefening"},
    "free" => {"Open access", "Oop toegang"},
    "linear" => {"In order", "In volgorde"},
    "scheduled" => {"Scheduled", "Geskeduleer"},
    "relative" => {"From enrolment", "Vanaf inskrywing"},
    "hybrid" => {"Hybrid", "Hibried"}
  }
  defp label(lang, key) do
    {en, af} = Map.fetch!(@labels, key)
    t(lang, en, af)
  end

  def editor(assigns) do
    {item, kind, topic} = Editor.selection(assigns.course, assigns.ui)
    assigns = assign(assigns, item: item, kind: kind, topic: topic)

    ~H"""
    <div class="studio learn-stack" id="learn-editor">
      <header class="studio-bar">
        <div>
          <button class="studio-link" phx-click="navigate" phx-value-screen="studio">← {t(
            @lang,
            "Creator Studio",
            "Skepperstudio"
          )}</button>
          <h1>{@course["title"]}</h1>
        </div>
        <div class="learn-row">
          <button class="learn-secondary" phx-click="preview">{t(@lang, "Preview", "Voorskou")}</button>
          <button class="learn-btn" phx-click="publish">{t(@lang, "Publish", "Publiseer")}</button>
        </div>
      </header>
      <div class="studio-grid">
        <nav
          class="learn-card studio-outline"
          aria-label={t(@lang, "Course outline", "Kursusraamwerk")}
        >
          <h2>{t(@lang, "Course outline", "Kursusraamwerk")}</h2>
          <button
            class="studio-select"
            phx-click="editor-select"
            phx-value-id={@course["id"]}
            aria-current={@kind == "course" && "true"}
          >
            <.icon name="hero-cog-6-tooth" class="size-5" /> {label(@lang, "course")}
          </button>
          <section :for={mod <- @course["modules"]}>
            <.row item={mod} items={@course["modules"]} selected={@item} lang={@lang} />
            <div class="studio-indent">
              <div :for={lesson <- mod["lessons"]}>
                <.row item={lesson} items={mod["lessons"]} selected={@item} lang={@lang} />
                <div class="studio-indent">
                  <.row
                    :for={topic <- lesson["topics"]}
                    item={topic}
                    items={lesson["topics"]}
                    selected={@item}
                    lang={@lang}
                  />
                  <.add parent={lesson} text={t(@lang, "Topic", "Onderwerp")} />
                </div>
              </div>
              <.add parent={mod} text={t(@lang, "Lesson", "Les")} />
            </div>
          </section>
          <.add parent={@course} text={t(@lang, "Module", "Module")} />
        </nav>
        <div class="learn-stack">
          <div class="learn-card learn-stack">
            <p class="learn-kicker">{label(@lang, @item["type"] || @kind)}</p>
            <form id={"studio-form-" <> @item["id"]} phx-submit="editor-save" class="learn-stack">
              <input type="hidden" name="item_id" value={@item["id"]} />
              <label class="learn-field">{t(@lang, "Title", "Titel")}<input
                required
                name="title"
                value={@item["title"]}
              /></label>
              <%= case @kind do %>
                <% "course" -> %>
                  <label class="learn-field">{t(@lang, "Summary", "Opsomming")}<textarea
                    name="summary"
                    rows="3"
                  >{@item["summary"]}</textarea></label>
                  <label class="learn-field">{t(@lang, "Cover image URL", "Voorbladbeeld se URL")}<input
                    required
                    name="cover"
                    value={@item["cover"]}
                  /></label>
                  <.choice
                    lang={@lang}
                    name="mode"
                    text={t(@lang, "Lesson access", "Lestoegang")}
                    values={~w(free linear scheduled relative hybrid)}
                    item={@item}
                  />
                  <label class="learn-field">{t(@lang, "Duration in days", "Duur in dae")}<input
                    required
                    type="number"
                    min="0"
                    name="duration"
                    value={@item["duration"]}
                  /></label>
                  <label><input
                    type="checkbox"
                    value="true"
                    name="certificate"
                    checked={@item["certificate"]}
                  /> {t(@lang, "Award a completion certificate", "Ken ’n voltooiingsertifikaat toe")}</label>
                <% "lessons" -> %>
                  <.choice
                    lang={@lang}
                    name="layout"
                    text={t(@lang, "Lesson layout", "Lesuitleg")}
                    values={~w(reading video exercise)}
                    item={@item}
                  />
                  <label class="learn-field">{t(@lang, "Release day", "Vrystellingsdag")}<input
                    required
                    type="number"
                    name="day"
                    min="1"
                    value={@item["day"]}
                  /></label>
                <% "blocks" -> %>
                  <.block_fields item={@item} lang={@lang} />
                <% _ -> %>
              <% end %>
              <div class="studio-bar">
                <button
                  type="submit"
                  class="learn-btn"
                  phx-disable-with={t(@lang, "Saving…", "Stoor tans…")}
                >{t(@lang, "Save changes", "Stoor wysigings")}</button>
                <button
                  :if={@kind != "course"}
                  type="button"
                  class="studio-link"
                  phx-click="editor-remove"
                  phx-value-id={@item["id"]}
                  data-confirm={
                    t(
                      @lang,
                      "Remove this item and all its contents?",
                      "Verwyder hierdie item en al sy inhoud?"
                    )
                  }
                >{t(@lang, "Remove", "Verwyder")}</button>
              </div>
            </form>
          </div>
          <section :if={@topic} class="learn-card">
            <h2>{@topic["title"]}</h2>
            <p :if={@topic["blocks"] == []} class="learn-muted">
              {t(
                @lang,
                "Choose a component to start this topic.",
                "Kies ’n komponent om hierdie onderwerp te begin."
              )}
            </p>
            <.row
              :for={block <- @topic["blocks"]}
              item={block}
              items={@topic["blocks"]}
              selected={@item}
              lang={@lang}
            />
          </section>
        </div>
        <aside class="learn-card learn-stack">
          <h2>{t(@lang, "Components", "Komponente")}</h2>
          <p class="learn-muted">
            {if @topic,
              do: t(@lang, "Add to ", "Voeg by ") <> @topic["title"],
              else:
                t(
                  @lang,
                  "Select a lesson or topic to add content.",
                  "Kies ’n les of onderwerp om inhoud by te voeg."
                )}
          </p>
          <div class="studio-library">
            <button
              :for={type <- Editor.types()}
              disabled={!@topic}
              phx-click="editor-add"
              phx-value-id={@topic && @topic["id"]}
              phx-value-type={type}
            >
              <span aria-hidden="true">+</span> {label(@lang, type)}
            </button>
          </div>
        </aside>
      </div>
    </div>
    """
  end

  defp add(assigns) do
    ~H"""
    <button class="studio-link" phx-click="editor-add" phx-value-id={@parent["id"]}>+ {@text}</button>
    """
  end

  defp choice(assigns) do
    ~H"""
    <label class="learn-field">
      {@text}
      <select name={@name}>
        <option :for={value <- @values} selected={@item[@name] == value} value={value}>
          {label(@lang, value)}
        </option>
      </select>
    </label>
    """
  end

  defp row(assigns) do
    assigns =
      assign(
        assigns,
        :title,
        if(assigns.item["title"] == "",
          do: t(assigns.lang, "Untitled", "Naamloos"),
          else: assigns.item["title"]
        )
      )

    ~H"""
    <div class="studio-row" id={"studio-row-" <> @item["id"]}>
      <button
        class="studio-select"
        aria-current={@item["id"] == @selected["id"] && "true"}
        phx-click="editor-select"
        phx-value-id={@item["id"]}
      >
        <small :if={@item["type"]}>{label(@lang, @item["type"])}</small>
        {@title}
      </button>
      <button
        disabled={hd(@items) == @item}
        phx-click="editor-up"
        phx-value-id={@item["id"]}
        aria-label={t(@lang,"Move up: ","Skuif op: ") <> @title}
      >↑</button>
      <button
        disabled={List.last(@items) == @item}
        phx-click="editor-down"
        phx-value-id={@item["id"]}
        aria-label={t(@lang,"Move down: ","Skuif af: ") <> @title}
      >↓</button>
    </div>
    """
  end

  defp block_fields(assigns) do
    ~H"""
    <label :if={@item["type"] in ~w(image video audio download)} class="learn-field">
      {t(@lang, "Media URL (HTTPS or /images/guide/)", "Media-URL (HTTPS of /images/guide/)")}
      <input required name="url" value={@item["url"]} />
    </label>
    <label class="learn-field">
      {body_label(@lang, @item["type"])}
      <textarea required name="body" rows="5">{@item["body"]}</textarea>
    </label>
    <label :if={@item["type"] == "form"} class="learn-field">
      {t(@lang, "Required field labels, one per line", "Vereiste veldname, een per reël")}
      <textarea name="options" required rows="4">{Enum.join(@item["options"],"\n")}</textarea>
    </label>
    <div :if={@item["type"] == "quiz"} class="learn-stack">
      <label class="learn-field">{t(@lang, "Choices, one per line", "Keuses, een per reël")}<textarea
        required
        name="options"
        rows="4"
      >{Enum.join(@item["options"],"\n")}</textarea></label>
      <label class="learn-field">{t(@lang, "Correct choice number", "Nommer van die regte keuse")}<input
        required
        type="number"
        min="1"
        name="answer"
        value={@item["answer"] + 1}
      /></label>
      <label class="learn-field">{t(@lang, "Feedback", "Terugvoer")}<textarea required name="feedback">{@item["feedback"]}</textarea></label>
    </div>
    """
  end

  defp body_label(lang, "image"), do: t(lang, "Alternative text", "Alternatiewe teks")

  defp body_label(lang, type) when type in ~w(video audio),
    do: t(lang, "Transcript", "Transkripsie")

  defp body_label(lang, "table"),
    do:
      t(lang, "One row per line, separate columns with |", "Een ry per reël, skei kolomme met |")

  defp body_label(lang, "quiz"), do: t(lang, "Question", "Vraag")
  defp body_label(lang, _), do: t(lang, "Content", "Inhoud")
end
