defmodule NewYouWeb.DesignSystemSections do
  @moduledoc "Examples of reusable section layouts for the development-only design guide."
  use Phoenix.Component

  import NewYouWeb.Components.Design.Button, only: [primary_button: 1]
  import NewYouWeb.Components.Design.Card, only: [design_card: 1]
  import NewYouWeb.Components.Design.Link, only: [text_link: 1]

  import NewYouWeb.Components.Design.Section,
    only: [action_section: 1, feature_grid: 1, split_hero: 1]

  @stops [
    %{
      title: "Temperament",
      image: "journal",
      alt: "Open notebook and pen",
      description: "Notice how you respond to a change of plan."
    },
    %{
      title: "Food",
      image: "kitchen",
      alt: "Fresh vegetables ready for cooking",
      description: "Plan a satisfying lunch for a busy day."
    },
    %{
      title: "Movement",
      image: "class",
      alt: "A group exercising on mats",
      description: "Find an activity you enjoy on your own or with others."
    }
  ]

  @doc "Shows the section functions composed with their existing content and controls."
  def section_layouts(assigns) do
    assigns = assign(assigns, :stops, @stops)

    ~H"""
    <section id="section-layouts" aria-labelledby="section-layouts-heading">
      <div class="ds-section-heading">
        <h2 id="section-layouts-heading">Section layouts</h2>
        <p>Reusable layouts for an introduction, a list of cards, and a next action.</p>
      </div>

      <.split_hero id="layout-hero" title="What gives you energy?" heading_level={3}>
        <:body>
          <p>
            Explore how your temperament shapes the way you unwind, eat and move.
          </p>
        </:body>
        <:actions>
          <.text_link href="#layout-features">Explore everyday wellness</.text_link>
        </:actions>
        <:media>
          <figure class="trail-guide__cover">
            <img
              src="/images/guide/pause.jpg"
              alt="A person sitting quietly on a mat in the morning light"
              width="1200"
              height="1200"
              loading="lazy"
            />
            <figcaption class="trail-guide__label">A quiet start to the day</figcaption>
          </figure>
        </:media>
      </.split_hero>

      <.feature_grid id="layout-features" title="Everyday wellness" heading_level={3}>
        <:item :for={stop <- @stops}>
          <.design_card title={stop.title} heading_level={4}>
            <:leading>
              <img
                class="trail-guide__stop"
                src={"/images/guide/#{stop.image}.jpg"}
                alt={stop.alt}
                loading="lazy"
              />
            </:leading>
            <p>{stop.description}</p>
          </.design_card>
        </:item>
      </.feature_grid>

      <.action_section id="layout-action" illustrated title="How do you recharge?" heading_level={3}>
        <:body>
          <p>See how different people make room for rest and connection.</p>
        </:body>
        <:actions>
          <form action="/dev/design-system/preview#morning-walk" method="get">
            <.primary_button type="submit" adaptive>Explore the gallery</.primary_button>
          </form>
        </:actions>
      </.action_section>
    </section>
    """
  end
end
