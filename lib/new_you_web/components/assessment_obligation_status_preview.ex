if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentObligationStatusPreview do
    @moduledoc """
    Unmounted TEST presentation of a supplied fictional outstanding obligation status.

    This component does not read or infer status and confers no recovery authority.
    """

    use Phoenix.Component

    import NewYouWeb.Components.Design.Surface, only: [design_surface: 1]

    @states [:pending, :unknown, :exhausted]
    @copy %{
      "en" => %{
        label: "Assessment recovery status",
        pending: "Waiting to be processed.",
        unknown: "The outcome hasn’t been confirmed.",
        exhausted: "Still unresolved. The attempt limit has been reached."
      },
      "af" => %{
        label: "Herstelstatus van assessering",
        pending: "Wag om verwerk te word.",
        unknown: "Die uitkoms is nog nie bevestig nie.",
        exhausted: "Nog nie opgelos nie. Die maksimum aantal pogings is bereik."
      }
    }

    attr :locale, :string, required: true, values: ["en", "af"]
    attr :state, :atom, required: true, values: @states

    @doc "Renders fixture-only wording for a known outstanding state in an exact locale."
    def preview(assigns) do
      detail =
        with labels when is_map(labels) <- Map.get(@copy, assigns[:locale]),
             state when state in @states <- assigns[:state] do
          %{label: labels.label, status: Map.fetch!(labels, state)}
        else
          _ -> nil
        end

      assigns = assign(assigns, :detail, detail)

      ~H"""
      <.design_surface :if={@detail} surface="panel" lang={@locale}>
        <dl class="grid gap-design-sm">
          <dt class="font-design-bold">{@detail.label}</dt>
          <dd>{@detail.status}</dd>
        </dl>
      </.design_surface>
      """
    end
  end
end
