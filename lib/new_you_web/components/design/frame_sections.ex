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
    <section class="alpha-email" data-split={@split}>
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
    <article class="echo-plan" data-featured={@badge != nil}>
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
            Email address <input type="email" placeholder="you@example.com" required />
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

  attr :facebook, :string, default: "https://www.facebook.com/"
  attr :instagram, :string, default: "https://www.instagram.com/"
  attr :x, :string, default: "https://x.com/"

  def social_links(assigns) do
    ~H"""
    <div class="frame-social">
      <a href={@facebook} target="_blank" rel="noopener noreferrer" aria-label="Facebook">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <path
            fill="currentColor"
            d="M2 2h20v20h-7v-8h2.7l.4-3H15V9c0-1 .4-1.5 1.6-1.5H18V5h-2.5C13 5 12 6.5 12 9v2H9v3h3v8H2z"
          />
        </svg>
      </a>
      <a href={@instagram} target="_blank" rel="noopener noreferrer" aria-label="Instagram">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
          <rect x="3" y="3" width="18" height="18" rx="5" />
          <circle cx="12" cy="12" r="4" />
          <circle cx="17.5" cy="6.5" r=".5" />
        </svg>
      </a>
      <a href={@x} target="_blank" rel="noopener noreferrer" aria-label="X">
        <svg
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          stroke-width="1.8"
          aria-hidden="true"
        >
          <path d="M3 3h5l13 18h-5zM3 21l7.5-8.3M13.5 11 21 3" />
        </svg>
      </a>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :body, :string, required: true
  attr :action, :string, required: true
  attr :image, :string, default: nil

  def signup_example(assigns) do
    ~H"""
    <section class="site-register site-panel" id={@id} phx-hook="FrameFeedback">
      <img :if={@image} src={@image} alt="" />
      <div>
        <header>
          <h2>{@title}</h2><p>{@body}</p>
        </header>
        <form method="dialog" data-signup autocomplete="off">
          <small>Use sample details only. This preview creates no account.</small>
          <div>
            <label>First name<input required /></label><label>Surname<input required /></label>
          </div>
          <label>Email<input required type="email" /></label>
          <label>Password<input required type="password" autocomplete="new-password" /></label>
          <label>Language<select><option>English</option><option>Afrikaans</option></select></label>
          <label><input type="checkbox" required /> I am at least 18 years old</label>
          <label><input type="checkbox" required /> I accept the terms of use</label>
          <label><input type="checkbox" required /> I accept the privacy policy</label>
          <button class="frame-action">{@action}</button>
          <a href="#frame-login_bravo" class="site-link">Already registered? Log in</a>
        </form>
      </div>
    </section>
    """
  end

  attr :member, :boolean, default: false

  def frame_drawer(assigns) do
    links =
      if assigns.member do
        [
          {"today", "Today", "Vandag"},
          {"wellness_page", "Wellness", "Welstand"},
          {"progress_page", "My progress", "My vordering"},
          {"saved", "Saved", "Gestoor"},
          {"account_page", "Account", "Rekening"}
        ]
      else
        [
          {"home", "Home", "Tuis"},
          {"programme_page", "Programmes", "Programme"},
          {"journal_page", "Stories", "Stories"},
          {"events_page", "Events", "Geleenthede"},
          {"community_page", "Community", "Gemeenskap"}
        ]
      end

    assigns = assign(assigns, :links, [{"explore_page", "Explore", "Verken"} | links])

    ~H"""
    <details class="site-nav__drawer">
      <summary aria-label="Menu"><span></span><span></span><span></span></summary>
      <div class="site-nav__drawer-panel">
        <nav aria-label="Mobile navigation">
          <a :for={{id, en, af} <- @links} href={"#frame-" <> id} data-en={en} data-af={af}>{en}</a>
        </nav>
        <div :if={!@member} class="site-nav__drawer-actions">
          <a href="#frame-login_bravo" data-en="Log in" data-af="Meld aan">Log in</a>
          <a
            class="site-nav__cta"
            href="#frame-signup"
            data-en="Create account"
            data-af="Skep rekening"
          >Create account</a>
        </div>
        <.frame_language />
      </div>
    </details>
    """
  end

  def frame_language(assigns) do
    ~H"""
    <div class="site-nav__language" role="group" aria-label="Language">
      <button type="button" data-lang="en" aria-pressed="true">EN</button>
      <span>/</span>
      <button type="button" data-lang="af" aria-pressed="false">AF</button>
    </div>
    """
  end
end
