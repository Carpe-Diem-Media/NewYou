if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentCommercialStatusPreview do
    @moduledoc """
    Unmounted TEST card for an already scoped fictional Commerce status.

    The caller supplies only a fixture status. The card does not read Commerce
    records, identify a party, or establish any payment, refund or access outcome.
    """

    use Phoenix.Component

    import NewYouWeb.Components.Design.Card, only: [design_card: 1]

    @states [:outstanding, :unknown, :contested, :reconciled]
    @copy %{
      "en" => %{
        title: "Commercial status",
        outstanding: "Commercial follow-up is outstanding.",
        unknown: "The commercial status hasn’t been confirmed.",
        contested: "The commercial matter is disputed.",
        reconciled: "Reconciliation recorded."
      },
      "af" => %{
        title: "Kommersiële status",
        outstanding: "Kommersiële opvolgwerk is nog uitstaande.",
        unknown: "Die kommersiële status is nog nie bevestig nie.",
        contested: "Die kommersiële saak word betwis.",
        reconciled: "Rekonsiliasie is aangeteken."
      }
    }

    attr :locale, :string, required: true, values: ["en", "af"]
    attr :state, :atom, required: true, values: @states

    @doc "Displays only the closed fictional status and an exact-locale caption."
    def preview(assigns) do
      detail =
        with words when is_map(words) <- Map.get(@copy, assigns[:locale]),
             state when state in @states <- assigns[:state] do
          %{title: words.title, status: Map.fetch!(words, state)}
        else
          _ -> nil
        end

      assigns = assign(assigns, :detail, detail)

      ~H"""
      <.design_card :if={@detail} title={@detail.title} heading_level={2} lang={@locale}>
        <p>{@detail.status}</p>
      </.design_card>
      """
    end
  end
end
