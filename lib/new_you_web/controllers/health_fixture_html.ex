if Mix.env() == :test do
  defmodule NewYouWeb.HealthFixtureHTML do
    @moduledoc """
    Neutral bilingual TEST labels for fictional capture. These are not approved
    participant questions, legal notice, health advice or a clinical catalogue.
    """
    use NewYouWeb, :html

    import NewYouWeb.Components.Design.Button, only: [primary_button: 1]

    @en %{
      title: "Fictional Health intake test",
      description: "Synthetic fixture only. Do not enter real personal or health information.",
      language: "Change language",
      other: "Afrikaans",
      category: "Fixture field",
      required: "Required for fixture completion",
      optional: "Optional fixture",
      state: "Current committed fixture status",
      progress: "Current capture progress",
      partial: "Partial fixture capture",
      complete: "Complete fixture capture only",
      missing: "Missing",
      inactive: "Inactive",
      conflict: "Conflicting observations",
      present: "Present token",
      negative: "Negative token",
      unknown: "Unknown token",
      not_tested: "Not tested token",
      prefer_not_to_answer: "Withheld token",
      choose: "Choose a fixture token",
      observe: "Add observation",
      correct: "Correct observation",
      retract: "Retract observation",
      observation: "Observation",
      acknowledged: "Operation acknowledged. Current committed status is shown below.",
      unconfirmed:
        "Operation not confirmed. Current committed status is shown below; reload before a new attempt.",
      invalid: "Invalid fixture action. Nothing from that request was saved.",
      reload: "Reload current status"
    }
    @af %{
      title: "Fiktiewe gesondheidsinname-toets",
      description:
        "Slegs 'n sintetiese toets. Moenie werklike persoonlike of gesondheidsinligting invoer nie.",
      language: "Verander taal",
      other: "English",
      category: "Toetsveld",
      required: "Vereis vir toetsvoltooiing",
      optional: "Opsionele toetsveld",
      state: "Huidige bevestigde toetsstatus",
      progress: "Huidige vasleggingsvordering",
      partial: "Gedeeltelike toetsvaslegging",
      complete: "Slegs volledige toetsvaslegging",
      missing: "Ontbreek",
      inactive: "Onaktief",
      conflict: "Teenstrydige waarnemings",
      present: "Teenwoordig-teken",
      negative: "Negatiewe teken",
      unknown: "Onbekende teken",
      not_tested: "Nie getoets nie-teken",
      prefer_not_to_answer: "Teruggehoue teken",
      choose: "Kies 'n toetsteken",
      observe: "Voeg waarneming by",
      correct: "Korrigeer waarneming",
      retract: "Trek waarneming terug",
      observation: "Waarneming",
      acknowledged: "Handeling erken. Huidige bevestigde status word hieronder gewys.",
      unconfirmed:
        "Handeling nie bevestig nie. Huidige bevestigde status word hieronder gewys; herlaai voor 'n nuwe poging.",
      invalid: "Ongeldige toetshandeling. Niks van daardie versoek is gestoor nie.",
      reload: "Herlaai huidige status"
    }

    @doc false
    def fixture_copy("en"), do: {:ok, @en}
    def fixture_copy("af"), do: {:ok, @af}
    def fixture_copy(_), do: :error

    def show(assigns) do
      ~H"""
      <!DOCTYPE html>
      <html lang={@page_language}>
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>{@copy.title}</title>
          <link rel="stylesheet" href={~p"/assets/css/app.css"} />
          <script nonce={@fixture_script_nonce} phx-no-curly-interpolation>
            // Hide any saved history snapshot before a browser freeze. A restored
            // page must request current server authorization, never revive a draft.
            window.addEventListener("pagehide", () => { document.body.hidden = true; });
            window.addEventListener("pageshow", event => { if (event.persisted) location.reload(); });
          </script>
        </head>
        <body class="min-h-screen bg-design-canvas font-design-sans text-design-ink">
          <header class="bg-design-surface border-b border-design-hairline">
            <nav aria-label={@copy.language} class="mx-auto max-w-3xl p-design-base">
              <a
                class="underline focus-visible:outline-2"
                href={if @page_language == "en", do: "/health-fixture/af", else: "/health-fixture/en"}
              >{@copy.other}</a>
            </nav>
          </header>
          <main class="mx-auto max-w-3xl space-y-design-lg px-design-base py-design-lg wrap-anywhere">
            <h1 class="text-design-heading-lg font-design-bold">{@copy.title}</h1>
            <p>{@copy.description}</p>
            <p :if={@message == :acknowledged} id="acknowledged" role="status">{@copy.acknowledged}</p>
            <p :if={@message in [:unconfirmed, :invalid]} id="operation-error" role="alert">
              {Map.fetch!(@copy, @message)} <a class="underline" href={@path}>{@copy.reload}</a>
            </p>
            <section aria-labelledby="progress-title" id="progress" data-state={@state.status}>
              <h2 id="progress-title" class="font-design-bold">{@copy.progress}</h2>
              <p>{Map.fetch!(@copy, @state.status)}</p>
            </section>
            <section
              :for={field <- @fields}
              id={"field-#{field.index}"}
              data-state={field.status}
              aria-labelledby={"heading-#{field.index}"}
              class="space-y-design-sm rounded-design-lg border border-design-hairline bg-design-surface p-design-base"
            >
              <h2 id={"heading-#{field.index}"} class="font-design-bold">
                {@copy.category} {field.index}
              </h2>
              <p>{if field.required?, do: @copy.required, else: @copy.optional}</p>
              <p id={"status-#{field.index}"}>{@copy.state}: {Map.fetch!(@copy, field.status)}</p>
              <.token_form
                :if={field.observe}
                id={"observe-#{field.index}"}
                action={field.observe}
                label={@copy.observe}
                copy={@copy}
                path={@path}
                values={field.values}
                describedby={description_ids(field.index, @message)}
              />
              <div
                :for={edit <- field.edits}
                class="space-y-design-sm border-t border-design-hairline pt-design-sm"
              >
                <p>{@copy.observation} {edit.position}</p>
                <.token_form
                  id={"correct-#{field.index}-#{edit.position}"}
                  action={edit.correct}
                  label={@copy.correct}
                  copy={@copy}
                  path={@path}
                  values={field.values}
                  describedby={description_ids(field.index, @message)}
                />
                <.form
                  for={%{}}
                  action={@path}
                  id={"retract-#{field.index}-#{edit.position}"}
                  autocomplete="off"
                >
                  <input type="hidden" name="intent" value={edit.retract} />
                  <.primary_button type="submit" adaptive>{@copy.retract}</.primary_button>
                </.form>
              </div>
            </section>
          </main>
        </body>
      </html>
      """
    end

    defp description_ids(index, message) do
      if message in [:invalid, :unconfirmed],
        do: "status-#{index} operation-error",
        else: "status-#{index}"
    end

    defp token_form(assigns) do
      ~H"""
      <.form
        for={%{}}
        id={@id}
        action={@path}
        autocomplete="off"
        class="flex flex-wrap items-end gap-design-sm"
      >
        <input type="hidden" name="intent" value={@action} />
        <div class="max-w-full">
          <label for={@id <> "-value"} class="block">{@copy.choose}</label>
          <select
            name="value"
            id={@id <> "-value"}
            required
            autocomplete="off"
            aria-describedby={@describedby}
            class="max-w-full rounded-design-md border border-design-hairline p-design-sm focus-visible:outline-2"
          >
            <option value="">{@copy.choose}</option>
            <option :for={value <- @values} value={value}>{Map.fetch!(@copy, value)}</option>
          </select>
        </div>
        <.primary_button type="submit" adaptive>{@label}</.primary_button>
      </.form>
      """
    end
  end
end
