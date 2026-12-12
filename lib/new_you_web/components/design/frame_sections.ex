defmodule NewYouWeb.Components.Design.FrameSections do
  @moduledoc "Shared building blocks for the editable frame library."
  use Phoenix.Component

  attr :id, :string, required: true
  attr :split, :boolean, default: false
  attr :label, :string, required: true
  attr :title, :string, required: true
  attr :body, :string, required: true
  attr :action, :string, required: true
  attr :privacy, :string, required: true

  def alpha_email_section(assigns) do
    ~H"""
    <section class={["alpha-email", @split && "alpha-email--split"]}>
      <header class="trail-copy">
        <p class="trail-copy__label">{@label}</p>
        <h2>{@title}</h2>
      </header>
      <div class="alpha-email__content">
        <p>{@body}</p>
        <form id={@id} phx-hook="EmailPreview" method="dialog">
          <label>
            <span class="sr-only">Email address</span>
            <input type="email" placeholder="Your email address" autocomplete="email" required />
          </label>
          <button type="submit">{@action}</button>
          <p role="status"></p>
        </form>
        <details>
          <summary>Privacy policy</summary>
          <p>{@privacy}</p>
        </details>
      </div>
    </section>
    """
  end

  attr :name, :string, required: true
  attr :monthly, :string, required: true
  attr :yearly, :string, required: true
  attr :badge, :string, default: nil
  attr :action, :string, required: true
  attr :href, :string, required: true
  attr :includes, :string, required: true
  slot :feature, required: true

  def echo_plan(assigns) do
    ~H"""
    <article class={["echo-plan", @badge && "echo-plan--featured"]}>
      <header>
        <span :if={@badge} class="echo-plan__badge">{@badge}</span>
        <h3>{@name}</h3>
        <p class="echo-plan__monthly"><strong>{@monthly}</strong> / month</p>
        <p class="echo-plan__yearly"><strong>{@yearly}</strong> / year</p>
        <a href={@href}>{@action}</a>
      </header>
      <p>{@includes}</p>
      <ul>
        <li :for={feature <- @feature}>{render_slot(feature)}</li>
      </ul>
    </article>
    """
  end

  attr :id, :string, required: true
  attr :mode, :atom, values: [:login, :lost, :reset], required: true
  attr :brand, :string, required: true
  attr :image, :string, required: true
  attr :body, :string, required: true
  attr :title, :string, required: true
  attr :action, :string, required: true

  def bravo_account(assigns) do
    ~H"""
    <section id={@id} class="bravo-account">
      <img src={@image} alt="" />
      <div class="bravo-account__panel">
        <header>
          <strong>{@brand}</strong>
          <p>{@body}</p>
        </header>
        <form
          id={@id <> "-preview"}
          method="dialog"
          autocomplete="off"
          phx-hook="AccountPreview"
          data-mode={@mode}
        >
          <h2>{@title}</h2>
          <small>Preview only. Use sample details.</small>
          <label :if={@mode != :reset}>
            Email address <input type="email" placeholder="walker@example.com" required />
          </label>
          <label :if={@mode != :lost}>
            {if @mode == :reset, do: "New password", else: "Password"}
            <input type="password" autocomplete="new-password" required />
          </label>
          <label :if={@mode == :login} class="bravo-account__remember">
            <input type="checkbox" /> Remember me
          </label>
          <button class="frame-action" type="submit">{@action}</button>
          <p role="status"></p>
          <a :if={@mode == :login} href="#bravo-lost">Forgot your password?</a>
          <a :if={@mode != :login} href="#bravo-login">Back to login</a>
        </form>
      </div>
    </section>
    """
  end
end
