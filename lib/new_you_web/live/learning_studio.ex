defmodule NewYouWeb.LearningStudio do
  use NewYouWeb, :html
  alias NewYou.Learning.{Course, Editor}
  alias NewYouWeb.LearningValidation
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
    "choice" => {"Single choice", "Enkelkeuse"},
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

  @errors %{
    invalid: {"Check the fields and try again.", "Gaan die velde na en probeer weer."},
    unavailable:
      {"This item is no longer available.", "Hierdie item is nie meer beskikbaar nie."},
    title: {"Enter a title.", "Voer ’n titel in."},
    last_item:
      {"Keep at least one item in each section.", "Hou minstens een item in elke afdeling."},
    course: {"Check the duration and cover URL.", "Gaan die duur en voorbladbeeld se URL na."},
    day: {"Enter a release day starting at 1.", "Voer ’n vrystellingsdag van 1 of meer in."},
    form:
      {"Enter instructions and at least one form field.",
       "Voer instruksies en minstens een vormveld in."},
    choice:
      {"Enter a prompt and at least two choices.", "Voer ’n opdrag en minstens twee keuses in."},
    quiz:
      {"Enter a question, at least two choices, a matching answer number and feedback.",
       "Voer ’n vraag, minstens twee keuses, die nommer van die regte antwoord en terugvoer in."},
    media:
      {"Provide accessible text and a valid media URL.",
       "Verskaf toeganklike teks en ’n geldige media-URL."},
    content: {"Enter content for this block.", "Voer inhoud vir hierdie blok in."}
  }

  def error_message(lang, reason) do
    {en, af} = Map.fetch!(@errors, reason)
    t(lang, en, af)
  end

  # Preserve raw input (including invalid values) until the author saves or discards it.
  defp form_values(item, nil) when is_map_key(item, "options") do
    %{item | "options" => Enum.join(item["options"], "\n"), "answer" => item["answer"] + 1}
  end

  defp form_values(item, nil), do: item

  defp form_values(item, params) do
    params
    |> Map.put("type", item["type"])
    |> Map.put("certificate", params["certificate"] == "true")
  end

  def editor(assigns) do
    {item, kind, topic} = Editor.selection(assigns.course, assigns.ui)
    drafts = Editor.drafts(assigns.course, Map.get(assigns, :courses, []))

    assigns =
      assign(assign_new(assigns, :error_context, fn -> nil end),
        item: item,
        kind: kind,
        topic: topic,
        drafts: drafts,
        questions: Editor.questions(drafts),
        form_id: "studio-form-#{item["id"]}-#{assigns.ui["reset"] || 0}",
        fields: form_values(item, assigns.ui["pending"])
      )

    ~H"""
    <div class="studio learn-stack" id="learn-editor">
      <%!-- Keep the implicit Enter action as Save, before the two header submitters. --%>
      <button type="submit" form={@form_id} hidden>{t(@lang, "Save changes", "Stoor wysigings")}</button>
      <header class="studio-bar">
        <div>
          <button class="studio-link" phx-click="navigate" phx-value-screen="studio">← {t(
            @lang,
            "Creator Studio",
            "Skepperstudio"
          )}</button>
          <span class="learn-muted">{NewYou.Learning.Text.draft_label(@lang, @course)}</span>
          <h2 class="studio-title">{@course["title"]}</h2>
        </div>
        <div class="learn-row">
          <button class="learn-secondary" phx-click="schedule">{t(
            @lang,
            "Schedule & review",
            "Skedule en hersiening"
          )}</button>
          <button
            class="learn-secondary"
            type="submit"
            form={@form_id}
            name="intent"
            value="preview"
            formnovalidate
          >
            {t(@lang, "Preview", "Voorskou")}
          </button>
          <button
            class="learn-btn"
            type="submit"
            form={@form_id}
            name="intent"
            value="publish"
            formnovalidate
          >
            {t(@lang, "Publish", "Publiseer")}
          </button>
        </div>
      </header>
      <div class="studio-grid">
        <nav
          id="learning-outline"
          phx-hook="LearningOutline"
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
          <section :for={mod <- @course["modules"]} id={"studio-module-#{mod["id"]}"}>
            <.row
              item={mod}
              items={@course["modules"]}
              selected={@item}
              lang={@lang}
              kind="modules"
              parent={@course}
              destinations={[]}
            />
            <details
              class="studio-section"
              open={mod == hd(@course["modules"]) || selected_module?(mod, @item, @topic)}
            >
              <summary>{t(@lang, "Lessons", "Lesse")} ({length(mod["lessons"])})</summary>
              <div
                :for={lesson <- mod["lessons"]}
                class="studio-indent"
                id={"studio-lesson-#{lesson["id"]}"}
              >
                <.row
                  item={lesson}
                  items={mod["lessons"]}
                  selected={@item}
                  lang={@lang}
                  kind="lessons"
                  parent={mod}
                  destinations={
                    if @item == lesson, do: List.delete(@course["modules"], mod), else: []
                  }
                />
                <details class="studio-section" open={@topic in lesson["topics"]}>
                  <summary>{t(@lang, "Topics", "Onderwerpe")} ({length(lesson["topics"])})</summary>
                  <.row
                    :for={topic <- lesson["topics"]}
                    item={topic}
                    items={lesson["topics"]}
                    selected={@item}
                    lang={@lang}
                    kind="topics"
                    parent={lesson}
                    destinations={
                      if @item == topic, do: List.delete(Course.lessons(@course), lesson), else: []
                    }
                  />
                  <.add parent={lesson} text={t(@lang, "Topic", "Onderwerp")} />
                </details>
              </div>
              <.add parent={mod} text={t(@lang, "Lesson", "Les")} />
            </details>
          </section>
          <.add parent={@course} text={t(@lang, "Module", "Module")} />
        </nav>
        <div class="learn-stack">
          <div class="learn-card learn-stack">
            <p class="learn-kicker">{label(@lang, @item["type"] || @kind)}</p>
            <span
              :if={@ui["saved"] && !@ui["pending"] && !@error}
              id="studio-saved"
              class="learn-muted"
              role="status"
            >
              {t(@lang, "Draft saved", "Konsep gestoor")}
            </span>
            <span :if={@ui["pending"] && !@error} class="learn-muted" role="status">
              {t(@lang, "Saving changes…", "Stoor tans wysigings…")}
            </span>
            <form
              id={@form_id}
              phx-change="editor-input"
              phx-submit="editor-save"
              class="learn-stack"
              {LearningValidation.form_attrs(@error, @error_context, "editor-save")}
            >
              <input type="hidden" name="item_id" value={@item["id"]} />
              <input type="hidden" name="editor_generation" value={@ui["reset"] || 0} />
              <label class="learn-field">{t(@lang, "Title", "Titel")}<input
                required
                name="title"
                {LearningValidation.field_attrs(@error, @error_context, "editor-save", "title")}
                value={@fields["title"]}
              /></label>
              <%= case @kind do %>
                <% "course" -> %>
                  <label class="learn-field">{t(@lang, "Summary", "Opsomming")}<textarea
                    name="summary"
                    rows="3"
                  >{@fields["summary"]}</textarea></label>
                  <label class="learn-field">{t(@lang, "Cover image URL", "Voorbladbeeld se URL")}<input
                    required
                    name="cover"
                    list="studio-cover-options"
                    {LearningValidation.field_attrs(@error, @error_context, "editor-save", "cover")}
                    value={@fields["cover"]}
                  /></label>
                  <datalist id="studio-cover-options">
                    <option :for={url <- Editor.media_urls(@drafts, "image")} value={url} />
                  </datalist>
                  <p class="learn-muted">
                    {t(
                      @lang,
                      "Choose a suggested URL or enter your own.",
                      "Kies ’n voorgestelde URL of voer jou eie in."
                    )}
                  </p>
                  <.choice
                    lang={@lang}
                    name="mode"
                    text={t(@lang, "Lesson access", "Lestoegang")}
                    values={~w(free linear scheduled relative hybrid)}
                    item={@fields}
                  />
                  <label class="learn-field">{t(@lang, "Duration in days", "Duur in dae")}<input
                    required
                    type="text"
                    inputmode="numeric"
                    pattern="[0-9]+"
                    name="duration"
                    {LearningValidation.field_attrs(@error, @error_context, "editor-save", "duration")}
                    value={@fields["duration"]}
                  /></label>
                  <label><input
                    type="checkbox"
                    value="true"
                    name="certificate"
                    checked={@fields["certificate"]}
                  /> {t(@lang, "Award a completion certificate", "Ken ’n voltooiingsertifikaat toe")}</label>
                <% "lessons" -> %>
                  <.choice
                    lang={@lang}
                    name="layout"
                    text={t(@lang, "Lesson layout", "Lesuitleg")}
                    values={~w(reading video exercise)}
                    item={@fields}
                  />
                  <label class="learn-field">{t(@lang, "Release day", "Vrystellingsdag")}<input
                    required
                    type="text"
                    inputmode="numeric"
                    pattern="[0-9]+"
                    name="day"
                    {LearningValidation.field_attrs(@error, @error_context, "editor-save", "day")}
                    value={@fields["day"]}
                  /></label>
                <% "blocks" -> %>
                  <.block_fields
                    item={@fields}
                    drafts={@drafts}
                    lang={@lang}
                    error={@error}
                    error_context={@error_context}
                  />
                <% _ -> %>
              <% end %>
              <div class="studio-bar">
                <button
                  type="submit"
                  class="learn-btn"
                  phx-disable-with={t(@lang, "Saving…", "Stoor tans…")}
                >{t(@lang, "Save changes", "Stoor wysigings")}</button>
                <button
                  :if={@ui["pending"]}
                  type="button"
                  class="studio-link"
                  phx-click="editor-discard"
                >
                  {t(@lang, "Discard changes", "Verwerp wysigings")}
                </button>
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
              kind="blocks"
              parent={@topic}
              destinations={[]}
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
          <details :if={@topic} class="studio-reuse">
            <summary>{t(@lang, "Reuse a quiz question", "Hergebruik ’n vasvravraag")}</summary>
            <p :if={@questions == []} class="learn-muted">
              {t(
                @lang,
                "No quiz questions in drafts yet.",
                "Daar is nog geen vasvravrae in konsepte nie."
              )}
            </p>
            <div :for={{source, question} <- @questions} class="studio-reuse-item">
              <span>{source["title"]} · {if question["title"] == "",
                do: question["body"],
                else: question["title"]}</span>
              <button
                type="button"
                class="studio-link"
                phx-click="reuse-question"
                phx-value-topic_id={@topic["id"]}
                phx-value-source_course_id={source["id"]}
                phx-value-source_block_id={question["id"]}
              >{t(@lang, "Copy", "Kopieer")}</button>
            </div>
          </details>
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

  defp selected_module?(mod, item, topic) do
    mod == item or Enum.any?(mod["lessons"], &(&1 == item or topic in &1["topics"]))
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
    <div
      class="studio-row"
      id={"studio-row-" <> @item["id"]}
      data-outline-kind={@kind}
      data-outline-id={@item["id"]}
      data-outline-parent={@parent["id"]}
      data-outline-position={Enum.find_index(@items, &(&1["id"] == @item["id"]))}
    >
      <span
        :if={@kind != "blocks"}
        class="studio-drag"
        data-outline-handle
        aria-hidden="true"
        title={t(@lang, "Drag to reorder", "Sleep om te herrangskik")}
      >⋮⋮</span>
      <button
        class="studio-select"
        aria-current={@item["id"] == @selected["id"] && "true"}
        phx-click="editor-select"
        phx-value-id={@item["id"]}
      >
        <small :if={@item["type"]}>{label(@lang, @item["type"])}</small>
        {@title}
      </button>
      <div :if={@item == @selected} class="studio-order">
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
        <button
          phx-click="editor-duplicate"
          phx-value-id={@item["id"]}
          aria-label={t(@lang, "Duplicate: ", "Dupliseer: ") <> @title}
        ><.icon name="hero-document-duplicate" class="size-4" /></button>
      </div>
      <form
        :if={@destinations != [] && length(@items) > 1}
        class="studio-move"
        phx-submit="editor-move"
      >
        <input type="hidden" name="item_id" value={@item["id"]} />
        <input type="hidden" name="position" value="end" />
        <label class="sr-only" for={"destination-" <> @item["id"]}>{t(@lang, "Move to", "Skuif na")} {@title}</label>
        <select id={"destination-" <> @item["id"]} name="target_id">
          <option :for={destination <- @destinations} value={destination["id"]}>
            {destination["title"]}
          </option>
        </select>
        <button type="submit">{t(@lang, "Move to", "Skuif na")}</button>
      </form>
    </div>
    """
  end

  defp block_fields(assigns) do
    ~H"""
    <label :if={@item["type"] in ~w(image video audio download)} class="learn-field">
      {t(@lang, "Media URL (HTTPS or /images/guide/)", "Media-URL (HTTPS of /images/guide/)")}
      <input
        required
        name="url"
        list="studio-media-options"
        value={@item["url"]}
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "url")}
      />
      <datalist id="studio-media-options">
        <option :for={url <- Editor.media_urls(@drafts, @item["type"])} value={url} />
      </datalist>
      <small>{t(
        @lang,
        "Choose a suggested URL or enter your own.",
        "Kies ’n voorgestelde URL of voer jou eie in."
      )}</small>
    </label>
    <label class="learn-field">
      {body_label(@lang, @item["type"])}
      <textarea
        required
        name="body"
        rows="5"
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "body")}
      >{@item["body"]}</textarea>
    </label>
    <label :if={@item["type"] == "form"} class="learn-field">
      {t(@lang, "Required field labels, one per line", "Vereiste veldname, een per reël")}
      <textarea
        name="options"
        required
        rows="4"
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "options")}
      >{@item["options"]}</textarea>
    </label>
    <div :if={@item["type"] in ~w(quiz choice)} class="learn-stack">
      <label class="learn-field">{t(@lang, "Choices, one per line", "Keuses, een per reël")}<textarea
        required
        name="options"
        rows="4"
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "options")}
      >{@item["options"]}</textarea></label>
    </div>
    <div :if={@item["type"] == "quiz"} class="learn-stack">
      <label class="learn-field">{t(@lang, "Correct choice number", "Nommer van die regte keuse")}<input
        required
        type="text"
        inputmode="numeric"
        pattern="[0-9]+"
        name="answer"
        value={@item["answer"]}
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "answer")}
      /></label>
      <label class="learn-field">{t(@lang, "Feedback", "Terugvoer")}<textarea
        required
        name="feedback"
        {LearningValidation.field_attrs(@error, @error_context, "editor-save", "feedback")}
      >{@item["feedback"]}</textarea></label>
    </div>
    """
  end

  defp body_label(lang, "image"), do: t(lang, "Alternative text", "Alternatiewe teks")

  defp body_label(lang, type) when type in ~w(video audio),
    do: t(lang, "Transcript", "Transkripsie")

  defp body_label(lang, "table"),
    do:
      t(lang, "One row per line, separate columns with |", "Een ry per reël, skei kolomme met |")

  defp body_label(lang, "choice"), do: t(lang, "Prompt", "Opdrag")
  defp body_label(lang, "quiz"), do: t(lang, "Question", "Vraag")
  defp body_label(lang, _), do: t(lang, "Content", "Inhoud")
end
