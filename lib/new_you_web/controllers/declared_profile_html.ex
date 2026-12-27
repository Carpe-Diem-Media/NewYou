if Mix.env() == :test do
  defmodule NewYouWeb.DeclaredProfileHTML do
    @moduledoc false
    use NewYouWeb, :html

    import NewYouWeb.Components.Design.Button, only: [primary_button: 1]
    import NewYouWeb.Components.Design.Field, only: [design_fieldset: 1]

    def show(assigns) do
      ~H"""
      <.frame copy={@copy} locale={@page_language}>
        <h1 class="text-design-heading-lg font-design-bold">{@copy["title"]}</h1>
        <p :if={@error == "unconfirmed"} role="alert">
          {@copy["unconfirmed"]} <a class="underline" href={@path}>{@copy["shared.action.retry"]}</a>
        </p>
        <p>{@copy["intro"]}</p>
        <div class="space-y-design-sm text-design-ink-soft">
          <p>{@copy["difference"]}</p>
          <p>{@copy[if(@state.product == :bundle, do: "bundle", else: "plan_only")]}</p>
          <p>{@copy["later"]}</p>
        </div>
        <.summary :if={@state.current} copy={@copy} profile={@state.current} id="current">
          <h3 class="font-design-bold">{@copy["guidance"]}</h3>
          <p>{@copy["tip"]}</p>
          <.action
            path={@path <> "/continue"}
            id="continue"
            intent={@continue}
            label={@copy["shared.action.continue"]}
          />
        </.summary>
        <.summary :if={@state.saved} copy={@copy} profile={@state.saved} id="saved">
          <.action path={@path} id="choose" intent={@choose} label={@copy["choose"]} />
        </.summary>
        <.form
          for={%{}}
          action={@path}
          id="save"
          autocomplete="off"
          class="space-y-design-lg border-t border-design-hairline pt-design-lg"
        >
          <input type="hidden" name="intent" value={@save} />
          <.design_fieldset
            :for={
              {name, choices} <- [
                {"origin", ~w(self_reported book_derived)},
                {"primary", ~w(red yellow green blue)},
                {"secondary", ~w(red yellow green blue none)}
              ]
            }
            id={name}
            legend={@copy[name]}
            error={
              if @error == name,
                do: @copy[if(name == "secondary", do: "secondary_invalid", else: name <> "_required")]
            }
          >
            <div class="flex flex-wrap gap-x-design-lg">
              <label
                :for={option <- choices}
                class="flex items-center gap-design-sm py-design-sm cursor-pointer"
              >
                <input
                  type="radio"
                  name={name}
                  value={if option == "none", do: "", else: option}
                  required={name != "secondary"}
                  class="accent-design-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-design-primary"
                />
                {@copy[option]}
              </label>
            </div>
          </.design_fieldset>
          <div class="flex items-center gap-design-lg flex-wrap">
            <.primary_button type="submit" adaptive>{@copy["save"]}</.primary_button>
            <a href={@path <> "/pause"} class="underline">{@copy["shared.action.cancel"]}</a>
          </div>
        </.form>
      </.frame>
      """
    end

    def pause(assigns) do
      ~H"""
      <.frame copy={@copy} locale={@page_language}>
        <a href={@path} class="underline">{@copy["shared.action.resume"]}</a>
      </.frame>
      """
    end

    def handoff(assigns) do
      ~H"""
      <.frame copy={@copy} locale={@page_language}>
        <h1 class="text-design-heading-lg font-design-bold">{@copy["title"]}</h1>
        <.summary id="handoff" copy={@copy} profile={@current}>
          <a href={@path} class="underline">{@copy["shared.action.resume"]}</a>
        </.summary>
      </.frame>
      """
    end

    defp summary(assigns) do
      ~H"""
      <section
        id={@id}
        aria-labelledby={@id <> "-title"}
        class="space-y-design-base rounded-design-lg bg-design-surface p-design-lg"
      >
        <h2 id={@id <> "-title"} class="text-design-heading-sm font-design-bold">
          {@copy[if(@id == "saved", do: "saved", else: "current")]}
        </h2>
        <p>{@copy[to_string(@profile.origin)]}</p>
        <dl class="flex flex-wrap gap-design-lg">
          <div :for={key <- [:primary, :secondary]} :if={@profile[key]}>
            <dt class="text-design-ink-soft">{@copy[to_string(key)]}</dt>
            <dd class="font-design-bold">{@copy[to_string(@profile[key])]}</dd>
          </div>
        </dl>
        {render_slot(@inner_block)}
      </section>
      """
    end

    defp action(assigns) do
      ~H"""
      <.form for={%{}} action={@path} id={@id}>
        <input type="hidden" name="intent" value={@intent} />
        <.primary_button type="submit" adaptive>{@label}</.primary_button>
      </.form>
      """
    end

    defp frame(assigns) do
      ~H"""
      <div class="min-h-screen bg-design-canvas font-design-sans text-design-ink">
        <header class="bg-design-surface border-b border-design-hairline">
          <div class="mx-auto flex wrap-anywhere max-w-3xl items-center justify-between gap-design-sm flex-wrap p-design-base">
            <strong class="text-design-heading-sm">{NewYou.platform_name()}</strong>
            <nav aria-label={@copy["shared.language.change"]}>
              <a
                class="underline py-design-sm"
                href={if @locale == "en", do: "/temperament/af", else: "/temperament/en"}
              >
                {@copy[
                  if(@locale == "en", do: "shared.language.afrikaans", else: "shared.language.english")
                ]}
              </a>
            </nav>
          </div>
        </header>
        <main class="mx-auto max-w-3xl space-y-design-lg px-design-base py-design-lg wrap-anywhere">
          {render_slot(@inner_block)}
        </main>
      </div>
      """
    end
  end
end
