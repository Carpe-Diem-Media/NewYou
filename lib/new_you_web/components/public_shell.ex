defmodule NewYouWeb.PublicShell do
  @moduledoc "Locale-aware public navigation and footer for eligible entry pages."
  use Phoenix.Component
  import NewYouWeb.Components.Design.Link

  attr :copy, :map, required: true
  attr :locale, :string, required: true
  attr :status, :any, required: true
  attr :register, :string, required: true
  attr :login, :string, required: true
  attr :legal, :boolean, required: true
  slot :inner_block, required: true

  def shell(assigns) do
    assigns =
      assign(
        assigns,
        :brand_label,
        String.replace(
          assigns.copy["public.shell.header.brand.home.aria_label"],
          "{{platform_name}}",
          NewYou.platform_name()
        )
      )

    ~H"""
    <div id="public-top" class="public-shell">
      <a href="#main" class="public-shell__skip">{@copy["shared.accessibility.skip"]}</a>
      <header class="site-nav public-shell__header">
        <div class="ds-container site-nav__bar">
          <.brand label={@brand_label} locale={@locale} />
          <button
            hidden
            type="button"
            id="menu-toggle"
            aria-expanded="false"
            aria-controls="public-menu"
            data-open={@copy["shared.accessibility.open_menu"]}
            data-close={@copy["shared.accessibility.close_menu"]}
          >
            {@copy["public.shell.header.menu.title"]}
          </button>
          <div id="public-menu" class="public-shell__menu">
            <nav aria-label={@copy["public.shell.header.main_navigation.label"]}>
              <a href={"/" <> @locale} aria-current="page">{@copy["shared.navigation.home"]}</a>
              <a href="#getting-started">{@copy["public.home.getting_started.title"]}</a>
              <a href="#faq">{@copy["public.home.faq.title"]}</a>
            </nav>
            <nav :if={@register || @login} aria-label={@copy["public.shell.header.account.title"]}>
              <.entries register={@register} login={@login} copy={@copy} />
            </nav>
          </div>
        </div>
        <div class="public-shell__language">
          <div class="ds-container">
            <.languages copy={@copy} locale={@locale} status={@status} />
          </div>
        </div>
        <div :if={@status == :unavailable} class="ds-container public-shell__retry" role="status">
          {@copy["public.shell.header.account.unavailable"]}
          <.text_link
            href={"/" <> @locale}
            data-checking={@copy["public.shell.header.account.checking"]}
          >
            {@copy["public.shell.header.account.retry.action"]}
          </.text_link>
        </div>
      </header>
      <main id="main" tabindex="-1">{render_slot(@inner_block)}</main>
      <footer class="site-footer public-shell__footer">
        <div class="ds-container">
          <div>
            <.brand label={@brand_label} locale={@locale} /><p>
              {@copy["public.shell.footer.tagline"]}
            </p>
          </div>
          <div :if={@register || @login}>
            <h2>{@copy["public.shell.footer.account.title"]}</h2>
            <.entries register={@register} login={@login} copy={@copy} />
          </div>
          <div>
            <h2>{@copy["public.shell.footer.legal.title"]}</h2>
            <p :if={@legal && @locale == "af"}>
              {@copy["public.shell.footer.legal.language_notice"]}
            </p>
            <p :for={doc <- ~w(terms privacy)}>
              <a :if={@legal} href={"/legal/" <> doc} hreflang="en">{@copy[
                "public.shell.footer.#{doc}.link"
              ]}</a>
              <span :if={!@legal}>{String.replace(
                @copy["public.shell.footer.legal.unavailable"],
                "{{document_name}}",
                @copy["public.shell.footer.#{doc}.link"]
              )}</span>
            </p>
          </div>
          <a href="#public-top">{@copy["public.shell.footer.back_to_top.action"]}
          <span aria-hidden="true">↑</span></a>
        </div>
      </footer>
    </div>
    """
  end

  defp entries(assigns) do
    ~H"""
    <a :if={@login} href={@login}>{@copy["shared.navigation.login"]}</a>
    <a :if={@register} class="public-shell__join" href={@register}>{@copy[
      "shared.navigation.create_account"
    ]}</a>
    """
  end

  defp brand(assigns) do
    ~H"""
    <a class="site-nav__brand" href={"/" <> @locale} aria-label={@label}>{NewYou.platform_name()}<i></i></a>
    """
  end

  defp languages(assigns) do
    assigns =
      assign(assigns, :languages, [
        {"af", assigns.copy["shared.language.afrikaans"]},
        {"en", assigns.copy["shared.language.english"]}
      ])

    ~H"""
    <div
      id="language-choice"
      role="group"
      aria-label={@copy["public.shell.header.language.label"]}
      data-owner={
        case @status do
          :public -> "local"
          :unavailable -> "unknown"
          _ -> "account"
        end
      }
      data-preference={
        case @status do
          {:ok, %{preferred_language: language}} -> language
          _ -> nil
        end
      }
      data-changing={@copy["public.shell.header.language.changing"]}
      data-failed={@copy["public.shell.header.language.failed"]}
      data-uncertain={@copy["public.shell.header.language.uncertain"]}
      data-unavailable={@copy["shared.language.required_unavailable"]}
    >
      <span id="language-help">{@copy["public.shell.header.language.help"]}</span>
      <span class="sr-only">{String.replace(
        @copy["public.shell.header.language.current.announcement"],
        "{{language_name}}",
        Map.new(@languages)[@locale]
      )}</span>
      <nav aria-label={@copy["shared.language.change"]}>
        <a
          :for={{code, name} <- @languages}
          href={"/" <> code}
          hreflang={code}
          lang={code}
          aria-current={if @locale == code, do: "page"}
        >{name}</a>
      </nav>
      <span role="status"></span>
      <button hidden type="button" id="language-retry">{@copy["shared.language.change"]}</button>
    </div>
    """
  end
end
