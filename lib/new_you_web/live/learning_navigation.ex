defmodule NewYouWeb.LearningNavigation do
  @moduledoc "Operations shell for authoring and a separate learner workspace."
  use NewYouWeb, :html
  alias NewYouWeb.Dashboard
  import NewYou.Learning.Text, only: [t: 3, learner_label: 1]

  def workspace(assigns) do
    active =
      case assigns.screen do
        item when item in ["editor", "schedule"] -> "studio"
        "manage" -> "editions"
        screen -> screen
      end

    pages = pages(assigns.lang)
    assigns = assign(assigns, pages: pages, active: active, match: List.keyfind(pages, active, 0))

    ~H"""
    <%= if @match do %>
      <Dashboard.shell
        workspace={t(@lang, "Learning Studio", "Leerateljee")}
        title={elem(@match, 2)}
        links={[]}
        language={@lang}
      >
        <:badge>{t(@lang, "Practice data only", "Slegs oefendata")}</:badge>
        <:destinations>
          <button
            :for={{key, icon, name} <- @pages}
            type="button"
            title={name}
            aria-label={name}
            phx-click="navigate"
            phx-value-screen={key}
            aria-current={if key == @active, do: "page"}
          >
            <.icon name={icon} class="size-5" /><span>{name}</span>
          </button>
          <button
            type="button"
            class="learning-return"
            phx-click="navigate"
            phx-value-screen="home"
            aria-label={t(@lang, "Learner view", "Leerderaansig")}
          >
            <.icon name="hero-academic-cap" class="size-5" /><span>{t(
              @lang,
              "Learner view",
              "Leerderaansig"
            )}</span>
          </button>
          <button
            type="button"
            phx-click="operations"
            aria-label={t(@lang, "Operations", "Bedrywighede")}
          >
            <.icon name="hero-arrow-left" class="size-5" /><span>{t(
              @lang,
              "Operations",
              "Bedrywighede"
            )}</span>
          </button>
        </:destinations>
        <:tools>
          <div class="learning-tools">
            <.controls person={@person} data={@data} lang={@lang} />
          </div>
        </:tools>
        {render_slot(@inner_block)}
      </Dashboard.shell>
    <% else %>
      <div class="learn-shell" lang={@lang}>
        <aside class="learn-nav learn-no-print">
          <button class="learn-logo" phx-click="navigate" phx-value-screen="home"><.icon
            name="hero-academic-cap-solid"
            class="size-8"
          />NewYou <span>Learn</span></button>
          <form id="learn-mobile-nav" phx-change="navigate">
            <select name="screen" aria-label={t(@lang, "Learning menu", "Leerkieslys")}>
              <option
                :if={@screen in ["path", "player", "certificate"]}
                selected
                disabled
                value=""
              >
                {t(@lang, "Menu", "Kieslys")}
              </option>
              <option :for={{key, _, name} <- links(@lang)} selected={@screen == key} value={key}>
                {name}
              </option>
            </select>
          </form>
          <nav aria-label={t(@lang, "Learning", "Leer")}>
            <button
              :for={{key, icon, name} <- links(@lang)}
              phx-click="navigate"
              phx-value-screen={key}
              aria-current={if @screen == key, do: "page"}
            >
              <.icon name={icon} class="size-5" />{name}
            </button>
          </nav>
          <div class="learn-dev">
            <strong>{t(@lang, "Practice workspace", "Oefenruimte")}</strong>
            <p>
              {t(
                @lang,
                "Use fictional learners and sample files only.",
                "Gebruik slegs fiktiewe leerders en voorbeeldlêers."
              )}
            </p>
          </div>
        </aside>
        <div class="learn-body">
          <header class="learn-top learn-no-print">
            <span class="learn-muted">{t(@lang, "Learning workspace", "Leerwerkruimte")}</span>
            <.controls person={@person} data={@data} lang={@lang} />
          </header>
          <main class="learn-content" id="workspace" tabindex="-1">{render_slot(@inner_block)}</main>
        </div>
      </div>
    <% end %>
    """
  end

  defp controls(assigns) do
    ~H"""
    <button
      class="learn-language"
      phx-click="language"
      lang={if @lang == "en", do: "af", else: "en"}
    ><.icon name="hero-language" class="size-5" />{if @lang == "en",
      do: "Afrikaans",
      else: "English"}</button>
    <% name_counts = Enum.frequencies_by(@data["people"], & &1["name"]) %>
    <div class="min-w-0">
      <form phx-change="person" id="learn-person">
        <span class="learn-avatar">{String.first(@person["name"])}</span>
        <select name="id" aria-label={t(@lang, "View as learner", "Kyk as leerder")}>
          <option
            :for={p <- @data["people"]}
            value={p["id"]}
            selected={@person["id"] == p["id"]}
          >
            {if name_counts[p["name"]] > 1, do: learner_label(p), else: p["name"]}
          </option>
        </select>
      </form>
      <p
        :if={name_counts[@person["name"]] > 1}
        class="learn-selected-email learn-muted"
      >
        {@person["email"]}
      </p>
    </div>
    """
  end

  defp pages(lang) do
    [
      {"overview", "hero-squares-2x2", t(lang, "Overview", "Oorsig")},
      {"studio", "hero-book-open", t(lang, "Courses", "Kursusse")},
      {"catalog", "hero-square-3-stack-3d", t(lang, "Component library", "Komponentbiblioteek")},
      {"quizzes", "hero-question-mark-circle", t(lang, "Quizzes", "Vasvrae")},
      {"awards", "hero-trophy", t(lang, "Certificates", "Sertifikate")},
      {"editions", "hero-calendar-days", t(lang, "Editions", "Uitgawes")},
      {"enrolments", "hero-user-group", t(lang, "Enrolments", "Inskrywings")},
      {"submissions", "hero-inbox", t(lang, "Submissions", "Indienings")},
      {"reports", "hero-chart-bar", t(lang, "Reports", "Verslae")}
    ]
  end

  defp links(lang) do
    [
      {"home", "hero-home", t(lang, "Today", "Vandag")},
      {"library", "hero-book-open", t(lang, "My learning", "My kursusse")},
      {"progress", "hero-chart-bar", t(lang, "Progress", "Vordering")},
      {"resources", "hero-bookmark", t(lang, "Saved lessons", "Gestoorde lesse")},
      {"certificates", "hero-trophy", t(lang, "Certificates", "Sertifikate")},
      {"overview", "hero-squares-2x2", t(lang, "Learning Studio", "Leerateljee")},
      {"studio", "hero-square-3-stack-3d", t(lang, "Creator Studio", "Skepperstudio")},
      {"manage", "hero-user-group", t(lang, "Manage", "Bestuur")}
    ]
  end
end
