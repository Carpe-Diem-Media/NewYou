defmodule NewYouWeb.AssessmentWording do
  @moduledoc """
  Wording-only draft editor. No route mounts this component. A host must own a
  single trusted, in-memory AssessmentDraft and supply its latest value for each
  edit. The revision is not a durable lock, identity check or source-version pin.

  Both language variants appear together for comparison. Questions follow
  the draft's scored order; options are displayed by stable ID for comparison,
  not as a scored or stored display order. Changes never prepare or publish.
  """
  use NewYouWeb, :html

  import NewYouWeb.Components.Design.Button, only: [secondary_button: 1]
  alias NewYou.Temperament.AssessmentDraft

  attr :id, :string, required: true
  attr :draft, :any, required: true
  attr :language, :string, values: ~w(en af), required: true
  attr :on_edit, :string, required: true
  attr :error, :atom, default: nil

  def editor(assigns) do
    %{form: form, revision: revision} = AssessmentDraft.snapshot(assigns.draft)
    assigns = assign(assigns, form: form, revision: revision)

    ~H"""
    <section id={@id} lang={@language}>
      <p :if={@error} role="alert">
        {message(@language, @error)}
      </p>
      <p :if={@form["scored"] == []} role="status">
        {word(@language, "No questions in this draft.", "Daar is geen vrae in hierdie konsep nie.")}
      </p>
      <section :for={{qid, n} <- Enum.with_index(@form["scored"], 1)} data-question={qid}>
        <h2>{word(@language, "Question", "Vraag")} {n}</h2>
        <div :for={locale <- ~w(en af)} lang={locale} data-preview={locale}>
          <h3>{word(locale, "English", "Afrikaans")}</h3>
          <p>{@form[locale][qid]["text"]}</p>
          <ul>
            <li :for={{oid, option} <- Enum.sort(@form[locale][qid]["options"])} data-option={oid}>
              {option["text"]}
            </li>
          </ul>
        </div>
        <details>
          <summary>{word(@language, "Edit wording", "Wysig bewoording")}</summary>
          <form phx-submit={@on_edit} method="post">
            <input type="hidden" name="wording[revision]" value={@revision} />
            <input type="hidden" name="wording[question]" value={qid} />
            <fieldset :for={locale <- ~w(en af)} lang={locale}>
              <legend>{word(locale, "English", "Afrikaans")}</legend>
              <.wording_field
                id={"#{@id}:#{qid}:#{locale}:question"}
                name={"wording[#{locale}][text]"}
                label={word(locale, "Question", "Vraag")}
                value={@form[locale][qid]["text"]}
              />
              <.wording_field
                :for={{oid, option} <- Enum.sort(@form[locale][qid]["options"])}
                id={"#{@id}:#{qid}:#{locale}:option:#{oid}"}
                name={"wording[#{locale}][options][#{oid}]"}
                label={"#{word(locale, "Answer option", "Antwoordopsie")} (#{oid})"}
                value={option["text"]}
              />
            </fieldset>
            <.secondary_button type="submit">
              {word(@language, "Update preview", "Werk voorskou by")}
            </.secondary_button>
          </form>
        </details>
      </section>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true

  defp wording_field(assigns) do
    ~H"""
    <div class="ds-design-field">
      <label for={@id}>{@label}</label>
      <%!-- The HTML parser discards the first newline after the opening textarea tag. --%>
      <textarea id={@id} name={@name} rows="2" class="ds-design-field-input resize-y" required>{"\n" <> @value}</textarea>
    </div>
    """
  end

  defp word("af", _, af), do: af
  defp word("en", en, _), do: en

  defp message(language, :stale_draft),
    do:
      word(
        language,
        "The draft changed. Check the current wording.",
        "Die konsep het verander. Gaan die huidige bewoording na."
      )

  defp message(language, :invalid_draft),
    do:
      word(
        language,
        "The edit was not applied. Check both languages.",
        "Die wysiging is nie toegepas nie. Gaan albei tale na."
      )

  @doc "Apply wording only to the supplied latest draft; retain it unchanged on error."
  @spec edit(AssessmentDraft.t(), term()) ::
          {:ok, AssessmentDraft.t()} | {:error, :invalid_draft | :stale_draft}
  def edit(draft, %{
        "wording" => %{"revision" => expected, "question" => qid, "en" => en, "af" => af} = change
      })
      when map_size(change) == 4 and is_binary(expected) and is_binary(qid) do
    %{form: form, revision: revision} = AssessmentDraft.snapshot(draft)

    if expected == Integer.to_string(revision) do
      with {:ok, original_en} <- Map.fetch(form["en"], qid),
           {:ok, original_af} <- Map.fetch(form["af"], qid),
           {:ok, next_en} <- reword(original_en, en),
           {:ok, next_af} <- reword(original_af, af) do
        next = form |> put_in(["en", qid], next_en) |> put_in(["af", qid], next_af)
        AssessmentDraft.save(draft, revision, next)
      else
        _ -> {:error, :invalid_draft}
      end
    else
      {:error, :stale_draft}
    end
  end

  def edit(_, _), do: {:error, :invalid_draft}

  defp reword(original, %{"text" => text, "options" => labels} = row)
       when map_size(row) == 2 and is_binary(text) and is_map(labels) do
    options = original["options"]

    if map_size(options) == map_size(labels) and
         Enum.all?(options, fn {id, _} -> is_binary(Map.get(labels, id)) end) do
      # The sender supplies text only; stable IDs and meanings always come from the draft.
      amended =
        Map.new(options, fn {id, opt} ->
          {id, %{opt | "text" => retain_untouched(opt["text"], labels[id])}}
        end)

      {:ok,
       %{original | "text" => retain_untouched(original["text"], text), "options" => amended}}
    else
      :error
    end
  end

  defp reword(_, _), do: :error

  # Browsers normalize line endings when parsing or submitting textarea values.
  # If that is the only difference, keep the original accepted wording bytes.
  defp retain_untouched(original, submitted) do
    if textarea_text(original) == textarea_text(submitted), do: original, else: submitted
  end

  defp textarea_text(text) do
    text |> String.replace("\r\n", "\n") |> String.replace("\r", "\n")
  end
end
