defmodule NewYouWeb.ParticipantLive do
  @moduledoc "Transient participant journey. All records and choices are local examples."
  use NewYouWeb, :live_view
  import NewYouWeb.Dashboard

  @pages [
    {:today, "Today", "Vandag", "hero-home"},
    {:week, "My week", "My week", "hero-calendar-days"},
    {:track, "Track", "Teken aan", "hero-plus-circle"},
    {:progress, "Progress", "Vordering", "hero-chart-bar"},
    {:health, "Health profile", "Gesondheidsprofiel", "hero-heart"},
    {:care, "My care", "My sorg", "hero-chat-bubble-left-right"}
  ]
  @days ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)
  @dae ~w(Maandag Dinsdag Woensdag Donderdag Vrydag Saterdag Sondag)

  @impl true
  def mount(_, _, socket) do
    {:ok,
     assign(socket,
       language: "en",
       day: 0,
       water: 2,
       detail: nil,
       guidance: :short,
       period: 7,
       energy: nil,
       checked: [],
       preference: false
     )}
  end

  @impl true
  def handle_params(_, _, socket) do
    title = page_title(socket.assigns.live_action, socket.assigns.language)
    {:noreply, assign(socket, detail: nil, page_title: title)}
  end

  @impl true
  def handle_event("language", _, socket) do
    language = translate(socket.assigns.language, "af", "en")
    title = page_title(socket.assigns.live_action, language)
    {:noreply, assign(socket, language: language, page_title: title)}
  end

  def handle_event("day", %{"day" => day}, %{assigns: %{live_action: :week}} = socket)
      when day in ~w(0 1 2 3 4 5 6),
      do: {:noreply, assign(socket, day: String.to_integer(day))}

  def handle_event("water", %{"change" => change}, %{assigns: %{live_action: page}} = socket)
      when page in [:today, :track] and change in ~w(add remove) do
    delta = if change == "add", do: 1, else: -1
    {:noreply, update(socket, :water, &max(&1 + delta, 0))}
  end

  def handle_event("energy", %{"value" => value}, %{assigns: %{live_action: :track}} = socket)
      when value in ~w(low steady high),
      do: {:noreply, assign(socket, energy: value)}

  def handle_event("style", _, %{assigns: %{live_action: :today}} = socket),
    do:
      {:noreply,
       update(socket, :guidance, fn style -> if style == :short, do: :steps, else: :short end)}

  def handle_event("period", _, %{assigns: %{live_action: :progress}} = socket),
    do: {:noreply, update(socket, :period, fn days -> if days == 7, do: 30, else: 7 end)}

  def handle_event("preference", _, %{assigns: %{live_action: :week}} = socket),
    do: {:noreply, update(socket, :preference, &(!&1))}

  def handle_event("open", %{"detail" => detail}, %{assigns: %{live_action: page}} = socket)
      when (page in [:today, :week] and detail == "shopping") or
             (page == :today and detail == "meal") or (page == :track and detail == "journal"),
      do: {:noreply, assign(socket, detail: detail)}

  def handle_event("close", _, socket), do: {:noreply, assign(socket, detail: nil)}

  def handle_event("check", %{"item" => id}, %{assigns: %{detail: "shopping"}} = socket)
      when id in ~w(0 1 2 3 4 5 6) do
    {:noreply,
     update(socket, :checked, fn ids ->
       if id in ids, do: List.delete(ids, id), else: [id | ids]
     end)}
  end

  # No other event can change the fictional state, open a drawer or crash this mount.
  def handle_event(_, _, socket), do: {:noreply, socket}

  @doc false
  def page_title(action, language) do
    {^action, en, af, _icon} = List.keyfind(@pages, action, 0)
    translate(language, en, af)
  end

  defp translate("af", _, af), do: af
  defp translate(_, en, _), do: en

  defp path(:today), do: "/dev/participant"
  defp path(page), do: "/dev/participant/#{page}"

  defp menu(t, day) do
    meals = [
      t.("Overnight oats with apple", "Hawermout met appel"),
      t.("Chicken and avocado bowl", "Hoender-en-avokadobak"),
      t.("Lentil and tomato salad", "Lensie-en-tamatieslaai")
    ]

    if rem(day, 2) == 0, do: meals, else: [hd(meals), List.last(meals), Enum.at(meals, 1)]
  end

  @impl true
  def render(assigns) do
    t = &translate(assigns.language, &1, &2)
    links = for {page, en, af, icon} <- @pages, do: {t.(en, af), icon, path(page)}

    assigns =
      assign(assigns,
        t: t,
        links: links,
        days: t.(@days, @dae),
        menu: menu(t, assigns.day)
      )

    ~H"""
    <div
      id="dashboard-preview"
      class="participant-preview"
      lang={@language}
      phx-hook=".ParticipantLanguage"
      data-live-socket="/dev/design-system/live"
      data-live-url={path(@live_action)}
    >
      <.shell
        patch_links
        workspace={@t.("My wellness", "My welstand")}
        title={@page_title}
        links={@links}
        language={@language}
      >
        <:badge>{@t.("Demo data", "Voorbeelddata")}</:badge>
        <:tools>
          <div class="desk__row">
            <button class="desk__link" phx-click="language" lang={@t.("af", "en")}>{@t.(
              "Afrikaans",
              "English"
            )}</button>
            <.primary_button
              :if={@live_action in [:today, :week]}
              phx-click="open"
              phx-value-detail="shopping"
            >
              {@t.("Shopping list", "Inkopielys")}
            </.primary_button>
          </div>
        </:tools>
        <%= case @live_action do %>
          <% :today -> %>
            <div class="desk__split">
              <section class="desk__panel">
                <img class="meal-photo" src="/images/guide/wellness-bowl.jpg" alt="" />
                <p class="desk__label">{@t.("Up next · Lunch", "Volgende · Middagete")}</p>
                <h2>{Enum.at(menu(@t, 0), 1)}</h2>
                <p>{@t.("One serving · 10 minutes", "Een porsie · 10 minute")}</p>
                <.primary_button phx-click="open" phx-value-detail="meal">{@t.(
                  "See recipe",
                  "Sien resep"
                )}</.primary_button>
                <p :if={@guidance == :short}>
                  {@t.(
                    "Pack lunch while you put breakfast away.",
                    "Pak middagete terwyl jy ontbyt opruim."
                  )}
                </p>
                <ol :if={@guidance == :steps} class="desk__steps">
                  <li>{@t.("Set out your lunch container.", "Sit jou kosblik reg.")}</li>
                  <li>
                    {@t.("Pack the bowl and refrigerate it.", "Pak die ete en hou dit in die yskas.")}
                  </li>
                </ol>
                <button phx-click="style" class="desk__link">{if @guidance == :short,
                  do: @t.("Show steps", "Wys stappe"),
                  else: @t.("Keep it short", "Hou dit kort")}</button>
              </section>
              <.water count={@water} t={@t} />
            </div>
            <section class="desk__panel">
              <h2>{@t.("Your check-in", "Jou terugvoer")}</h2>
              <div class="desk__row">
                <.link class="desk__link" patch="/dev/participant/track">{if @energy,
                  do: @t.("Update energy", "Werk energievlak by"),
                  else: @t.("How is your energy?", "Hoe voel jou energie?")}</.link>
                <.link class="desk__link" patch="/dev/participant/care">{@t.(
                  "Example care request · Awaiting reply",
                  "Voorbeeld-sorgversoek · Wag op antwoord"
                )}</.link>
              </div>
            </section>
          <% :week -> %>
            <section class="desk__panel">
              <div class="desk__tabs">
                <button
                  :for={{day, i} <- Enum.with_index(@days)}
                  phx-click="day"
                  phx-value-day={i}
                  aria-pressed={to_string(i == @day)}
                >{day}</button>
              </div>
              <h2>{Enum.at(@days, @day)}</h2>
              <ol id="participant-menu" class="desk__steps">
                <li :for={
                  {slot, meal} <-
                    Enum.zip(@t.(~w(Breakfast Lunch Dinner), ~w(Ontbyt Middagete Aandete)), @menu)
                }>
                  <small>{slot}</small><p>{meal}</p>
                </li>
              </ol>
              <button class="desk__link" phx-click="preference" aria-pressed={to_string(@preference)}>{@t.(
                "Prefer more variety at my next review",
                "Meer afwisseling by my volgende hersiening"
              )}</button>
              <p :if={@preference} role="status">
                {@t.(
                  "Preference saved for this preview. No review date yet. Your current meals stay the same.",
                  "Voorkeur vir hierdie voorskou gestoor. Geen hersieningsdatum is vasgestel nie. Jou huidige etes bly dieselfde."
                )}
              </p>
            </section>
          <% :track -> %>
            <div class="desk__grid">
              <.water count={@water} t={@t} />
              <section class="desk__panel">
                <h2>{@t.("Energy today", "Energie vandag")}</h2>
                <div class="desk__tabs">
                  <button
                    :for={
                      {value, label} <-
                        Enum.zip(
                          ~w(low steady high),
                          @t.(~w(Low Steady High), ~w(Laag Bestendig Hoog))
                        )
                    }
                    type="button"
                    value={value}
                    phx-click="energy"
                    phx-value-value={value}
                    aria-pressed={to_string(@energy == value)}
                  >{label}</button>
                </div>
                <button class="desk__link" phx-click="open" phx-value-detail="journal">{@t.(
                  "Private journal",
                  "Privaat dagboek"
                )}</button>
              </section>
            </div>
          <% :progress -> %>
            <p id="participant-progress-note">
              {@t.(
                "Illustrative history only. These examples do not change with your check-ins in this preview.",
                "Slegs voorbeeldgeskiedenis. Hierdie voorbeelde verander nie met jou terugvoer in hierdie voorskou nie."
              )}
            </p>
            <div class="desk__row">
              <h2>{@period} {@t.("days", "dae")}</h2>
              <button class="desk__link" phx-click="period">{if @period == 7, do: 30, else: 7} {@t.(
                "days",
                "dae"
              )}</button>
            </div>
            <.metrics items={[
              {@t.("Check-ins", "Terugvoer"), if(@period == 7, do: "5 / 7", else: "21 / 30"),
               @t.("Days recorded", "Dae aangeteken")},
              {@t.("Sleep", "Slaap"), if(@period == 7, do: "7 h", else: "7.5 h"),
               @t.("Average per night", "Gemiddeld per nag")}
            ]} />
            <.chart
              title={@t.("Energy · average out of five", "Energie · gemiddeld uit vyf")}
              max={5}
              points={
                if @period == 7,
                  do: Enum.zip(Enum.map(@days, &String.slice(&1, 0, 2)), [3, 4, 3, 4, 5, 4, 3]),
                  else: [{"1–7", 3}, {"8–14", 4}, {"15–21", 3}, {"22–30", 4}]
              }
            />
          <% :health -> %>
            <section id="participant-health" class="desk__panel">
              <h2>{@t.("Your information", "Jou inligting")}</h2>
              <p>
                {@t.(
                  "Sample profile only. No real health record is read or updated.",
                  "Slegs ’n voorbeeldprofiel. Geen werklike gesondheidsrekord word gelees of opgedateer nie."
                )}
              </p>
              <details :for={
                {label, value} <- [
                  {@t.("Goals", "Doelwitte"), @t.("Regular meals", "Gereelde etes")},
                  {@t.("Measurements", "Metings"),
                   @t.("No measurements yet", "Nog geen metings nie")},
                  {@t.("Health", "Gesondheid"), @t.("Intake received", "Inligting ontvang")},
                  {@t.("Routine", "Roetine"),
                   @t.("Prepare lunch ahead", "Berei middagete vooraf voor")}
                ]
              }>
                <summary class="desk__link">{label}</summary><p>{value}</p>
                <small>{@t.(
                  "Self-reported · 12 Dec · Unverified",
                  "Self aangemeld · 12 Des · Onbevestig"
                )}</small>
              </details>
            </section>
          <% :care -> %>
            <section id="participant-care" class="desk__panel">
              <h2>{@t.("Meal preparation", "Maaltydvoorbereiding")}</h2>
              <p>
                {@t.(
                  "Fictional care history only. Nothing has been shared with a real professional.",
                  "Slegs fiktiewe sorggeskiedenis. Niks is met ’n werklike professionele persoon gedeel nie."
                )}
              </p>
              <ol class="desk__steps">
                <li>
                  {@t.(
                    "In this example, a question and selected menu accompany a review.",
                    "In hierdie voorbeeld vergesel ’n vraag en gekose spyskaart ’n hersiening."
                  )}
                </li>
                <li>
                  {@t.(
                    "Example status: awaiting a professional reply. No further action needed.",
                    "Voorbeeldstatus: wag op ’n professionele antwoord. Jy hoef nou niks te doen nie."
                  )}
                </li>
              </ol>
              <p>{@t.("Your private journal is excluded.", "Jou privaat dagboek is uitgesluit.")}</p>
            </section>
        <% end %>
        <.drawer
          :if={@detail == "shopping"}
          preserve_open={true}
          title={@t.("Shopping list", "Inkopielys")}
          close={@t.("Close", "Sluit")}
        >
          <label
            :for={
              {item, i} <-
                Enum.with_index(
                  @t.(
                    ~w(Oats Apples Milk Chicken Avocados Lentils Tomatoes),
                    ~w(Hawermout Appels Melk Hoender Avokado’s Lensies Tamaties)
                  )
                )
            }
            class="desk__row"
          >
            {item}<input
              type="checkbox"
              checked={to_string(i) in @checked}
              phx-click="check"
              phx-value-item={i}
            />
          </label>
        </.drawer>
        <.drawer :if={@detail == "meal"} title={Enum.at(menu(@t, 0), 1)} close={@t.("Close", "Sluit")}>
          <p>
            {@t.(
              "120 g roasted chicken breast · 60 g avocado",
              "120 g geroosterde hoenderbors · 60 g avokado"
            )}
          </p>
          <p>
            {@t.(
              "Slice the avocado and serve with the cooked chicken.",
              "Sny die avokado en sit saam met die gaar hoender voor."
            )}
          </p>
        </.drawer>
        <.drawer
          :if={@detail == "journal"}
          title={@t.("Private journal", "Privaat dagboek")}
          close={@t.("Close", "Sluit")}
        >
          <p>
            {@t.(
              "Sample entry · Preparing lunch early made my afternoon easier.",
              "Voorbeeldinskrywing · My middag was makliker omdat ek vroeg kos gemaak het."
            )}
          </p>
          <p>
            {@t.(
              "Private sample only. Nothing is submitted or monitored.",
              "Slegs ’n private voorbeeld. Niks word ingedien of gemonitor nie."
            )}
          </p>
        </.drawer>
      </.shell>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".ParticipantLanguage">
        export default {
          mounted() { document.documentElement.lang = this.el.lang },
          updated() { document.documentElement.lang = this.el.lang },
        }
      </script>
    </div>
    """
  end

  defp water(assigns) do
    ~H"""
    <section class="desk__panel">
      <h2>{@t.("Water today", "Water vandag")}</h2>
      <div class="water-log" aria-hidden="true">
        <span :for={_ <- List.duplicate(:glass, min(@count, 12))} class="hero-beaker-solid"></span>
      </div>
      <p id="water" role="status">{@count} × 250 ml</p>
      <div class="desk__tabs">
        <button id="water-add" phx-click="water" phx-value-change="add">{@t.(
          "Add a glass",
          "Voeg ’n glas by"
        )}</button>
        <button :if={@count > 0} phx-click="water" phx-value-change="remove">{@t.(
          "Remove one",
          "Verwyder een"
        )}</button>
      </div>
    </section>
    """
  end
end
