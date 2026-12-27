defmodule FP005Lab.Screens do
  @moduledoc "Test-only, synthetic participant and editorial screens."
  use Phoenix.Component

  def render(view) do
    %{view: view}
    |> page()
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  defp page(assigns) do
    ~H"""
    <!doctype html>
    <html lang={@view.locale}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>NewYou | FP005 lab</title>
        <style>
          * { box-sizing: border-box; }
          body { margin: 0; background: #f9f4f2; color: #141313; font: 16px/1.5 Inter, sans-serif; }
          .lab-header { background: #fff; border-bottom: 1px solid #e2ded9; }
          .lab-header-inner, main { width: min(1120px, calc(100% - 40px)); margin: auto; }
          .lab-header-inner { min-height: 76px; display: flex; align-items: center; justify-content: space-between; gap: 16px; flex-wrap: wrap; padding: 12px 0; }
          .brand { color: #0061ef; font-size: 26px; font-weight: 700; letter-spacing: -1px; }
          .brand small { color: #44423f; font-size: 12px; letter-spacing: 0; font-weight: 500; display: block; }
          .controls, .actions { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; }
          main { padding: 42px 0 64px; }
          .eyebrow { color: #0061ef; text-transform: uppercase; letter-spacing: .1em; font-size: 12px; font-weight: 700; }
          h1 { font-size: clamp(32px, 5vw, 52px); letter-spacing: -.03em; line-height: 1.08; margin: 8px 0 12px; }
          h2 { font-size: 24px; line-height: 1.3; letter-spacing: -.025em; margin: 0 0 10px; }
          h3 { font-size: 18px; margin: 0 0 8px; }
          p { margin: 0 0 14px; }
          .intro { color: #44423f; max-width: 62ch; }
          .layout { display: grid; grid-template-columns: minmax(0, 2fr) minmax(250px, 1fr); align-items: start; gap: 20px; margin-top: 30px; }
          .stack { display: grid; gap: 20px; }
          .card { background: #fff; border: 1px solid #e2ded9; border-radius: 16px; padding: 24px; min-width: 0; }
          .status { display: inline-block; background: #e9f1ff; color: #003f9d; border-radius: 99px; padding: 5px 12px; font-size: 14px; font-weight: 700; }
          .muted { color: #44423f; } .meta { color: #63605d; font-size: 14px; }
          .notice { margin-top: 24px; padding: 14px 18px; border-left: 4px solid #0061ef; background: #fff; border-radius: 8px; }
          .days { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 190px), 1fr)); gap: 12px; margin-top: 16px; }
          .day { background: #f9f4f2; border-radius: 12px; padding: 16px; overflow-wrap: anywhere; }
          summary { cursor: pointer; } summary:focus-visible { outline: 3px solid #0061ef; outline-offset: 2px; }
          ul { padding-left: 20px; margin: 8px 0; } li + li { margin-top: 4px; }
          button, select, input { font: inherit; } button { cursor: pointer; }
          button { border: 1px solid #0061ef; border-radius: 8px; background: #0061ef; color: white; font-weight: 700; padding: 10px 15px; }
          button.secondary { background: #fff; color: #004bbd; }
          button:hover { background: #0000ee; color: #fff; }
          button:focus-visible, input:focus-visible, select:focus-visible { outline: 3px solid #ffce00; outline-offset: 3px; }
          label { display: block; font-weight: 700; margin: 0 0 6px; }
          select, input[type=text] { width: 100%; border: 1px solid #63605d; border-radius: 8px; padding: 10px; background: #fff; color: #141313; }
          .field { margin: 16px 0; } .field:first-child { margin-top: 0; }
          .inline-form { display: flex; flex-wrap: wrap; gap: 10px; align-items: end; }
          .inline-form .field { flex: 1 1 180px; margin: 0; }
          .divider { border: 0; border-top: 1px solid #e2ded9; margin: 22px 0; }
          @media (max-width: 700px) { .layout { grid-template-columns: 1fr; } main { padding-top: 28px; } .card { padding: 20px; } }
          @media (prefers-reduced-motion: reduce) { *, *::before, *::after { scroll-behavior: auto !important; } }
        </style>
      </head>
      <body>
        <header class="lab-header">
          <div class="lab-header-inner">
            <div class="brand">
              NewYou <small>{t(@view, "Synthetic test lab", "Sintetiese toetslaboratorium")}</small>
            </div>
            <div class="controls">
              <.action
                :if={@view.role not in [:commerce, :nutrition]}
                view={@view}
                action="switch_locale"
                label={t(@view, "Afrikaans", "English")}
                secondary={true}
              />
              <.action
                :if={@view.role == :participant}
                view={@view}
                action="switch_unit"
                label={if @view.unit == :kj, do: "kcal", else: "kJ"}
                secondary={true}
              />
            </div>
          </div>
        </header>
        <main>
          <div class="eyebrow">{t(@view, "Test data only", "Slegs toetsdata")}</div>
          <h1 :if={@view.role == :commerce}>Synthetic settlement</h1>
          <section :if={@view.role == :commerce} class="card">
            <p>
              {Map.fetch!(
                %{
                  none: "No request pending",
                  refund_pending: "Plan refund requested",
                  settling: "Reconcile the pending correction",
                  refunded: "Correction acknowledged and right closed"
                },
                @view.status
              )}
            </p>
            <.action
              :if={@view.status in [:refund_pending, :settling]}
              view={@view}
              action="settle"
              label="Apply synthetic settlement"
            />
          </section>
          <section :if={@view.role == :safety} class="card">
            <h1>{t(@view, "Sample review", "Voorbeeldhersiening")}</h1>
            <p>
              {if @view.pending,
                do:
                  t(
                    @view,
                    "The participant needs a review before submitting again.",
                    "Hersiening is nodig voordat die deelnemer weer kan indien."
                  ),
                else: t(@view, "No review pending.", "Geen hersiening hangende nie.")}
            </p>
            <.action
              :if={@view.pending}
              view={@view}
              action="return_intake"
              label={t(@view, "Request updated information", "Versoek bygewerkte inligting")}
            />
          </section>
          <h1 :if={@view.role not in [:commerce, :safety, :nutrition]}>
            {if @view.role == :participant,
              do: t(@view, "Your sample plan", "Jou voorbeeldplan"),
              else: t(@view, "Content workshop", "Inhoudswerkswinkel")}
          </h1>
          <p :if={@view.role not in [:commerce, :safety, :nutrition]} class="intro">
            {if @view.role == :participant,
              do:
                t(
                  @view,
                  "Explore a sample journey using fictional choices and meals.",
                  "Verken 'n voorbeeldreis met denkbeeldige keuses en maaltye."
                ),
              else:
                t(
                  @view,
                  "Prepare and review a fictional bilingual content item.",
                  "Berei 'n denkbeeldige tweetalige inhouditem voor en hersien dit."
                )}
          </p>
          <div :if={@view.message} class="notice" role="status">{@view.message}</div>
          <FP005Lab.FoodConsole.panel :if={@view.role == :nutrition} view={@view} />
          <.participant :if={@view.role == :participant} view={@view} />
          <.editor :if={@view.role in [:editor, :reviewer, :publisher]} view={@view} />
        </main>
      </body>
    </html>
    """
  end

  defp participant(assigns) do
    ~H"""
    <div class="layout">
      <div class="stack">
        <section class="card" aria-labelledby="plan-heading">
          <img
            :if={Map.get(@view, :illustration)}
            src={@view.illustration}
            width="64"
            height="48"
            alt=""
          />
          <h2 id="plan-heading">{Map.get(@view, :title) || t(@view, "Your week", "Jou week")}</h2>
          <.action
            :if={Map.get(@view, :repair, false)}
            view={@view}
            action="repair"
            label={t(@view, "Use corrected edition", "Gebruik die reggestelde uitgawe")}
          />
          <p :if={@view.days == [] and @view.status in [:intake, :ready]} class="muted">
            {t(
              @view,
              "Your sample meals will appear here after you generate a plan.",
              "Jou voorbeeldmaaltye sal hier verskyn nadat jy 'n plan geskep het."
            )}
          </p>
          <div :if={@view.days != []} class="days">
            <article :for={day <- @view.days} class="day">
              <h3>{t(@view, "Day", "Dag")} {day.day}</h3>
              <ul>
                <li :for={{meal, index} <- Enum.with_index(day.meals)}>
                  <details :if={Map.has_key?(day, :methods)}>
                    <summary>{meal}</summary>
                    <span :if={Map.has_key?(day, :portions)}>{Enum.at(day.portions, index)}</span>
                    <p>{Enum.at(day.methods, index)}</p>
                  </details>
                  <span :if={not Map.has_key?(day, :methods)}>{meal}</span>
                </li>
              </ul>
              <p class="meta">{day.energy} {if @view.unit == :kj, do: "kJ", else: "kcal"}</p>
            </article>
          </div>
        </section>
        <details :if={Map.get(@view, :shopping)} class="card">
          <summary>{t(@view, "Shopping list", "Inkopielys")}</summary>
          <p>{@view.shopping}</p>
        </details>
        <details :for={week <- Map.get(@view, :previous, [])} class="card">
          <summary>{t(@view, "Previous plan", "Vorige plan")}</summary>
          <ol>
            <li :for={meals <- week}>{meals}</li>
          </ol>
        </details>
        <section
          :if={@view.status in [:active, :paused]}
          class="card"
          aria-labelledby="progress-heading"
        >
          <h2 id="progress-heading">{t(@view, "Check in", "Meld aan")}</h2>
          <p class="muted">
            {t(@view, "How is the sample plan going?", "Hoe gaan dit met die voorbeeldplan?")}
          </p>
          <form action="/" method="post" class="inline-form" data-action="progress">
            <input type="hidden" name="token" value={@view.token} /><input
              type="hidden"
              name="action"
              value="progress"
            />
            <div class="field">
              <label for="period">{t(@view, "Period", "Tydperk")}</label>
              <select id="period" name="period"><option value="daily">
                {t(@view, "Today", "Vandag")}
              </option><option value="weekly">{t(@view, "This week", "Hierdie week")}</option></select>
              <label for="rating">{t(@view, "Your check-in", "Jou terugvoer")}</label><select
                id="rating"
                name="rating"
              ><option value="good">{t(@view, "Going well", "Dit gaan goed")}</option><option value="hard">
                {t(@view, "Finding it hard", "Ek vind dit moeilik")}
              </option><option
                :if={@view.status == :active and Map.get(@view, :safety_update, false)}
                value="concern"
              >
                {t(
                  @view,
                  "Report a sample safety change",
                  "Meld ’n voorbeeldverandering in veiligheid aan"
                )}
              </option></select>
            </div>
            <button type="submit">{t(@view, "Save check-in", "Stoor terugvoer")}</button>
          </form>
          <ul>
            <li :for={entry <- Map.get(@view, :checkins, [])}>
              {if entry.period == :daily, do: t(@view, "Day", "Dag"), else: t(@view, "Week", "Week")}
              {List.last(String.split(entry.id, ":"))} · {rating(@view, entry.value)}
            </li>
          </ul>
          <p class="meta">{t(@view, "Check-ins", "Terugvoerinskrywings")}: {@view.entries}</p>
        </section>
      </div>
      <aside class="stack">
        <section class="card" aria-labelledby="status-heading">
          <h2 id="status-heading">{t(@view, "Journey status", "Reisstatus")}</h2>
          <p><span class="status">{status(@view)}</span></p>
          <div :if={@view.status == :wellness}>
            <p>
              {t(
                @view,
                "The sample decision offers general wellness only.",
                "Die toetsbesluit bied slegs algemene welstand."
              )}
              <span :if={!Map.get(@view, :bundle, false)}>
                {t(
                  @view,
                  "Keep the unused plan right or request a plan refund.",
                  "Behou die ongebruikte planreg of versoek terugbetaling."
                )}
                {t(
                  @view,
                  "Acknowledging starts a single 336-hour window. When time runs out without a choice, a refund is due. The test clock and settlement run separately.",
                  "Erkenning begin een tydperk van 336 uur. Sonder ’n keuse is terugbetaling by verstryking verskuldig. Die toetsklok en vereffening loop afsonderlik."
                )}
              </span>
            </p>
            <.action
              :if={not Map.get(@view, :bundle, false) and is_nil(Map.get(@view, :deadline))}
              view={@view}
              action="acknowledge"
              label={t(@view, "Acknowledge options", "Erken keuses")}
            />
            <p :if={Map.get(@view, :deadline)}>
              {t(@view, "Deadline", "Sperdatum")} {DateTime.from_unix!(@view.deadline)
              |> DateTime.to_iso8601()}
            </p>
          </div>
          <p :if={@view.status == :professional_review}>
            {t(
              @view,
              "Your sample is waiting for review. Your plan remains unused.",
              "Jou voorbeeld wag op hersiening. Jou plan bly ongebruik."
            )}
          </p>
          <p :if={@view.status == :incomplete}>
            {t(
              @view,
              "Choose a complete sample to continue.",
              "Kies ’n volledige voorbeeld om voort te gaan."
            )}
          </p>
          <p :if={@view.status == :intake and not is_nil(Map.get(@view, :draft))}>
            {t(
              @view,
              "Your saved choices are ready to review.",
              "Jou gestoorde keuses is gereed vir hersiening."
            )}
          </p>
          <form
            :if={@view.status in [:intake, :incomplete]}
            action="/"
            method="post"
            data-action="intake"
          >
            <input type="hidden" name="token" value={@view.token} /><input
              type="hidden"
              name="action"
              value="intake"
            />
            <div class="field">
              <label for="choice">{t(@view, "Choose a fictional case", "Kies ’n denkbeeldige geval")}</label>
              <select id="choice" name="choice">
                <option
                  :for={
                    {value, en, af} <- [
                      {"a", "A · Eligible", "A · Geskik"},
                      {"b", "B · General wellness", "B · Algemene welstand"},
                      {"c", "C · Review required", "C · Hersiening nodig"},
                      {"d", "D · Missing information", "D · Inligting ontbreek"}
                    ]
                  }
                  value={value}
                  selected={get_in(@view, [:draft, :choice]) == value}
                >
                  {t(@view, en, af)}
                </option>
              </select>
            </div>
            <label for="meals">{t(@view, "Meals per day", "Maaltye per dag")}</label>
            <select id="meals" name="meals"><option
              :for={n <- ["3", "4"]}
              value={n}
              selected={get_in(@view, [:draft, :meals]) == n}
            >
              {n}
            </option></select>
            <label for="exclude">{t(
              @view,
              "Exclude a sample ingredient",
              "Sluit ’n voorbeeldbestanddeel uit"
            )}</label>
            <select id="exclude" name="exclude">
              <option
                :for={
                  {value, en, af} <- [
                    {"", "None", "Geen"},
                    {"oats", "Oats", "Hawermout"},
                    {"yogurt", "Yogurt", "Jogurt"},
                    {"both", "Oats and yogurt", "Hawermout en jogurt"}
                  ]
                }
                value={value}
                selected={get_in(@view, [:draft, :excluded]) == value}
              >
                {t(@view, en, af)}
              </option>
            </select>
            <label for="stage">{t(@view, "Next step", "Volgende stap")}</label>
            <select id="stage" name="stage">
              <option value="submit">
                {t(@view, "Check the sample", "Kontroleer die voorbeeld")}
              </option>
              <option value="save">{t(@view, "Save for later", "Stoor vir later")}</option>
            </select>
            <button type="submit">{t(@view, "Save choice", "Stoor keuse")}</button>
          </form>
          <div class="actions">
            <.action
              :if={
                @view.status in [:ready, :delayed, :generation_error, :invalidated, :unfulfillable]
              }
              view={@view}
              action="revise"
              label={t(@view, "Change choices", "Verander keuses")}
              secondary={true}
            />
            <.action
              :if={@view.status == :active and Map.get(@view, :safety_update, false)}
              view={@view}
              action="safety_update"
              label={t(@view, "Simulate a safety change", "Simuleer ’n veiligheidsverandering")}
              secondary={true}
            />
            <.action
              :if={@view.status == :safety_hold and not @view.corrected}
              view={@view}
              action="correct_observation"
              label={t(@view, "Correct the sample observation", "Korrigeer die voorbeeldwaarneming")}
            />
            <.action
              :if={@view.status == :safety_hold and @view.corrected}
              view={@view}
              action="recheck"
              label={t(@view, "Run new fixture assessment", "Doen nuwe toetsassessering")}
            />
            <.action
              :if={@view.status == :wellness}
              view={@view}
              action="retain"
              label={t(@view, "Keep plan", "Behou plan")}
            />
            <.action
              :if={@view.status == :ready}
              view={@view}
              action="generate"
              label={t(@view, "Generate plan", "Skep plan")}
            />
            <.action
              :if={@view.status == :delivered}
              view={@view}
              action="activate"
              label={t(@view, "Start plan", "Begin plan")}
            />
            <.action
              :if={@view.status == :active}
              view={@view}
              action="pause"
              label={t(@view, "Pause plan", "Onderbreek plan")}
              secondary={true}
            />
            <.action
              :if={@view.status == :paused}
              view={@view}
              action="resume"
              label={t(@view, "Resume plan", "Hervat plan")}
            />
            <.action
              :if={
                @view.published and @view.status in [:delivered, :active, :paused] and
                  is_nil(Map.get(@view, :credit))
              }
              view={@view}
              action="reassess"
              label={
                t(
                  @view,
                  "Use sample reassessment and select profile B",
                  "Gebruik voorbeeldherevaluering en kies profiel B"
                )
              }
              secondary={true}
            />
            <.action
              :if={
                @view.published and @view.status in [:delivered, :active, :paused] and
                  is_map(Map.get(@view, :credit))
              }
              view={@view}
              action="regenerate"
              label={t(@view, "Regenerate plan", "Skep plan weer")}
              secondary={true}
            />
            <.action
              :if={
                @view.status in [
                  :ready,
                  :wellness,
                  :generating,
                  :delayed,
                  :generation_error,
                  :invalidated,
                  :unfulfillable
                ] and not Map.get(@view, :bundle, false)
              }
              view={@view}
              action="refund"
              label={t(@view, "Request refund", "Versoek terugbetaling")}
              secondary={true}
            />
          </div>
        </section>
        <section class="card">
          <h2>{t(@view, "About this lab", "Oor hierdie laboratorium")}</h2><p class="muted">
            {t(
              @view,
              "Everything shown here is fictional test data.",
              "Alles wat hier verskyn, is denkbeeldige toetsdata."
            )}
          </p>
        </section>
      </aside>
    </div>
    """
  end

  defp editor(assigns) do
    ~H"""
    <div class="layout">
      <section class="card" aria-labelledby="draft-heading">
        <h2 id="draft-heading">{t(@view, "Bilingual draft", "Tweetalige konsep")}</h2>
        <p class="muted">
          {t(
            @view,
            "Use fictional titles only. Save a revision before reviewing it.",
            "Gebruik slegs denkbeeldige titels. Stoor 'n weergawe voordat jy dit hersien."
          )}
        </p>
        <dl :if={@view.role != :editor}>
          <dt>English</dt><dd>{@view.draft.en}</dd>
          <dt>Afrikaans</dt><dd>{@view.draft.af}</dd>
        </dl>
        <form :if={@view.role == :editor} action="/" method="post" data-action="save">
          <input type="hidden" name="token" value={@view.token} /><input
            type="hidden"
            name="action"
            value="save"
          />
          <div class="field">
            <label for="en">English</label><input
              id="en"
              name="en"
              value={get_in(@view, [:draft, :en])}
              maxlength="120"
              type="text"
              required
            />
          </div>
          <div class="field">
            <label for="af">Afrikaans</label><input
              id="af"
              name="af"
              value={get_in(@view, [:draft, :af])}
              maxlength="120"
              type="text"
              required
            />
          </div>
          <button type="submit">{t(@view, "Save draft", "Stoor konsep")}</button>
        </form>
      </section>
      <aside class="card" aria-labelledby="review-heading">
        <h2 id="review-heading">{t(@view, "Review and publish", "Hersien en publiseer")}</h2>
        <p>{t(@view, "Revision", "Weergawe")}: {@view.revision}</p>
        <p>
          <span class="status">{if @view.published,
            do: t(@view, "Published", "Gepubliseer"),
            else: t(@view, "Not published", "Nie gepubliseer nie")}</span>
        </p>
        <p :if={Map.has_key?(@view, :approved_en)}>
          {t(@view, "Approved languages", "Goedgekeurde tale")} · {if @view.approved_en,
            do: "EN",
            else: "–"} / {if @view.approved_af, do: "AF", else: "–"}
        </p>
        <div :if={@view.role == :publisher}>
          <form
            :if={Map.get(@view, :target) != Map.get(@view, :current)}
            action="/"
            method="post"
            data-action="schedule"
          >
            <input type="hidden" name="token" value={@view.token} />
            <input type="hidden" name="action" value="schedule" />
            <label for="due">{t(@view, "Publish after (UTC)", "Publiseer ná (UTC)")}</label>
            <input type="datetime-local" id="due" name="utc" required />
            <button type="submit">{t(@view, "Schedule", "Skeduleer")}</button>
          </form>
          <div :if={Map.get(@view, :schedule) && !@view.schedule.applied}>
            <p>
              {@view.schedule.target} · {DateTime.from_unix!(@view.schedule.due)
              |> DateTime.to_iso8601()}
            </p>
            <.action
              view={@view}
              action="execute"
              label={t(@view, "Run scheduled release", "Voer geskeduleerde publikasie uit")}
            />
          </div>
        </div>
        <div class="actions">
          <.action
            :if={@view.role == :reviewer and Map.get(@view, :approved_en, false)}
            view={@view}
            action="revoke_en"
            label={t(@view, "Revoke English approval", "Herroep Engelse goedkeuring")}
            secondary={true}
          />
          <.action
            :if={@view.role == :reviewer and Map.get(@view, :approved_af, false)}
            view={@view}
            action="revoke_af"
            label={t(@view, "Revoke Afrikaans approval", "Herroep Afrikaanse goedkeuring")}
            secondary={true}
          />
          <.action
            :if={@view.role == :publisher and Map.get(@view, :media_allowed, false)}
            view={@view}
            action="revoke_media"
            label={t(@view, "Withdraw illustration", "Onttrek illustrasie")}
            secondary={true}
          />
          <.action
            :if={@view.role == :publisher and Map.get(@view, :media_allowed) == false}
            view={@view}
            action="restore_media"
            label={t(@view, "Restore illustration", "Herstel illustrasie")}
          />
          <.action
            :if={
              @view.role == :publisher and @view.published and
                Map.get(@view, :target) != Map.get(@view, :current)
            }
            view={@view}
            action="correct"
            label={t(@view, "Publish as correction", "Publiseer as regstelling")}
            secondary={true}
          />
          <.action
            :if={@view.role == :reviewer}
            view={@view}
            action="approve_en"
            label={t(@view, "Approve English", "Keur Engels goed")}
            secondary={true}
          />
          <.action
            :if={@view.role == :reviewer}
            view={@view}
            action="approve_af"
            label={t(@view, "Approve Afrikaans", "Keur Afrikaans goed")}
            secondary={true}
          />
          <.action
            :if={@view.role == :publisher}
            view={@view}
            action="publish"
            label={t(@view, "Publish", "Publiseer")}
          />
          <.action
            :if={@view.role == :publisher and @view.published}
            view={@view}
            action="withdraw"
            label={t(@view, "Withdraw", "Onttrek")}
            secondary={true}
          />
        </div>
      </aside>
    </div>
    """
  end

  attr :view, :map, required: true
  attr :action, :string, required: true
  attr :label, :string, required: true
  attr :secondary, :boolean, default: false

  defp action(assigns) do
    ~H"""
    <form action="/" method="post" data-action={@action}>
      <input type="hidden" name="token" value={@view.token} /><input
        type="hidden"
        name="action"
        value={@action}
      /><button type="submit" class={if @secondary, do: "secondary"}>{@label}</button>
    </form>
    """
  end

  defp t(%{locale: :af}, _en, af), do: af
  defp t(_, en, _af), do: en

  defp rating(view, "concern"),
    do: t(view, "Safety change reported", "Veiligheidsverandering aangemeld")

  defp rating(view, "good"), do: t(view, "Going well", "Dit gaan goed")
  defp rating(view, "hard"), do: t(view, "Finding it hard", "Ek vind dit moeilik")

  defp status(%{status: :invalidated} = view), do: status(%{view | status: :generation_error})

  defp status(view) do
    {en, af} =
      Map.fetch!(
        %{
          intake: {"Choose preferences", "Kies voorkeure"},
          incomplete: {"More information needed", "Meer inligting nodig"},
          professional_review: {"Waiting for review", "Wag op hersiening"},
          ready: {"Ready to generate", "Gereed om te skep"},
          generating: {"Preparing your plan", "Jou plan word voorberei"},
          delayed:
            {"Your plan is delayed. Your purchase is still available.",
             "Jou plan is vertraag. Jou aankoop is steeds beskikbaar."},
          generation_error:
            {"We couldn’t complete your plan. Your purchase is still available.",
             "Ons kon nie jou plan voltooi nie. Jou aankoop is steeds beskikbaar."},
          unfulfillable:
            {"No sample matches your choices. Your purchase is still available.",
             "Geen voorbeeld pas by jou keuses nie. Jou aankoop is steeds beskikbaar."},
          wellness: {"Choose how to continue", "Kies hoe om voort te gaan"},
          delivered: {"Plan ready", "Plan gereed"},
          active: {"Active", "Aktief"},
          paused: {"Paused", "Onderbreek"},
          safety_hold: {"Safety review needed", "Veiligheidshersiening nodig"},
          withdrawn: {"Withdrawn", "Onttrek"},
          settling: {"Processing refund", "Terugbetaling word verwerk"},
          refund_pending: {"Refund requested", "Terugbetaling aangevra"},
          refunded: {"Refunded", "Terugbetaal"}
        },
        view.status
      )

    t(view, en, af)
  end
end
