defmodule NewYouWeb.BmiPreview do
  @moduledoc "Browser-only example for the participant and Operations design previews."
  use Phoenix.Component

  import NewYouWeb.Components.Design.Button
  import NewYouWeb.Components.Design.Card
  import NewYouWeb.Components.Design.Field

  attr :staff, :boolean, default: false

  def calculator(assigns) do
    ~H"""
    <div id="bmi-preview" phx-hook="BmiPreview" phx-update="ignore" class="min-w-0">
      <.design_card
        title={if @staff, do: "BMI v1 · kg ÷ m²", else: "BMI"}
        heading_level={if @staff, do: 2, else: 3}
      >
        <fieldset disabled class="grid min-w-0 gap-design-base">
          <legend class="sr-only">BMI</legend>
          <select
            aria-label="Language / Taal"
            class="justify-self-start rounded-design-sm border px-design-md py-design-sm"
            autocomplete="off"
          >
            <option value="en">English</option>
            <option value="af" lang="af">Afrikaans</option>
          </select>
          <form
            :for={
              {locale, note, height, weight, error, calculate, reset} <- [
                {"en", "Use sample values only. Nothing is saved.", "Height", "Weight",
                 "Enter a number greater than zero.", "Calculate BMI", "Clear"},
                {"af", "Gebruik net voorbeeldwaardes. Niks word gestoor nie.", "Lengte", "Gewig",
                 "Voer ’n getal groter as nul in.", "Bereken LMI", "Vee uit"}
              ]
            }
            lang={locale}
            hidden={locale != "en"}
            method="dialog"
            autocomplete="off"
            novalidate
          >
            <div class="grid min-w-0 gap-design-base">
              <p>{note}</p>
              <div class="flex flex-wrap gap-design-base">
                <div
                  :for={
                    {name, label} <- [{"height", height <> " (cm)"}, {"weight", weight <> " (kg)"}]
                  }
                  class="min-w-0 grow basis-40"
                >
                  <.design_field
                    id={"bmi-#{locale}-#{name}"}
                    name={name}
                    label={label}
                    inputmode="decimal"
                    maxlength="12"
                    required
                  />
                  <p id={"bmi-#{locale}-#{name}-error"} class="ds-field-error" hidden>{error}</p>
                </div>
              </div>
              <div class="flex flex-wrap items-center gap-design-md">
                <.primary_button type="submit">{calculate}</.primary_button>
                <.secondary_button type="reset">{reset}</.secondary_button>
              </div>
              <output
                for={"bmi-#{locale}-height bmi-#{locale}-weight"}
                role="status"
                aria-label={if locale == "en", do: "BMI", else: "LMI"}
                class="text-design-heading-md font-design-bold wrap-anywhere"
              ></output>
            </div>
          </form>
        </fieldset>
        <noscript>Enable JavaScript to try this example. / Skakel JavaScript aan om die voorbeeld te probeer.</noscript>
      </.design_card>
    </div>
    """
  end
end
