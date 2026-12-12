defmodule NewYouWeb.Components.Design.PhotoSections do
  @moduledoc """
  Reusable sections for the NewYou guide. Give each instance a unique ID,
  choose its heading level to fit the page, and supply localized text and media.
  See NewYouWeb.DesignSystemPhotos for examples.
  """
  use Phoenix.Component

  import NewYouWeb.Components.Design.Icon

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  attr :image, :string, required: true
  attr :alt, :string, required: true, doc: "Use an empty string for decorative photography."
  slot :inner_block, doc: "Optional introduction."
  slot :actions, doc: "Links or buttons suitable for a dark background."

  @doc "Full-bleed photo with foreground copy that can grow beyond the photo's natural height."
  def photo_hero(assigns) do
    ~H"""
    <section id={@id} class="photo-hero" aria-labelledby={"#{@id}-title"}>
      <img class="photo-hero__image" src={@image} alt={@alt} />
      <div class="photo-hero__copy">
        <.dynamic_tag tag_name={"h#{@heading_level}"} id={"#{@id}-title"} class="photo-hero__title">
          {@title}
        </.dynamic_tag>
        {render_slot(@inner_block)}
        <div :if={@actions != []} class="photo-hero__actions">{render_slot(@actions)}</div>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  attr :previous, :string, required: true, doc: "Accessible name of the previous button."
  attr :next, :string, required: true, doc: "Accessible name of the next button."

  attr :fullscreen_label, :string,
    default: nil,
    doc: "Localized name for the optional fullscreen toggle."

  slot :slide, doc: "One photograph with an optional visible caption." do
    attr :src, :string, required: true
    attr :alt, :string, required: true
    attr :caption, :string
  end

  @doc "A scrollable image list. LiveView adds controls when multiple slides are present."
  def gallery(assigns) do
    ~H"""
    <section
      :if={@slide != []}
      id={@id}
      class="photo-gallery"
      aria-labelledby={"#{@id}-title"}
      phx-hook="PhotoGallery"
    >
      <header class="photo-gallery__header">
        <.dynamic_tag tag_name={"h#{@heading_level}"} id={"#{@id}-title"} class="photo-gallery__title">
          {@title}
        </.dynamic_tag>
        <div :if={length(@slide) > 1} class="photo-gallery__controls" hidden>
          <button type="button" aria-controls={"#{@id}-slides"} aria-label={@previous} data-step="-1">
            <.design_icon name="hero-arrow-left" />
          </button>
          <span role="status" aria-atomic="true"></span>
          <button type="button" aria-controls={"#{@id}-slides"} aria-label={@next} data-step="1">
            <.design_icon name="hero-arrow-right" />
          </button>
          <button
            :if={@fullscreen_label}
            type="button"
            data-fullscreen
            aria-label={@fullscreen_label}
            aria-pressed="false"
            hidden
          >
            <.design_icon name="hero-arrows-pointing-out" />
            <.design_icon name="hero-arrows-pointing-in" />
          </button>
        </div>
      </header>
      <ul
        id={"#{@id}-slides"}
        class="photo-gallery__slides"
        tabindex={length(@slide) > 1 && "0"}
        aria-labelledby={"#{@id}-title"}
      >
        <li :for={slide <- @slide}>
          <figure>
            <img src={slide.src} alt={slide.alt} loading="lazy" draggable="false" />
            <figcaption :if={slide[:caption]}>{slide.caption}</figcaption>
          </figure>
        </li>
      </ul>
      <div :if={length(@slide) > 1} class="photo-gallery__thumbs" hidden>
        <button
          :for={{slide, index} <- Enum.with_index(@slide)}
          type="button"
          data-slide={index}
          aria-label={"#{index + 1} / #{length(@slide)}"}
          aria-controls={"#{@id}-slides"}
        >
          <img src={slide.src} alt="" loading="lazy" />
        </button>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  slot :intro, doc: "Optional supporting text and links."

  slot :item, doc: "Render the answer in the slot body." do
    attr :question, :string, required: true
  end

  @doc "Pairs an introduction with independently expandable questions."
  def faq(assigns) do
    ~H"""
    <section :if={@item != []} id={@id} class="photo-faq" aria-labelledby={"#{@id}-title"}>
      <header class="photo-faq__intro">
        <.dynamic_tag tag_name={"h#{@heading_level}"} id={"#{@id}-title"} class="photo-faq__title">
          {@title}
        </.dynamic_tag>
        {render_slot(@intro)}
      </header>
      <div class="photo-faq__items">
        <details :for={item <- @item}>
          <summary>{item.question}</summary>
          <div class="photo-faq__answer">{render_slot(item)}</div>
        </details>
      </div>
    </section>
    """
  end
end
