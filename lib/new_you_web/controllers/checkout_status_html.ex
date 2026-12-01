if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutStatusHTML do
    @moduledoc false
    use NewYouWeb, :html

    import NewYouWeb.Components.Design.Button, only: [primary_button: 1, secondary_button: 1]

    embed_templates "checkout_status_html/*"

    attr :language_path, :string, default: nil
    attr :other_language, :string, default: nil
    attr :brand_heading, :boolean, default: false
    attr :compact_gutter, :boolean, default: false
    slot :inner_block, required: true

    def checkout_frame(assigns) do
      ~H"""
      <div class="min-h-screen bg-design-canvas font-design-sans text-design-ink">
        <header class="border-b border-design-hairline bg-design-surface">
          <div class="mx-auto flex max-w-6xl flex-wrap items-center justify-between gap-design-base px-design-base py-design-sm">
            <h1 :if={@brand_heading} class="text-design-heading-md font-design-bold">
              {NewYou.platform_name()}
            </h1>
            <strong :if={!@brand_heading} class="text-design-heading-sm">
              {NewYou.platform_name()}
            </strong>
            <a
              :if={@language_path}
              href={@language_path}
              lang={@other_language}
              hreflang={@other_language}
              class="rounded-design-sm px-design-sm py-design-sm underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-design-primary"
            >
              {if @other_language == "af", do: "Afrikaans", else: "English"}
            </a>
          </div>
        </header>
        <main
          data-compact={if @compact_gutter, do: "true"}
          class="mx-auto max-w-6xl px-design-base py-design-lg data-[compact=true]:px-design-xxs design-tablet:px-design-lg"
        >
          {render_slot(@inner_block)}
        </main>
      </div>
      """
    end
  end
end
