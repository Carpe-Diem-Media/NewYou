defmodule NewYouWeb.FrameLibrary do
  @moduledoc """
  Development-only catalogue. Phoenix compiles the same templates the editor
  offers for copying. Only the browser sees edits to the sample values.
  """
  use Phoenix.Component

  import NewYouWeb.Components.Design.Section
  import NewYouWeb.Components.Design.PhotoSections
  import NewYouWeb.Components.Design.Card
  import NewYouWeb.Components.Design.Link
  import NewYouWeb.Components.Design.Icon

  embed_templates "frames/*.html"

  @photos [
    {"hills", "Clouds lifting over a green mountain pass"},
    {"ridge", "Sunrise over a misty hillside"},
    {"trees", "A footbridge leading into the woods"},
    {"lake", "A cabin on the shore of a mountain lake"},
    {"mountains", "Pine trees beneath a granite cliff"},
    {"forest", "Sunlight falling on a forest path"},
    {"peak", "Snowy peaks above a valley"}
  ]

  @frames [
    {:cover, "Photo hero", "Heroes", "ridge",
     [
       {:title, "Heading", "h2", "A morning outside"},
       {:body, "Introduction", "p",
        "Follow the trail through the woods to the lake. Stop wherever the view catches your eye."},
       {:action, "Link text", "a", "Explore the trail"},
       {:image, "Background", "img", "ridge"}
     ]},
    {:split, "Split hero", "Heroes", "hills",
     [
       {:title, "Heading", "h2", "Take the long way home"},
       {:body, "Introduction", "p", "Start in the woods and choose your route at the lake."},
       {:action, "Link text", "a", "See the stops"},
       {:image, "Photo", "img", "hills"}
     ]},
    {:grid, "Feature cards", "Content", "trees",
     [
       {:title, "Heading", "h2", "Three stops along the way"},
       {:first, "First card", "li:first-child h3", "The footbridge"},
       {:body, "Description", "li:first-child p",
        "Cross the stream and follow the path beneath the trees."},
       {:image, "First photo", "li:first-child img", "trees"},
       {:second, "Second card", "li:nth-child(2) h3", "The lake"},
       {:second_body, "Description", "li:nth-child(2) p", "Stop for a picnic by the water."},
       {:second_image, "Second photo", "li:nth-child(2) img", "lake"},
       {:third, "Third card", "li:last-child h3", "The lookout"},
       {:third_body, "Description", "li:last-child p",
        "Climb the last stretch for a view across the valley."},
       {:third_image, "Third photo", "li:last-child img", "mountains"}
     ]},
    {:slides, "Photo gallery", "Media", "forest",
     [
       {:title, "Heading", "h2", "Along the trail"},
       {:first, "First caption", "li:first-child figcaption", "The woodland path"},
       {:image, "First photo", "li:first-child img", "forest"},
       {:second, "Second caption", "li:nth-child(2) figcaption", "The lakeside stop"},
       {:second_image, "Second photo", "li:nth-child(2) img", "lake"},
       {:third, "Third caption", "li:last-child figcaption", "The valley lookout"},
       {:third_image, "Third photo", "li:last-child img", "peak"}
     ]},
    {:questions, "FAQ", "Content", "lake",
     [
       {:title, "Heading", "h2", "Before you go"},
       {:intro, "Introduction", "p", "A few details for the morning walk."},
       {:first, "First question", "details:first-child summary", "Where do we meet?"},
       {:body, "Answer", "details:first-child .photo-faq__answer",
        "Meet by the map at the forest entrance."},
       {:second, "Second question", "details:nth-child(2) summary", "What should I bring?"},
       {:second_body, "Answer", "details:nth-child(2) .photo-faq__answer",
        "Bring water and a layer for the breeze by the lake."},
       {:third, "Third question", "details:last-child summary", "Can I take the shorter route?"},
       {:third_body, "Answer", "details:last-child .photo-faq__answer",
        "Yes. Follow the lakeside loop back to the entrance."}
     ]},
    {:callout, "Action row", "Actions", "peak",
     [
       {:title, "Heading", "h2", "Plan your walk"},
       {:body, "Introduction", "p", "Find out where to meet and what to pack."},
       {:action, "Link text", "a span", "Read the FAQ"}
     ]}
  ]

  @image_fields %{image: :alt, second_image: :second_alt, third_image: :third_alt}
  @long_fields [:intro, :body, :second_body, :third_body]

  @sources Map.new(@frames, fn {id, _, _, _, _} ->
             path = Path.join(__DIR__, "frames/#{id}.html.heex")
             {id, File.read!(path)}
           end)

  def library(assigns) do
    assigns =
      assign(assigns,
        frames: @frames,
        photos: @photos,
        sources: @sources,
        images: @image_fields,
        long_fields: @long_fields
      )

    ~H"""
    <main
      id="design-system"
      class="ds-guide frames"
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames"
      phx-hook="FrameLibrary"
    >
      <header class="frames__mast">
        <h1><strong>NewYou</strong> Frame library</h1>
        <a href="/dev/design-system">Design system
        <.design_icon name="hero-arrow-up-right" size="sm" /></a>
      </header>
      <div class="frames__body">
        <aside class="frames__catalog">
          <input type="search" placeholder="Search layouts" aria-label="Search layouts" />
          <select aria-label="Category" data-category-filter>
            <option value="">All categories</option>
            <option :for={category <- Enum.uniq(Enum.map(@frames, &elem(&1, 2)))}>{category}</option>
          </select>
          <nav aria-label="Layouts">
            <button
              :for={{id, name, category, thumb, _} <- @frames}
              type="button"
              data-frame={id}
              data-category={category}
              aria-pressed={to_string(id == :cover)}
            >
              <img src={"/images/guide/#{thumb}.jpg"} alt="" />
              <span><span data-label>{name}</span><small>{category}</small></span>
            </button>
          </nav>
          <p data-empty hidden role="status">No matching layouts. Try another search or category.</p>
        </aside>
        <div class="frames__workspace">
          <div class="frames__toolbar">
            <h2 data-name>Photo hero</h2>
            <div class="frames__sizes" role="group" aria-label="Preview width">
              <button
                :for={
                  {label, icon, width} <- [
                    {"Phone", "hero-device-phone-mobile", "phone"},
                    {"Tablet", "hero-device-tablet", "tablet"},
                    {"Desktop", "hero-computer-desktop", "desktop"}
                  ]
                }
                title={label}
                aria-label={label}
                aria-pressed={to_string(width == "desktop")}
                data-width={width}
              >
                <.design_icon name={icon} />
              </button>
            </div>
            <button
              data-dark
              aria-pressed="false"
              aria-label="Dark background"
              title="Dark background"
            ><.design_icon name="hero-moon" /></button>
            <button class="frames__copy" data-copy><.design_icon
              name="hero-clipboard-document"
              size="sm"
            /> Copy HEEx</button>
          </div>
          <div class="frames__stage" data-size="desktop">
            <iframe title="Layout preview" allowfullscreen src="/dev/frames/preview"></iframe>
          </div>
          <div class="frames__subbar">
            <span data-dimensions></span><span role="status" data-status></span>
          </div>
          <div class="frames__tools">
            <h3>Edit example</h3>
            <button data-reset>Reset</button>
          </div>
          <div :for={{id, _, _, _, fields} <- @frames} data-editor={id} hidden={id != :cover}>
            <div class="frames__fields">
              <label :for={{key, label, selector, value} <- fields}>
                {label}
                <select
                  :if={Map.has_key?(@images, key)}
                  name={key}
                  data-target={selector}
                >
                  <option
                    :for={{photo, alt} <- @photos}
                    value={"/images/guide/#{photo}.jpg"}
                    data-alt={alt}
                    selected={photo == value}
                  >
                    {alt}
                  </option>
                </select>
                <textarea :if={key in @long_fields} name={key} data-target={selector} rows="3">{value}</textarea>
                <input
                  :if={!Map.has_key?(@images, key) and key not in @long_fields}
                  name={key}
                  data-target={selector}
                  value={value}
                />
              </label>
            </div>
            <pre hidden data-template>{@sources[id]}</pre>
          </div>
          <details class="frames__source">
            <summary>HEEx source</summary>
            <p>
              Import Section, PhotoSections, Card, Link and Icon from NewYouWeb.Components.Design in the calling module.
            </p>
            <pre><code></code></pre>
          </details>
          <p class="frames__note">
            Edits stay in this tab. Replace the example IDs and link targets when you reuse a layout.
          </p>
        </div>
      </div>
    </main>
    """
  end

  def preview(assigns) do
    assigns = assign(assigns, frames: @frames)

    ~H"""
    <main
      id="design-system"
      class="ds-guide frame-preview"
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames/preview"
    >
      <div :for={{id, _, _, _, fields} <- @frames} data-example={id} hidden={id != :cover}>
        {apply(__MODULE__, id, [example_values(fields)])}
      </div>
    </main>
    """
  end

  defp example_values(fields) do
    Enum.reduce(fields, %{}, fn {key, _, _, value}, values ->
      case Map.fetch(@image_fields, key) do
        {:ok, alt_key} ->
          {_, alt} = List.keyfind(@photos, value, 0)
          values |> Map.put(key, "/images/guide/#{value}.jpg") |> Map.put(alt_key, alt)

        :error ->
          Map.put(values, key, value)
      end
    end)
  end
end
