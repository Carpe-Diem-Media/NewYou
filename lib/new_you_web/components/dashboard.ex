defmodule NewYouWeb.Dashboard do
  @moduledoc """
  Presentation primitives for NewYou workspaces. Callers supply visible
  destinations as {label, icon, href} tuples and own the page transport.
  Menu visibility grants no permission.
  """
  use NewYouWeb, :html
  import NewYouWeb.Components.Design.Icon

  attr :workspace, :string, required: true
  attr :title, :string, required: true
  attr :links, :list, required: true
  attr :patch_links, :boolean, default: false
  attr :language, :string, default: "en"
  attr :static_navigation, :boolean, default: false
  slot :badge
  slot :destinations
  slot :tools
  slot :inner_block, required: true

  def shell(assigns) do
    ~H"""
    <div class="desk" id="desk" lang={@language}>
      <a class="desk__skip" href="#workspace">{word(@language, "Skip to content", "Gaan na inhoud")}</a>
      <header class="desk__bar">
        <button
          :if={!@static_navigation}
          class="desk__toggle"
          aria-controls="destinations"
          aria-expanded="true"
          aria-label={word(@language, "Menu", "Kieslys")}
          phx-click={
            JS.toggle_attribute({"data-compact", "true"}, to: "#desk")
            |> JS.toggle_attribute({"aria-expanded", "true", "false"})
          }
        >
          <.design_icon name="hero-bars-3" />
        </button>
        <strong class="desk__brand">New<span>You</span></strong>
        <span class="desk__crumb">{@workspace} / {@title}</span>
        <span :if={@badge != []} class="desk__badge">{render_slot(@badge)}</span>
        <button
          :for={
            {theme, icon, label} <- [
              {"dark", "hero-moon", word(@language, "Dark", "Donker")},
              {"light", "hero-sun", word(@language, "Light", "Lig")}
            ]
          }
          :if={!@static_navigation}
          class="desk__theme"
          phx-click={JS.dispatch("phx:set-theme")}
          data-phx-theme={theme}
          aria-label={label}
        >
          <.design_icon name={icon} />
        </button>
      </header>
      <aside class="desk__rail" id="destinations">
        <nav aria-label={@workspace}>
          <.link
            :for={{label, icon, path} <- @links}
            patch={if @patch_links, do: path}
            href={unless @patch_links, do: path}
            title={label}
            aria-label={label}
            aria-current={label == @title && "page"}
          >
            <.design_icon name={icon} /><span>{label}</span>
          </.link>
          {render_slot(@destinations)}
        </nav>
      </aside>
      <main id="workspace" class="desk__main" tabindex="-1">
        <div class="desk__row">
          <div>
            <p class="desk__label">{@workspace}</p><h1>{@title}</h1>
          </div>
          {render_slot(@tools)}
        </div>
        {render_slot(@inner_block)}
      </main>
    </div>
    """
  end

  defp word("af", _, af), do: af
  defp word(_, en, _), do: en

  attr :items, :list, required: true

  def metrics(assigns) do
    ~H"""
    <dl class="desk__grid">
      <div :for={{name, value, note} <- @items} class="desk__panel">
        <dt>{name}</dt><dd><strong>{value}</strong><small>{note}</small></dd>
      </div>
    </dl>
    """
  end

  attr :title, :string, required: true
  attr :points, :list, required: true
  attr :max, :integer, required: true

  def chart(assigns) do
    ~H"""
    <figure class="desk__panel">
      <figcaption>{@title}</figcaption>
      <div class="desk__bars">
        <div :for={{label, value} <- @points}>
          <b>{value}</b><svg aria-hidden="true" viewBox="0 0 24 100" preserveAspectRatio="none"><rect x="0" y={100 - value * 100 / @max} width="24" height={value * 100 / @max} rx="3"/></svg>{label}
        </div>
      </div>
    </figure>
    """
  end

  attr :query, :string, default: ""
  attr :local_preview, :boolean, default: false
  attr :placeholder, :string, default: "Search"
  slot :inner_block

  def search(assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={if @local_preview, do: "div", else: "form"}
      id="queue-search"
      class="desk__row"
      phx-change={unless @local_preview, do: "search"}
      phx-submit={unless @local_preview, do: "search"}
    >
      <label class="desk__search">
        <.design_icon name="hero-magnifying-glass" />
        <input
          type="search"
          name={unless @local_preview, do: "q"}
          data-preview-search={@local_preview}
          value={@query}
          maxlength="80"
          placeholder={@placeholder}
          aria-label={@placeholder}
          phx-debounce={unless @local_preview, do: "150"}
        />
      </label>
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  attr :headings, :list, required: true
  attr :rows, :list, required: true
  attr :caption, :string, required: true
  attr :local_preview, :boolean, default: false

  def records(assigns) do
    ~H"""
    <p
      :if={@local_preview || @rows == []}
      role="status"
      data-preview-no-matches={@local_preview}
      hidden={@rows != []}
    >
      No matches. Try a different search or filter.
    </p>
    <div
      :if={@rows != []}
      class="desk__table"
      tabindex="0"
      role="region"
      aria-label={@caption}
      data-preview-results={@local_preview}
    >
      <table>
        <caption class="sr-only">{@caption}</caption>
        <thead>
          <tr>
            <th :for={heading <- @headings} scope="col">{heading}</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={{id, name, cells} <- @rows}>
            <th scope="row">
              <button class="desk__link" phx-click="inspect" phx-value-id={id}>{name}</button>
            </th>
            <td :for={cell <- cells}>{cell}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :close, :string, default: "Close"
  attr :preserve_open, :boolean, default: false
  slot :inner_block, required: true

  def drawer(assigns) do
    ~H"""
    <dialog
      id="detail"
      role="dialog"
      phx-hook="DashboardDetail"
      phx-mounted={if @preserve_open, do: JS.ignore_attributes("open")}
      aria-labelledby="detail-title"
      class="desk__drawer"
    >
      <div class="desk__row">
        <h2 id="detail-title">{@title}</h2>
        <button id="close-detail" autofocus aria-label={@close} phx-click="close"><.design_icon name="hero-x-mark" /></button>
      </div>
      {render_slot(@inner_block)}
    </dialog>
    """
  end
end
