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
      title: "The footbridge",
      image: "trees",
      alt: "A wooden footbridge leading into dense woodland",
      description: "Cross the stream and follow the path beneath the trees."
    },
    %{
      title: "The lake",
      image: "lake",
      alt: "A cabin on the shore of a mountain lake",
      description: "Stop for a picnic by the water or take the short loop back."
    },
    %{
      title: "The lookout",
      image: "mountains",
      alt: "Pine trees beneath a sunlit granite cliff",
      description: "Climb the last stretch for a view across the valley."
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

      <.split_hero id="layout-hero" title="Take the long way home" heading_level={3}>
        <:body>
          <p>
            Spend a morning on the valley trail. Start in the woods and choose your route at the lake.
          </p>
        </:body>
        <:actions><.text_link href="#layout-features">See the stops</.text_link></:actions>
        <:media>
          <figure class="trail-guide__cover">
            <img
              src="/images/guide/hills.jpg"
              alt="Clouds lifting over a green mountain pass"
              width="1200"
              height="1200"
              loading="lazy"
            />
            <figcaption class="trail-guide__label">The valley trail at sunrise</figcaption>
          </figure>
        </:media>
      </.split_hero>

      <.feature_grid id="layout-features" title="Three stops along the way" heading_level={3}>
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

      <.action_section id="layout-action" illustrated title="Plan your walk" heading_level={3}>
        <:body>
          <p>Browse the trail photos and find out where to meet and what to pack.</p>
        </:body>
        <:actions>
          <form action="/dev/design-system/preview#morning-walk" method="get">
            <.primary_button type="submit" adaptive>View the trail</.primary_button>
          </form>
        </:actions>
      </.action_section>
    </section>
    """
  end
end
