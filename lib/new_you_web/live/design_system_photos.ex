defmodule NewYouWeb.DesignSystemPhotos do
  @moduledoc "Guide-only examples with replaceable photos, copy, links and captions."
  use Phoenix.Component

  import NewYouWeb.Components.Design.PhotoSections

  attr :preview, :boolean, default: false

  def photo_examples(assigns) do
    ~H"""
    <section
      id="photo-sections"
      class={@preview && "trail-guide__preview"}
      aria-labelledby="photo-sections-title"
    >
      <div class={if @preview, do: "sr-only", else: "ds-section-heading"}>
        <h2 id="photo-sections-title">Photo sections</h2>
        <p>Photo hero, swipeable gallery and frequently asked questions.</p>
      </div>
      <.photo_hero
        id="morning-walk"
        heading_level={3}
        title="A morning outside"
        image="/images/guide/ridge.jpg"
        alt=""
      >
        <p>
          Follow the trail from the forest floor to the lake. Stop wherever the view catches your eye.
        </p>
        <:actions><a href="#trail-views">Explore the trail</a></:actions>
      </.photo_hero>
      <.gallery
        id="trail-views"
        heading_level={3}
        title="Along the trail"
        previous="Previous photo"
        next="Next photo"
        fullscreen_label="Full screen"
      >
        <:slide
          src="/images/guide/forest.jpg"
          alt="Sunlight reaching a path between tall trees"
          caption="The woodland path"
        />
        <:slide
          src="/images/guide/lake.jpg"
          alt="A timber cabin beside a still mountain lake"
          caption="The lakeside stop"
        />
        <:slide
          src="/images/guide/peak.jpg"
          alt="Snowy peaks beyond a pine-covered valley"
          caption="The valley lookout"
        />
      </.gallery>
      <.faq id="trail-questions" heading_level={3} title="Before you go">
        <:intro>
          <p>A few details for the morning walk.</p>
        </:intro>
        <:item question="Where do we meet?">Meet beside the trail map at the forest entrance.</:item>
        <:item question="What should I bring?">
          Bring water, a snack and a layer for the breeze by the lake.
        </:item>
        <:item question="Can I take the shorter route?">
          Yes. Follow the lakeside loop back to the entrance.
        </:item>
      </.faq>
    </section>
    """
  end
end
