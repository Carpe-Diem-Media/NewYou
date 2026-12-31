if Mix.env() == :test do
  defmodule NewYouWeb.StudioLive do
    @moduledoc false
    use Phoenix.LiveView, log: false
    import NewYouWeb.Dashboard, only: [shell: 1]
    import NewYouWeb.Components.Design.Button, only: [primary_button: 1]
    alias NewYou.Programmes
    alias NewYouWeb.{PricingTransport, StudioCopy, StudioTransport}

    @impl true
    def mount(_, %{"studio_path" => path, "identity_locale" => locale} = session, socket) do
      socket =
        assign(socket,
          locale: locale,
          session: Map.take(session, ["pricing_credentials"]),
          path: path
        )

      case current(socket) do
        {:ok, copy, rows} when path == "/operations" or rows != [] ->
          {:ok, show(socket, copy, rows, nil, session["notice"])}

        _ ->
          {:ok, redirect(socket, to: StudioTransport.return_path(locale))}
      end
    end

    def mount(_, _, socket), do: {:ok, redirect(socket, to: StudioTransport.return_path(nil))}

    defp credentials(socket), do: PricingTransport.credentials(socket.assigns.session)

    defp current(socket), do: NewYou.Repo.without_query_telemetry(fn -> list(socket) end)

    defp list(socket) do
      with nil <- Application.get_env(:new_you, :restricted_account_entries),
           true <- NewYou.Identity.Studio.enabled?(),
           {:ok, copy} <- StudioCopy.fetch(socket.assigns.locale),
           %{} = credentials <- credentials(socket),
           {:ok, rows} <- Programmes.list_assigned(credentials) do
        {:ok, copy, rows}
      end
    end

    @impl true
    def handle_event(event, params, socket) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          with "/operations/studio" <- socket.assigns.path,
               {:ok, copy, [_ | _] = rows} <- list(socket),
               {"select", %{"id" => id}} <- {event, params},
               true <- Enum.any?(rows, &(&1.id == id)),
               {:ok, row} <- Programmes.read_assigned(credentials(socket), id) do
            refreshed = Enum.map(rows, fn item -> if item.id == id, do: row, else: item end)
            show(socket, copy, refreshed, row, nil)
          else
            _ -> clear(socket)
          end
        end)

      {:noreply, result}
    end

    defp show(socket, copy, rows, selected, status) do
      overview = socket.assigns.path == "/operations"

      links =
        cond do
          not overview -> [{copy.back, "hero-squares-2x2", "/operations"}]
          rows != [] -> [{copy.studio, "hero-book-open", "/operations/studio"}]
          true -> []
        end

      assign(socket,
        copy: copy,
        links: links,
        title: if(overview, do: copy.overview, else: copy.studio),
        display: StudioTransport.seal(if(overview, do: [], else: rows)),
        selected_id: selected && selected.id,
        status: status,
        request:
          selected &&
            StudioTransport.request(credentials(socket), socket.assigns.locale, selected.id)
      )
    end

    defp clear(socket) do
      case StudioCopy.fetch(socket.assigns.locale) do
        {:ok, copy} ->
          show(socket, copy, [], nil, nil)

        _ ->
          socket
          |> assign(
            display: StudioTransport.seal([]),
            selected_id: nil,
            request: nil,
            status: nil,
            copy: nil,
            links: []
          )
          |> redirect(to: StudioTransport.return_path(socket.assigns.locale))
      end
    end

    @impl true
    def render(assigns) do
      rows = StudioTransport.display(assigns.display)

      assigns =
        assign(assigns, rows: rows, selected: Enum.find(rows, &(&1.id == assigns.selected_id)))

      ~H"""
      <div id="studio-entry">
        <.shell
          :if={@copy}
          language={@locale}
          workspace={@copy.operations}
          title={@title}
          links={@links}
        >
          <section :if={@rows != []} class="desk__panel">
            <button
              :for={{row, index} <- Enum.with_index(@rows, 1)}
              type="button"
              class="desk__link block wrap-anywhere"
              aria-pressed={@selected_id == row.id}
              phx-click="select"
              phx-value-id={row.id}
            >
              {@copy.programme} {index} {row.working_name}
            </button>
          </section>
          <form
            :if={@selected}
            id={"rename-#{@selected.id}"}
            data-studio-rename
            method="post"
            action="/operations/studio"
            class="desk__panel grid"
          >
            <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
            <input type="hidden" name="request" value={@request} />
            <label for="working-name">{@copy.name}</label>
            <input
              id="working-name"
              class="min-w-0 w-full border rounded-design-xl p-design-base"
              name="working_name"
              value={@selected.working_name}
              maxlength="120"
              required
              autocomplete="off"
            />
            <.primary_button type="submit" adaptive>{@copy.change}</.primary_button>
          </form>
          <p role="status">{if @status, do: Map.fetch!(@copy, @status)}</p>
        </.shell>
      </div>
      """
    end
  end
end
