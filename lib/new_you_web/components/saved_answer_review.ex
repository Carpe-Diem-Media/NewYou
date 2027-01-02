if Mix.env() == :test do
  defmodule NewYouWeb.Components.SavedAnswerReview do
    @moduledoc """
    Unmounted review of an already-supplied fictional assessment draft.

    Only the exact question and selected answer labels render. A review is not
    submission or proof of current authority; this component performs no read.
    """
    use Phoenix.Component

    import NewYouWeb.Components.Design.Surface, only: [design_surface: 1]

    alias NewYou.Temperament.SubmissionInput

    # Fixture-only title. No acceptance, eligibility or report copy.
    @title %{"en" => "Review your saved answers", "af" => "Gaan jou gestoorde antwoorde na"}

    attr :subject, :map, required: true
    attr :binding, :map, required: true
    attr :locale, :string, required: true
    attr :revision, :integer, required: true
    attr :saved, :map, required: true

    def saved_answer_review(assigns) do
      rows =
        case SubmissionInput.review(
               assigns.subject,
               assigns.binding,
               assigns.locale,
               assigns.revision,
               assigns.saved
             ) do
          {:ok, rows} -> rows
          _ -> []
        end

      review_rows(assign(assigns, rows: rows))
    end

    @doc "Render the already owner-verified neutral review projection; never supplies authority."
    attr :locale, :string, required: true
    attr :rows, :list, required: true

    def review_rows(assigns) do
      assigns = assign(assigns, heading: Map.get(@title, assigns.locale))

      ~H"""
      <section :if={@rows != []} lang={@locale} aria-label={@heading}>
        <.design_surface surface="panel">
          <div class="space-y-design-base p-design-base">
            <h2>{@heading}</h2>
            <dl class="space-y-design-sm">
              <div :for={{question, answer} <- @rows} class="break-words">
                <dt class="font-design-bold">{question}</dt>
                <dd>{answer}</dd>
              </div>
            </dl>
          </div>
        </.design_surface>
      </section>
      """
    end
  end
end
