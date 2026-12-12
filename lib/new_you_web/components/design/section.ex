defmodule NewYouWeb.Components.Design.Section do
  @moduledoc """
  Responsive section layouts for existing NewYou content and controls.

  Provide a unique section ID and a heading level that fits the page outline.
  The containing page owns gutters, localization, and action behavior.
  """
  use Phoenix.Component

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  attr :media_position, :string, default: "start", values: ~w(start end)
  slot :body, doc: "Optional introductory prose."
  slot :actions, doc: "Optional native links or buttons in tab order."
  slot :media, doc: "Optional noninteractive media with appropriate text alternatives."

  @doc """
  Places optional media at the inline start or end when space permits.
  Copy and actions precede media in source order and when stacked.
  """
  def split_hero(assigns) do
    ~H"""
    <section
      id={@id}
      aria-labelledby={"#{@id}-heading"}
      class="ds-design-section ds-split-hero ds-surface"
      data-media-position={@media_position}
      data-surface="canvas"
    >
      <div class="ds-section-copy ds-stack">
        <.section_title id={"#{@id}-heading"} title={@title} level={@heading_level} />
        <div :if={@body != []} class="ds-section-body">{render_slot(@body)}</div>
        <div :if={@actions != []} class="ds-section-actions ds-row">{render_slot(@actions)}</div>
      </div>
      <div :if={@media != []} class="ds-section-media">{render_slot(@media)}</div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  slot :body, doc: "Optional introduction to the list."
  slot :item, doc: "One card per slot. Card heading levels follow the section heading."

  @doc "Renders an intrinsic card grid. An empty list omits the section."
  def feature_grid(assigns) do
    ~H"""
    <section
      :if={@item != []}
      id={@id}
      aria-labelledby={"#{@id}-heading"}
      class="ds-design-section ds-stack ds-surface"
      data-surface="canvas"
    >
      <div class="ds-section-copy ds-stack">
        <.section_title id={"#{@id}-heading"} title={@title} level={@heading_level} />
        <div :if={@body != []} class="ds-section-body">{render_slot(@body)}</div>
      </div>
      <ul class="ds-auto-grid ds-section-items" role="list">
        <li :for={item <- @item}>{render_slot(item)}</li>
      </ul>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :heading_level, :integer, default: 2, values: [1, 2, 3, 4, 5, 6]
  attr :illustrated, :boolean, default: false, doc: "Include the decorative walking orb."
  slot :body, doc: "Optional explanation preceding the actions."
  slot :actions, required: true, doc: "Native links, buttons, or a form."

  @doc "Places actions after the copy and wraps the row when the available width is too small."
  def action_section(assigns) do
    ~H"""
    <section
      :if={@actions != []}
      id={@id}
      aria-labelledby={"#{@id}-heading"}
      class="ds-design-section ds-action-section ds-surface"
      data-surface="canvas"
    >
      <div class="ds-action-section__intro">
        <.walking_orb :if={@illustrated} />
        <div class="ds-section-copy ds-stack">
          <.section_title id={"#{@id}-heading"} title={@title} level={@heading_level} />
          <div :if={@body != []} class="ds-section-body">{render_slot(@body)}</div>
        </div>
      </div>
      <div class="ds-section-actions ds-row">{render_slot(@actions)}</div>
    </section>
    """
  end

  defp walking_orb(assigns) do
    ~H"""
    <svg
      class="ds-action-section__orb"
      viewBox="0 0 164 144"
      aria-hidden="true"
      fill="none"
      stroke="currentColor"
      stroke-width="4"
      stroke-linecap="round"
      stroke-linejoin="round"
    >
      <path d="M57 95Q54 128 26 116M84 94Q96 100 111 128" />
      <path fill="currentColor" d="M28 111q-9-8-14-4t5 13l9 6 5-10zM105 128l11-5q15-5 17 4t-22 9z" />
      <path d="M39 65Q18 61 13 86M108 70q21 8 31-19m-5 0 1-10m4 10 8-10m-5 14 10-4" />
      <path
        fill="var(--orb-pink)"
        stroke="none"
        d="M29 75C23 48 43 23 72 22s49 19 47 47-22 42-49 40S33 99 29 75Z"
      />
      <path fill="var(--orb-ultraviolet)" stroke="none" d="M34 54C38 22 66 9 93 24l8 11Q72 41 34 54Z" />
      <path d="M68 42q40-17 50-9" stroke="var(--orb-ultraviolet)" stroke-width="8" />
      <path stroke="var(--ink-strong)" d="M73 60v5m23-8v5M74 79q14 13 26-4" />
      <path d="M17 38 8 33m15-6-5-10m14 4 1-12" stroke-width="3" />
    </svg>
    """
  end

  defp section_title(%{level: level} = assigns) when level in 1..6 do
    ~H"""
    <.dynamic_tag tag_name={"h#{@level}"} id={@id} class="ds-design-section-title">
      {@title}
    </.dynamic_tag>
    """
  end

  defp section_title(_assigns) do
    raise ArgumentError, "section heading_level must be an integer from 1 through 6"
  end
end
