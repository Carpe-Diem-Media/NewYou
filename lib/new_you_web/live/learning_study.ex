defmodule NewYouWeb.LearningStudy do
  @moduledoc "Private study controls for the learner's current lesson."
  use NewYouWeb, :html

  alias NewYou.Learning.{Study, Text}

  def notes(assigns) do
    ~H"""
    <form
      id={"study-notes-#{@attempt["id"]}-#{@lesson["id"]}"}
      class="learn-card learn-study-notes"
      phx-change="study-note"
    >
      <input type="hidden" name="attempt_id" value={@attempt["id"]} />
      <input type="hidden" name="lesson_id" value={@lesson["id"]} />
      <label class="learn-field">
        {Text.t(@lang, "Private lesson notes", "Privaat lesnotas")}
        <textarea name="note" maxlength="5000" phx-debounce="350">{Study.note(@attempt, @lesson["id"])}</textarea>
      </label>
      <p class="learn-muted">
        {Text.t(@lang, "Only you can see these notes.", "Net jy kan hierdie notas sien.")}
      </p>
    </form>
    """
  end

  def topic(assigns) do
    checked = Study.topic_completed?(assigns.attempt, assigns.lesson["id"], assigns.topic["id"])

    assigns =
      assign(assigns, checked: checked, hint_id: "study-topic-hint-#{assigns.topic["id"]}")

    ~H"""
    <div class="learn-study-topic">
      <span id={@hint_id} class="learn-muted">
        {Text.t(
          @lang,
          "Optional. This mark is just for you and does not affect lesson completion.",
          "Opsioneel. Dié merk is net vir jou en beïnvloed nie jou lesvordering nie."
        )}
      </span>
      <button
        type="button"
        class="learn-secondary"
        phx-click="study-topic"
        phx-value-attempt_id={@attempt["id"]}
        phx-value-lesson_id={@lesson["id"]}
        phx-value-topic_id={@topic["id"]}
        phx-value-completed={to_string(!@checked)}
        aria-pressed={to_string(@checked)}
        aria-describedby={@hint_id}
      >
        <span aria-hidden="true">{if @checked, do: "☑", else: "☐"}</span>
        {Text.t(@lang, "Topic reviewed", "Onderwerp hersien")}
      </button>
    </div>
    """
  end
end
