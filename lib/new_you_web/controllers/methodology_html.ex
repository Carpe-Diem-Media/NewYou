if Mix.env() == :test do
  defmodule NewYouWeb.MethodologyHTML do
    @moduledoc false
    use NewYouWeb, :html
    import NewYouWeb.Components.Design.Button, only: [primary_button: 1, secondary_button: 1]

    def index(assigns) do
      ~H"""
      <.frame copy={@copy}>
        <a class="underline" href={other(@page_language)}>{@copy[
          "language." <> alternate(@page_language)
        ]}</a>
        <div class="flex flex-wrap gap-design-sm">
          <.action
            :for={{key, index} <- Enum.with_index(@scopes)}
            id={scope_id(@scopes, key, index)}
            path={@path}
            intent={@token.(key, :open, :open, @path)}
            label={@copy[scope_label(key.scope)]}
          />
        </div>
      </.frame>
      """
    end

    def unknown(assigns) do
      ~H"""
      <.frame copy={@copy}>
        <p role="alert">{@copy["status.unknown"]}</p>
        <.action id="recover" path={@path} intent={@recovery} label={@copy["status.refresh"]} />
      </.frame>
      """
    end

    def show(assigns) do
      current = fn action ->
        assigns.token.(assigns.key, assigns.view.target, action, assigns.path)
      end

      command = fn action ->
        target = NewYou.Temperament.Operator.recovery_target(assigns.view.target, action)
        recovery = assigns.token.(assigns.key, target, {:recover, action}, assigns.path)
        %{intent: current.(action), recovery: recovery}
      end

      assigns = Map.merge(assigns, %{current: current, command: command})

      ~H"""
      <.frame copy={@copy}>
        <nav class="flex flex-wrap items-center gap-design-base">
          <a class="underline" href={@path}>{@copy["review.title"]}</a>
          <.action
            id="language"
            path={other(@page_language)}
            intent={@token.(@key, @view.target, :open, other(@page_language))}
            label={@copy["language." <> alternate(@page_language)]}
          />
          <.action id="refresh" path={@path} intent={@current.(:open)} label={@copy["status.refresh"]} />
        </nav>
        <.form for={%{}} action={@path} id="recover" hidden>
          <input type="hidden" name="intent" />
          <.secondary_button type="submit">{@copy["status.refresh"]}</.secondary_button>
        </.form>
        <p :if={@status} role="alert">{@copy[@status]}</p>
        <p :if={!@view.target}>{@copy["status.no_versions"]}</p>
        <.action
          :if={!@view.target and @view.scope == :author}
          id="create"
          path={@path}
          {@command.({:create, Ecto.UUID.generate(), 1})}
          label={@copy["candidate.create"]}
        />
        <%= if @view.target do %>
          <section class="space-y-design-sm rounded-design-xl bg-design-surface p-design-base">
            <h2 class="text-design-heading-sm font-design-bold">
              {@copy["candidate.label"]} {@view.target.version}
            </h2>
            <dl>
              <dt>{@copy["version_identity.label"]}</dt><dd>{@view.target.id}</dd>
              <dt>{@copy["digest.label"]}</dt><dd id="digest">
                {@view.target.digest}
              </dd>
            </dl>
            <p>{@copy["candidate.immutable"]}</p>
            <div class="flex flex-wrap gap-design-sm">
              <.action
                :for={v <- @view.versions}
                :if={v != @view.target}
                id={"version-#{v.version}"}
                path={@path}
                intent={@token.(@key, v, :open, @path)}
                label={"#{@copy["candidate.open"]} #{v.version}"}
              />
              <.action
                :if={@view.scope == :author and @view.latest}
                id="successor"
                path={@path}
                {@command.({:create, Ecto.UUID.generate(), @view.target.version + 1})}
                label={@copy["candidate.successor"]}
              />
            </div>
          </section>
          <section class="space-y-design-sm">
            <h2 class="text-design-heading-sm font-design-bold">{@copy["review.title"]}</h2>
            <p>{@copy["review.scope_help"]}</p>
            <div
              :if={!@preview && @view.payload}
              class="rounded-design-xl bg-design-surface p-design-base"
            >
              <h3 class="font-design-bold">
                {@copy["candidate.label"]} {@view.target.version} · {@copy[
                  "language." <> @view.payload.locale
                ]}
              </h3>
              <.questions id="review-input" payload={@view.payload} copy={@copy} />
            </div>
            <dl>
              <div
                :for={{scope, {state, request}} <- @view.decisions}
                class="flex flex-wrap justify-between items-center gap-design-sm border-b border-design-hairline py-design-sm"
              >
                <dt class="font-design-bold">{@copy["review.#{scope}"]}</dt>
                <dd>{@copy["review.#{state}"]}</dd>
                <dd :if={
                  scope == @view.scope and @view.latest and @view.neutral and
                    @view.state == :unpublished and state != :approved
                }>
                  <.action
                    :if={state == :missing}
                    id="record"
                    path={@path}
                    {@command.({:record, Ecto.UUID.generate()})}
                    label={@copy["review.record"]}
                  />
                  <.action
                    :if={state == :recorded}
                    id="approve"
                    path={@path}
                    {@command.({:approve, request})}
                    label={@copy["review.approve"]}
                  />
                </dd>
              </div>
            </dl>
          </section>
          <section class="space-y-design-sm">
            <h2 class="text-design-heading-sm font-design-bold">{@copy["publication.title"]}</h2>
            <div role="status">
              <p :if={@view.state in [:eligible, :ineligible]}>{@copy["publication.published"]}</p>
              <strong>{@copy["publication.#{@view.state}"]}</strong>
            </div>
            <%= if @view.scope == :publish do %>
              <.action
                :if={@view.latest and @view.state == :unpublished and map_size(@view.reviews) == 5}
                id="publish"
                path={@path}
                {@command.({:publish, @view.reviews})}
                label={@copy["publication.publish"]}
              />
              <div :for={stage <- transitions(@view.state)} class="space-y-design-sm">
                <p>{@copy["publication.#{stage}_help"]}</p>
                <.action
                  id={to_string(stage)}
                  path={@path}
                  {@command.({stage, @view.reviews})}
                  label={@copy["publication.#{stage}"]}
                />
              </div>
            <% end %>
          </section>
          <section class="space-y-design-sm">
            <h2 class="text-design-heading-sm font-design-bold">{@copy["preview.title"]}</h2>
            <p>{@copy["language.label"]} · {@copy["language." <> @page_language]}</p>
            <p :if={!@view.preview}>{@copy["preview.unavailable"]}</p>
            <.action
              :if={@view.preview}
              id="preview-action"
              path={@path}
              intent={@current.(:preview)}
              label={@copy["preview.title"]}
            />
            <.questions
              :if={@preview && @view.payload}
              id="preview"
              payload={@view.payload}
              copy={@copy}
            />
          </section>
        <% end %>
      </.frame>
      """
    end

    defp questions(assigns) do
      ~H"""
      <div id={@id} lang={@payload.locale}>
        <div :for={question <- @payload.questions}>
          <h3>{@copy["preview.question"]} · {question["text"]}</h3>
          <p>{@copy["preview.answers"]}</p>
          <ol class="list-decimal pl-design-base">
            <li :for={{_, answer} <- Enum.sort(question["options"])}>{answer["text"]}</li>
          </ol>
        </div>
      </div>
      """
    end

    defp transitions(state) when state in [:eligible, :ineligible], do: [:retire, :withdraw]
    defp transitions(:retired), do: [:withdraw]
    defp transitions(_), do: []

    defp scope_id(scopes, key, i) do
      if Enum.count(scopes, &(&1.scope == key.scope)) == 1,
        do: "open-#{key.scope}",
        else: "open-#{key.scope}-#{i}"
    end

    defp scope_label(:publish), do: "publication.title"
    defp scope_label(:author), do: "candidate.label"
    defp scope_label(scope), do: "review.#{scope}"
    defp alternate("af"), do: "en"
    defp alternate("en"), do: "af"
    defp other(locale), do: "/operations/methodology/" <> alternate(locale)

    defp frame(assigns) do
      ~H"""
      <div class="min-h-screen bg-design-canvas text-design-ink font-design-sans">
        <main class="mx-auto max-w-3xl space-y-design-lg wrap-anywhere p-design-base">
          <header class="space-y-design-sm">
            <strong>{NewYou.platform_name()}</strong>
            <h1 class="text-design-heading-lg font-design-bold">{@copy["title"]}</h1>
            <p>{@copy["test_notice"]}</p>
          </header>
          {render_slot(@inner_block)}
          <p
            id="pending"
            data-methodology-pending
            data-unknown={@copy["status.unknown"]}
            role="status"
            hidden
          >
            {@copy["status.pending"]}
          </p>
        </main>
      </div>
      """
    end

    defp action(assigns) do
      ~H"""
      <.form for={%{}} action={@path} id={@id} data-methodology data-recovery={assigns[:recovery]}>
        <input type="hidden" name="intent" value={@intent} />
        <.secondary_button :if={@id in ["refresh", "language"]} type="submit">{@label}</.secondary_button>
        <.primary_button :if={@id not in ["refresh", "language"]} type="submit" adaptive>{@label}</.primary_button>
      </.form>
      """
    end
  end
end
