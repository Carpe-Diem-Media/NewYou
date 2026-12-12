defmodule NewYouWeb.DesignSystemPhotos do
  @moduledoc "Guide-only examples with replaceable photos, copy, links and captions."
  use Phoenix.Component

  import NewYouWeb.Components.Design.PhotoSections

  attr :preview, :boolean, default: false

  def photo_examples(assigns) do
    ~H"""
    <section
      id="photo-sections"
      class="trail-guide"
      data-preview={@preview}
      aria-labelledby="photo-sections-title"
    >
      <div class="ds-section-heading">
        <h2 id="photo-sections-title">Photo sections</h2>
        <p>Photo hero, swipeable gallery and frequently asked questions.</p>
      </div>
      <.photo_hero
        id="morning-walk"
        heading_level={3}
        title="What helps you unwind?"
        image="/images/guide/friends.jpg"
        alt=""
      >
        <p>
          You might look forward to catching up with friends or prefer a quiet hour at home. What do you need today?
        </p>
        <:actions><a href="#trail-views">See the gallery</a></:actions>
      </.photo_hero>
      <.gallery
        id="trail-views"
        heading_level={3}
        title="Three ways to take a break"
        previous="Previous photo"
        next="Next photo"
        fullscreen_label="Full screen"
      >
        <:slide
          src="/images/guide/conversation.jpg"
          alt="Friends laughing together in the afternoon sun"
          caption="A conversation with friends"
        />
        <:slide
          src="/images/guide/stretch.jpg"
          alt="A person stretching at sunset"
          caption="A stretch after work"
        />
        <:slide
          src="/images/guide/rest.jpg"
          alt="A person resting among flowers"
          caption="Time to yourself"
        />
      </.gallery>
      <.faq id="trail-questions" heading_level={3} title="Getting started">
        <:intro>
          <p>Questions about the NewYou wellness programme.</p>
        </:intro>
        <:item question="What will I explore?">
          Your temperament, energy, eating habits, movement and rest.
        </:item>
        <:item question="How long is the programme?">
          There are four weeks of lessons and activities.
        </:item>
        <:item question="Can I work at my own pace?">
          Yes. Choose a time for each lesson that suits your week.
        </:item>
      </.faq>
    </section>
    """
  end
end
