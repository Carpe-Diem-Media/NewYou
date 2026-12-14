defmodule NewYouWeb.DashboardLive do
  @moduledoc "Development-only examples of the shared workspace and its display states."
  use NewYouWeb, :live_view
  import NewYouWeb.Dashboard

  @rows [
    {"oats", "Overnight oats", ["Breakfast", "Draft"]},
    {"bowl", "Roast vegetable bowl", ["Lunch", "In review"]}
  ]

  @impl true
  def mount(_, _, socket),
    do: {:ok, assign(socket, page_title: "Dashboard preview", q: "", mode: "Ready", detail: nil)}

  @impl true
  def handle_params(_, _, socket), do: {:noreply, socket}

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, assign(socket, q: q)}

  def handle_event("state", %{"mode" => mode}, socket) when mode in ~w(Ready Loading Error),
    do: {:noreply, assign(socket, mode: mode, q: "")}

  def handle_event("inspect", %{"id" => id}, socket),
    do: {:noreply, assign(socket, detail: List.keyfind(@rows, id, 0))}

  def handle_event("close", _, socket), do: {:noreply, assign(socket, detail: nil)}

  @impl true
  def render(assigns) do
    rows =
      Enum.filter(@rows, fn {_, name, _} ->
        String.contains?(String.downcase(name), String.downcase(assigns.q))
      end)

    assigns = assign(assigns, rows: rows)

    ~H"""
    <div
      id="dashboard-preview"
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/dashboard"
    >
      <.shell
        workspace="Component preview"
        title="Dashboard"
        links={[
          {"Dashboard", "hero-squares-2x2", "/dev/dashboard"},
          {"Layout library", "hero-rectangle-group", "/dev/frames"},
          {"Design guide", "hero-book-open", "/dev/design-system"}
        ]}
      >
        <:badge>Demo data</:badge>
        <.metrics items={[
          {"Recipes", "2", "Breakfast and lunch"},
          {"In review", "1", "Roast vegetable bowl"},
          {"Drafts", "1", "Overnight oats"}
        ]} />
        <div class="desk__split">
          <section class="desk__panel">
            <h2>Recipe queue</h2>
            <div class="desk__tabs">
              <button
                :for={mode <- ~w(Ready Loading Error)}
                aria-pressed={to_string(mode == @mode)}
                phx-click="state"
                phx-value-mode={mode}
              >{mode}</button>
            </div>
            <%= case @mode do %>
              <% "Ready" -> %>
                <.search query={@q} placeholder="Search recipes" />
                <.records headings={~w(Recipe Meal Status)} caption="Recipe queue" rows={@rows} />
              <% "Loading" -> %>
                <p role="status">Loading recipes…</p><progress aria-label="Loading recipes" />
              <% "Error" -> %>
                <p role="alert">Recipes could not be loaded.</p>
                <.primary_button phx-click="state" phx-value-mode="Ready">Try again</.primary_button>
            <% end %>
          </section>
          <.chart
            title="Reviews this week"
            max={6}
            points={[{"M", 3}, {"Tu", 5}, {"W", 2}, {"Th", 4}, {"F", 6}]}
          />
        </div>
        <.drawer :if={@detail} title={elem(@detail, 1)}>
          <ol class="desk__steps">
            <li :for={step <- elem(@detail, 2)}>{step}</li>
          </ol>
        </.drawer>
      </.shell>
    </div>
    """
  end
end
