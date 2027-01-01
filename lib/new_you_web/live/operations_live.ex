defmodule NewYouWeb.OperationsLive do
  @moduledoc "Read-only walkthrough of the operator workspace with a sample team selector."
  use NewYouWeb, :live_view
  import NewYouWeb.Dashboard
  alias NewYouWeb.OperationsSamples

  @pages [
    {:centre, "Command centre", "hero-squares-2x2"},
    {:participants, "Participants", "hero-users"},
    {:health, "Health profiles", "hero-heart"},
    {:food, "Food library", "hero-magnifying-glass"},
    {:recipes, "Recipe Studio", "hero-book-open"},
    {:nutrition, "Nutrition Studio", "hero-beaker"},
    {:plans, "Plan Studio", "hero-calendar-days"},
    {:safety, "Safety", "hero-shield-check"},
    {:care, "Professional care", "hero-chat-bubble-left-right"}
  ]
  @teams %{
    "All teams" => Enum.map(@pages, &elem(&1, 0)),
    "Nutrition team" => [:centre, :food, :recipes, :nutrition, :plans],
    "Care team" => [:centre, :participants, :health, :safety, :care]
  }
  @centre_queues %{
    "Nutrition team" => ["plans"],
    "Care team" => ["intake", "care"]
  }

  @impl true
  def mount(_, _, socket), do: {:ok, assign(socket, team: "All teams")}

  @impl true
  def handle_params(_, _, socket) do
    page = socket.assigns.live_action

    if page in @teams[socket.assigns.team] do
      {_, title, _} = List.keyfind(@pages, page, 0)
      {:noreply, assign(socket, page_title: title, filter: "All", detail: nil)}
    else
      {:noreply, push_patch(socket, to: "/dev/operations", replace: true)}
    end
  end

  @impl true
  def handle_event("team", %{"team" => team}, socket) when is_map_key(@teams, team) do
    {:noreply,
     socket
     |> assign(team: team, filter: "All", detail: nil)
     |> push_patch(to: "/dev/operations")}
  end

  def handle_event("filter", %{"filter" => filter}, socket)
      when filter in ["All", "Needs attention"], do: {:noreply, assign(socket, filter: filter)}

  def handle_event("inspect", %{"id" => id}, socket) do
    %{live_action: page, team: team, filter: filter} = socket.assigns
    {_, _, items} = scoped_page(page, team)
    detail = Enum.find(visible(items, filter), &(&1.id == id))
    {:noreply, assign(socket, detail: detail)}
  end

  def handle_event("close", _, socket), do: {:noreply, assign(socket, detail: nil)}

  defp scoped_page(:centre, team) when is_map_key(@centre_queues, team) do
    {description, headings, items} = OperationsSamples.page(:centre)
    ids = Map.fetch!(@centre_queues, team)
    {description, headings, Enum.filter(items, &(&1.id in ids))}
  end

  defp scoped_page(page, _team), do: OperationsSamples.page(page)

  defp visible(items, filter), do: Enum.filter(items, &(filter == "All" or &1.attention))

  defp path(:centre), do: "/dev/operations"
  defp path(page), do: "/dev/operations/#{page}"

  @impl true
  def render(assigns) do
    {description, headings, items} = scoped_page(assigns.live_action, assigns.team)

    links =
      for {page, title, icon} <- @pages,
          page in @teams[assigns.team],
          do: {title, icon, path(page)}

    rows = for item <- visible(items, assigns.filter), do: {item.id, item.name, item.cells}

    assigns =
      assign(assigns,
        links: links,
        rows: rows,
        description: description,
        headings: headings,
        attention: Enum.any?(items, & &1.attention),
        global_overview?: assigns.live_action == :centre and assigns.team == "All teams"
      )

    ~H"""
    <div
      id="dashboard-preview"
      data-live-socket="/dev/design-system/live"
      data-live-url={path(@live_action)}
    >
      <.shell patch_links workspace="Operations" title={@page_title} links={@links}>
        <:badge>Demo data</:badge>
        <:destinations>
          <a :if={@team == "All teams"} href="/dev/learn/studio">
            <.icon name="hero-academic-cap" class="size-5" /><span>Learning Studio</span>
          </a>
        </:destinations>
        <:tools>
          <div class="desk__tabs" role="group" aria-label="Preview team navigation">
            <button
              :for={team <- ["All teams", "Nutrition team", "Care team"]}
              aria-pressed={to_string(@team == team)}
              phx-click="team"
              phx-value-team={team}
            >{team}</button>
          </div>
        </:tools>
        <div class="desk__split">
          <section
            id={"operations-results-#{@live_action}-#{String.replace(@team, " ", "-")}"}
            class="desk__panel"
            phx-hook="DashboardPreviewSearch"
          >
            <h2>{@description}</h2>
            <.search local_preview placeholder={"Search " <> String.downcase(@page_title)}>
              <div :if={@attention} class="desk__tabs">
                <button
                  :for={filter <- ["All", "Needs attention"]}
                  type="button"
                  aria-pressed={to_string(filter == @filter)}
                  phx-click="filter"
                  phx-value-filter={filter}
                >{filter}</button>
              </div>
            </.search>
            <.records local_preview caption={@page_title} headings={@headings} rows={@rows} />
          </section>
          <NewYouWeb.BmiPreview.calculator :if={@live_action == :health} staff />
        </div>
        <div :if={@global_overview?} class="desk__split">
          <.metrics items={[
            {"Intake", "12", "Waiting for confirmation"},
            {"Meal plans", "38", "Delivered this week"},
            {"Care requests", "4", "Awaiting a response"}
          ]} />
          <.chart
            title="Plans delivered this week"
            max={10}
            points={[{"Mon", 6}, {"Tue", 8}, {"Wed", 5}, {"Thu", 10}, {"Fri", 9}]}
          />
        </div>
        <.drawer :if={@detail} title={@detail.name}>
          <dl>
            <div :for={{label, value} <- Enum.zip(tl(@headings), @detail.cells)} class="desk__row">
              <dt>{label}</dt><dd>{value}</dd>
            </div>
          </dl>
          <h2>{@detail.heading}</h2>
          <ol class="desk__steps">
            <li :for={step <- @detail.notes}>{step}</li>
          </ol>
        </.drawer>
      </.shell>
    </div>
    """
  end
end
