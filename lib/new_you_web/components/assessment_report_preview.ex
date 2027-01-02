if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentReportPreview do
    @moduledoc """
    Unmounted TEST presentation of the approved bilingual report wording.

    The caller can select only fictional presentation states. Nothing here
    establishes submission, report availability, an outcome, or payment.
    """
    use Phoenix.Component

    # WELL-370: exact owner-approved report wording. These fixture labels are
    # neither methodology content nor approval to display participant data.
    @copy %{
      "en" => %{
        pending:
          "We’ve received your assessment answers. Your report isn’t ready yet. You don’t need to submit your answers again.",
        ready: "Your temperament report is ready.",
        next_step: "View my report",
        title: "Your temperament report",
        results: "Your results",
        meaning: "What your results mean",
        ambiguous: "Your answers don’t point clearly to one result. We won’t guess.",
        unavailable: "We can’t open your report right now. Please try again later."
      },
      "af" => %{
        pending:
          "Ons het jou assesseringsantwoorde ontvang. Jou verslag is nog nie gereed nie. Jy hoef nie jou antwoorde weer in te dien nie.",
        ready: "Jou temperamentverslag is gereed.",
        next_step: "Maak my verslag oop",
        title: "Jou temperamentverslag",
        results: "Jou resultate",
        meaning: "Wat jou resultate beteken",
        ambiguous: "Jou antwoorde dui nie duidelik op een resultaat nie. Ons gaan nie raai nie.",
        unavailable: "Ons kan nie nou jou verslag oopmaak nie. Probeer asseblief later weer."
      }
    }

    @doc "Exact existing approved report wording, reused without introducing new advice."
    def wording(locale, key), do: get_in(@copy, [locale, key])

    @notices [:pending, :ready, :unavailable]
    @readouts [:readout, :ambiguous_readout]

    attr :locale, :string, required: true, values: ["en", "af"]
    attr :state, :atom, required: true, values: @notices ++ @readouts

    def preview(assigns) do
      notice? = assigns[:state] in @notices
      readout? = assigns[:state] in @readouts
      copy = if notice? or readout?, do: Map.get(@copy, assigns[:locale])
      assigns = assign(assigns, copy: copy, notice?: notice?, readout?: readout?)

      ~H"""
      <section :if={@copy} lang={@locale} class="ds-stack">
        <p :if={@notice?} role="status">{Map.fetch!(@copy, @state)}</p>
        <span :if={@state == :ready} data-report-next-step>{@copy.next_step}</span>
        <div :if={@readout?} class="ds-stack">
          <h2>{@copy.title}</h2>
          <h3>{@copy.results}</h3>
          <p :if={@state == :ambiguous_readout}>{@copy.ambiguous}</p>
          <h3>{@copy.meaning}</h3>
        </div>
      </section>
      """
    end
  end
end
