defmodule NewYouWeb.LearningPlayer do
  @moduledoc "Read-only presentation of a learning attempt and its certificate."
  use NewYouWeb, :html

  alias NewYou.Learning.{Course, Progress, Study, Text}
  alias NewYouWeb.LearningStudy
  alias NewYouWeb.LearningValidation

  def player(assigns) do
    assigns = assign_new(assigns, :error_context, fn -> nil end)
    course = assigns.edition["course"]
    submissions = submission_blocks(assigns.lesson)
    incorrect = assigns.ui["incorrect"] || []

    required_error =
      not is_nil(assigns.error) and
        match?(%{event: "complete", fields: ["required"]}, assigns.error_context)

    numbers =
      course
      |> Course.lessons()
      |> Enum.with_index(1)
      |> Map.new(fn {lesson, n} -> {lesson["id"], n} end)

    assigns =
      assigns
      |> assign(:course, course)
      |> assign(
        :score,
        Progress.score(course, assigns.lesson, assigns.attempt["responses"] || %{})
      )
      |> assign(:numbers, numbers)
      |> assign(:scheduled, course["mode"] in ["scheduled", "relative", "hybrid"])
      |> assign(:responses, assigns.attempt["responses"] || %{})
      |> assign(:submissions, submissions)
      |> assign(:incorrect, incorrect)
      |> assign(:required_error, required_error)
      |> assign(
        :missing_submission,
        required_error and Enum.any?(submissions, &(&1["id"] in incorrect))
      )

    ~H"""
    <div class="learn-player">
      <aside class="learn-card learn-player-path" aria-label={t(@lang, "Course path", "Kursuspad")}>
        <p class="learn-kicker">{t(@lang, "Your learning path", "Jou leerpad")}</p>
        <h2>{@course["title"]}</h2>
        <div :if={!@preview} class="learn-player-progress">
          <span>{Progress.percent(@edition, @attempt)}% {t(@lang, "complete", "voltooi")}</span>
          <progress
            class="learn-progress"
            value={Progress.percent(@edition, @attempt)}
            max="100"
            aria-label={t(@lang, "Course progress", "Kursusvordering")}
          ></progress>
        </div>
        <nav aria-label={t(@lang, "Lessons", "Lesse")}>
          <div :for={module <- @course["modules"]} class="learn-path-module">
            <h3 :if={module["title"] != @course["title"]}>{module["title"]}</h3>
            <ol class="learn-path-list">
              <li :for={lesson <- module["lessons"]}>
                <% status =
                  if @preview,
                    do: :available,
                    else: Progress.status(@edition, @attempt, lesson, @today) %>
                <button
                  type="button"
                  class="learn-path-step"
                  phx-click={if @preview, do: "preview-lesson", else: "open"}
                  phx-value-edition={@edition["id"]}
                  phx-value-lesson={lesson["id"]}
                  disabled={status in [:future, :prerequisite, :expired]}
                  aria-current={if lesson["id"] == @lesson["id"], do: "step"}
                >
                  <span class="learn-path-number">{@numbers[lesson["id"]]}</span>
                  <span>
                    <strong>{lesson["title"]}</strong>
                    <small :if={@scheduled}>{t(@lang, "Release day", "Vrystellingsdag")} {lesson[
                      "day"
                    ]}</small>
                    <small :if={status in [:future, :prerequisite, :expired]}>{lock_reason(
                      @lang,
                      status
                    )}</small>
                    <small :if={status == :done}>✓ {t(@lang, "Completed", "Voltooi")}</small>
                  </span>
                </button>
              </li>
            </ol>
          </div>
        </nav>
      </aside>
      <section class="learn-player-main" data-layout={@lesson["layout"]}>
        <div class="learn-player-top">
          <button
            type="button"
            class="learn-secondary"
            phx-click={if @preview, do: "edit", else: "navigate"}
            phx-value-id={@course["id"]}
            phx-value-screen="library"
          >← {t(@lang, "Back", "Terug")}</button>
          <span :if={@preview} class="learn-pill">{t(@lang, "Creator preview", "Skeppervoorskou")}</span>
          <button
            :if={!@preview}
            type="button"
            class="learn-secondary"
            phx-click="bookmark"
            phx-value-lesson={@lesson["id"]}
          >
            {if @lesson["id"] in (@attempt["bookmarks"] || []),
              do: t(@lang, "Remove bookmark", "Verwyder boekmerk"),
              else: t(@lang, "Bookmark lesson", "Boekmerk les")}
          </button>
        </div>
        <header class="learn-player-heading">
          <p class="learn-kicker">
            {t(@lang, "Lesson", "Les")} {@numbers[@lesson["id"]]}
            <span :if={@scheduled}> · {t(@lang, "Release day", "Vrystellingsdag")} {@lesson["day"]}</span>
          </p>
          <h1>{@lesson["title"]}</h1>
          <p :if={@lesson["layout"] == "exercise"} class="learn-muted">
            {t(
              @lang,
              "Take your time and practise at your own pace.",
              "Neem jou tyd en oefen teen jou eie pas."
            )}
          </p>
        </header>
        <div :if={@score.total > 0} class="learn-card learn-row" role="status">
          <strong>{t(@lang, "Quiz score", "Vasvrapunt")} · {@score.correct}/{@score.total} ({@score.percent}%)</strong>
          <span>{t(@lang, "Pass mark", "Slaagpunt")} · {@score.threshold}%</span>
          <span :if={@score.passed?} class="learn-pill">{t(@lang, "Passed", "Geslaag")}</span>
          <span :if={!@score.passed? && @incorrect != []}>{t(
            @lang,
            "Review your answers and try again.",
            "Gaan jou antwoorde na en probeer weer."
          )}</span>
        </div>
        <p :if={@error} id="learning-error" class="learn-error" role="alert">{@error}</p>
        <form
          id={"learn-responses-#{@lesson["id"]}"}
          phx-change={if !@preview, do: "respond"}
          phx-submit={if !@preview, do: "complete"}
          class="learn-stack"
          {LearningValidation.form_attrs(@error, @error_context, ~w(complete respond))}
        >
          <input type="hidden" name="lesson_id" value={@lesson["id"]} />
          <nav
            :if={length(@lesson["topics"]) > 1}
            class="learn-row"
            aria-label={t(@lang, "Topics", "Onderwerpe")}
          >
            <a :for={topic <- @lesson["topics"]} class="learn-link" href={"#topic-#{topic["id"]}"}>{topic[
              "title"
            ]}</a>
          </nav>
          <section
            :for={topic <- @lesson["topics"]}
            class="learn-card learn-topic"
            id={"topic-#{topic["id"]}"}
          >
            <h2 :if={topic["title"] not in [@lesson["title"], "Untitled topic", ""]}>
              {topic["title"]}
            </h2>
            <.block
              :for={block <- topic["blocks"]}
              block={block}
              lang={@lang}
              value={@responses[block["id"]] || ""}
              incorrect={block["id"] in @incorrect}
              required_error={@required_error}
              preview={@preview || @lesson["id"] in (@attempt["done"] || [])}
              study_enabled={!@preview}
              attempt={@attempt}
              lesson={@lesson}
            />
            <LearningStudy.topic
              :if={!@preview}
              attempt={@attempt}
              lesson={@lesson}
              topic={topic}
              lang={@lang}
            />
          </section>
        </form>
        <div :if={!@preview && @submissions != []} class="learn-card learn-upload learn-stack">
          <p>
            {t(
              @lang,
              "The reviewer can see this image. Use a sample JPEG or PNG up to 1.5 MB and 16 megapixels.",
              "Die beoordelaar kan die beeld sien. Gebruik ’n voorbeeld van hoogstens 1.5 MB en 16 megapiksels in JPEG- of PNG-formaat."
            )}
          </p>
          <form
            :if={@uploads[:submission] && @lesson["id"] not in @attempt["done"]}
            id={"learn-upload-#{@lesson["id"]}"}
            phx-change="validate-upload"
            phx-submit="attach"
            {if @missing_submission,
              do: %{"aria-describedby" => "learning-error", "aria-invalid" => "true"},
              else: LearningValidation.form_attrs(@error, @error_context, ~w(attach validate-upload))}
          >
            <label class="learn-field">
              {t(@lang, "Activity", "Aktiwiteit")}
              <select name="block_id" aria-describedby={@missing_submission && "learning-error"}>
                <option
                  :for={b <- @submissions}
                  value={b["id"]}
                  selected={b["id"] == @ui["submission"]}
                >
                  {b["title"]}
                </option>
              </select>
            </label>
            <label for={@uploads.submission.ref}>{t(@lang, "Choose an image", "Kies 'n beeld")}</label>
            <.live_file_input
              upload={@uploads.submission}
              {if @missing_submission,
                do: %{"aria-describedby" => "learning-error"},
                else: LearningValidation.field_attrs(@error, @error_context, ~w(attach validate-upload), "image")}
            />
            <button class="learn-secondary" type="submit">{t(@lang, "Attach image", "Heg beeld aan")}</button>
          </form>
          <div :for={block <- @submissions} :if={image_response?(@responses[block["id"]])}>
            <h3>{block["title"]}</h3>
            <img
              src={@responses[block["id"]]}
              alt={t(@lang, "Your submitted image", "Jou ingediende beeld")}
              class="learn-submitted-image"
            />
            <p :if={@attempt["feedback"][block["id"]]}>
              <strong>{t(@lang, "Feedback", "Terugvoer")}</strong> {@attempt["feedback"][block["id"]]}
            </p>
          </div>
        </div>
        <LearningStudy.notes :if={!@preview} attempt={@attempt} lesson={@lesson} lang={@lang} />
        <div :if={!@preview && @lesson["id"] not in @attempt["done"]} class="learn-player-actions">
          <button type="submit" form={"learn-responses-#{@lesson["id"]}"} class="learn-btn">{t(
            @lang,
            "Complete lesson",
            "Voltooi les"
          )}</button>
          <span class="learn-muted">{t(
            @lang,
            "Your responses are saved as you go.",
            "Jou antwoorde word gestoor terwyl jy werk."
          )}</span>
        </div>
        <div
          :if={!@preview && @attempt["completed"] && @course["certificate"]}
          class="learn-card learn-completion"
        >
          <h2>{t(@lang, "Course completed", "Kursus voltooi")}</h2>
          <button
            type="button"
            class="learn-btn"
            phx-click="certificate"
            phx-value-edition={@edition["id"]}
          >{t(@lang, "View certificate", "Bekyk sertifikaat")}</button>
        </div>
      </section>
    </div>
    """
  end

  defp block(assigns) do
    ~H"""
    <article class="learn-block" data-type={@block["type"]}>
      <h3 :if={@block["title"] != ""}>{@block["title"]}</h3>
      <p
        :if={@block["body"] != "" and @block["type"] not in ["image", "video", "table"]}
        class="learn-block-copy"
      >
        {@block["body"]}
      </p>
      <img
        :if={@block["type"] == "image" && safe_url?(@block["url"])}
        src={@block["url"]}
        alt={@block["body"]}
        class="learn-block-media"
      />
      <video
        :if={@block["type"] == "video" && safe_url?(@block["url"])}
        src={@block["url"]}
        id={if @study_enabled, do: "study-video-#{@attempt["id"]}-#{@lesson["id"]}-#{@block["id"]}"}
        phx-hook={if @study_enabled, do: "StudyPlayback"}
        data-attempt-id={@attempt["id"]}
        data-lesson-id={@lesson["id"]}
        data-block-id={@block["id"]}
        data-position={Study.position(@attempt, @lesson["id"], @block["id"])}
        controls
        class="learn-block-media"
      >{t(
        @lang,
        "Your browser cannot play this video.",
        "Jou blaaier kan nie hierdie video speel nie."
      )}</video>
      <details :if={@block["type"] == "video" && @block["body"] != ""} class="learn-transcript" open>
        <summary>{t(@lang, "Transcript", "Transkripsie")}</summary>
        <p class="learn-block-copy">{@block["body"]}</p>
      </details>
      <audio
        :if={@block["type"] == "audio" && safe_url?(@block["url"])}
        src={@block["url"]}
        id={if @study_enabled, do: "study-audio-#{@attempt["id"]}-#{@lesson["id"]}-#{@block["id"]}"}
        phx-hook={if @study_enabled, do: "StudyPlayback"}
        data-attempt-id={@attempt["id"]}
        data-lesson-id={@lesson["id"]}
        data-block-id={@block["id"]}
        data-position={Study.position(@attempt, @lesson["id"], @block["id"])}
        controls
      >{t(
        @lang,
        "Your browser cannot play this audio.",
        "Jou blaaier kan nie hierdie klank speel nie."
      )}</audio>
      <a :if={@block["type"] == "download" && safe_url?(@block["url"])} href={@block["url"]}>{t(
        @lang,
        "Open resource",
        "Maak hulpbron oop"
      )}</a>
      <div :if={@block["type"] == "table"} class="learn-table-wrap">
        <table>
          <tbody>
            <tr :for={row <- table_rows(@block["body"])}>
              <td :for={cell <- row}>{cell}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <fieldset
        :if={@block["type"] == "form"}
        disabled={@preview}
        aria-describedby={@incorrect && @required_error && "learning-error"}
        aria-invalid={@incorrect && @required_error && "true"}
      >
        <legend>
          {t(
            @lang,
            "Complete every field using fictional details.",
            "Voltooi elke veld met fiktiewe besonderhede."
          )}
        </legend>
        <label :for={{prompt, i} <- Enum.with_index(@block["options"])} class="learn-field">
          {prompt}
          <%!-- An earlier autosave can arrive after focus has moved to the next field.
                Initialise from the attempt on mount, then let the browser own the edit. --%>
          <input
            id={"answer-#{@attempt["id"]}-#{@block["id"]}-#{i}"}
            phx-update="ignore"
            type="text"
            name={"response[#{@block["id"]}][#{i}]"}
            maxlength="500"
            required
            value={if is_map(@value), do: @value[to_string(i)]}
            phx-debounce="350"
            aria-describedby={@incorrect && @required_error && "learning-error"}
            aria-invalid={@incorrect && @required_error && "true"}
            data-required-error={if @incorrect && @required_error, do: "true", else: "false"}
          />
        </label>
      </fieldset>
      <fieldset
        :if={@block["type"] in ~w(quiz choice)}
        disabled={@preview}
        class="learn-quiz"
        aria-describedby={
          if @incorrect,
            do:
              if(@block["type"] == "quiz",
                do: "learn-answer-error-#{@block["id"]}",
                else: @required_error && "learning-error"
              )
        }
        aria-invalid={@incorrect && (@block["type"] == "quiz" || @required_error) && "true"}
      >
        <legend>
          {if @block["type"] == "choice",
            do: t(@lang, "Choose one option", "Kies een opsie"),
            else: t(@lang, "Choose an answer", "Kies 'n antwoord")}
        </legend>
        <label :for={{option, index} <- Enum.with_index(@block["options"])} class="learn-choice"><input
          type="radio"
          required={@block["type"] == "choice"}
          name={"response[#{@block["id"]}]"}
          value={index}
          checked={@value == Integer.to_string(index)}
          aria-describedby={
            if @incorrect,
              do:
                if(@block["type"] == "quiz",
                  do: "learn-answer-error-#{@block["id"]}",
                  else: @required_error && "learning-error"
                )
          }
        /> {option}</label>
        <p
          :if={@incorrect && @block["type"] == "quiz"}
          id={"learn-answer-error-#{@block["id"]}"}
          class="learn-error"
          role="alert"
        >
          {if @block["feedback"] == "",
            do: t(@lang, "Try again.", "Probeer weer."),
            else: @block["feedback"]}
        </p>
      </fieldset>
      <label :if={@block["type"] == "reflection"} class="learn-field">{t(
        @lang,
        "Your private response",
        "Jou privaat antwoord"
      )}<textarea
        id={"reflection-#{@attempt["id"]}-#{@block["id"]}-#{@preview}"}
        phx-update="ignore"
        name={"response[#{@block["id"]}]"}
        maxlength="2000"
        phx-debounce="350"
        disabled={@preview}
      >{@value}</textarea></label>
      <label :if={@block["type"] == "action"} class="learn-choice"><input
        type="hidden"
        name={"response[#{@block["id"]}]"}
        value=""
        disabled={@preview}
      /><input
        type="checkbox"
        name={"response[#{@block["id"]}]"}
        value="yes"
        checked={@value == "yes"}
        disabled={@preview}
        aria-describedby={@incorrect && @required_error && "learning-error"}
        aria-invalid={@incorrect && @required_error && "true"}
      /> {t(@lang, "I have completed this action", "Ek het hierdie aksie voltooi")}</label>
    </article>
    """
  end

  def certificate(assigns) do
    ~H"""
    <div class="learn-certificate-wrap">
      <div class="learn-player-top learn-no-print">
        <button
          type="button"
          class="learn-secondary"
          phx-click="navigate"
          phx-value-screen="certificates"
        >← {t(@lang, "Back to certificates", "Terug na sertifikate")}</button>
        <button type="button" id="learn-print" class="learn-btn" onclick="window.print()">{t(
          @lang,
          "Print certificate",
          "Druk sertifikaat"
        )}</button>
      </div>
      <.diploma
        lang={@lang}
        course={@edition["course"]}
        name={@person["name"]}
        completed={@attempt["completed"]}
        edition={@edition["name"]}
        reference={@attempt["id"]}
      />
    </div>
    """
  end

  def diploma(assigns) do
    assigns = assign(assigns, :award, Course.defaults(assigns.course)["award"])

    ~H"""
    <article class="learn-certificate" data-template={@award["template"]}>
      <p class="learn-kicker">{caption(@award["issuer"], "NewYou")}</p>
      <.dynamic_tag tag_name={if @completed, do: "h1", else: "h3"} class="diploma-title">
        {caption(@award["title"], t(@lang, "Certificate of completion", "Sertifikaat van voltooiing"))}
      </.dynamic_tag>
      <p>{t(@lang, "Awarded to", "Toegeken aan")}</p>
      <p class="learn-certificate-name">{@name}</p>
      <p>{t(@lang, "For completing", "Vir die voltooiing van")}</p>
      <h2>{@course["title"]}</h2>
      <p :if={@award["message"] != ""} class="learn-block-copy">{@award["message"]}</p>
      <p :if={@completed}>{t(@lang, "Completed on", "Voltooi op")} {@completed}</p>
      <p :if={@edition} class="learn-muted">{@edition}</p>
      <p class="learn-kicker">
        {t(@lang, "Practice certificate", "Oefensertifikaat")} · {@reference}
      </p>
    </article>
    """
  end

  defp caption(text, fallback), do: if(String.trim(text) == "", do: fallback, else: text)

  defp t(lang, en, af), do: Text.t(lang, en, af)
  defp safe_url?(url), do: url != "" and Course.safe_url?(url)

  defp image_response?(value),
    do:
      is_binary(value) &&
        (String.starts_with?(value, "data:image/jpeg;base64,") ||
           String.starts_with?(value, "data:image/png;base64,"))

  defp table_rows(body),
    do: body |> String.split("\n", trim: true) |> Enum.map(&String.split(&1, "|"))

  defp submission_blocks(lesson),
    do:
      for(
        topic <- lesson["topics"],
        block <- topic["blocks"],
        block["type"] == "submission",
        do: block
      )

  defp lock_reason(lang, :future), do: t(lang, "Available later", "Later beskikbaar")

  defp lock_reason(lang, :prerequisite),
    do: t(lang, "Complete the previous lesson first", "Voltooi eers die vorige les")

  defp lock_reason(lang, :expired), do: t(lang, "Access has expired", "Toegang het verval")
end
