defmodule NewYouWeb.PublicHomeSections do
  @moduledoc "The public homepage's localized content sections."
  use Phoenix.Component

  import NewYouWeb.Components.Design.Link, only: [text_link: 1]
  import NewYouWeb.Components.Design.PhotoSections, only: [faq: 1]
  import NewYouWeb.Components.Design.Section, only: [split_hero: 1, feature_grid: 1]

  attr :copy, :map, required: true
  attr :locale, :string, required: true, values: ~w(en af)
  attr :register, :string, default: nil
  attr :registration_unavailable, :boolean, default: false

  def page(assigns) do
    ~H"""
    <div class="public-home" lang={@locale}>
      <div class="public-home__hero">
        <.split_hero
          id="home-hero"
          title={@copy["public.home.hero.title"]}
          heading_level={1}
          media_position="end"
        >
          <:body>
            <p class="public-home__eyebrow">{@copy["public.home.hero.eyebrow"]}</p>
            <p>{@copy["public.home.hero.body"]}</p>
          </:body>
          <:actions>
            <.text_link href="#approach">{@copy["public.home.hero.explore.action"]}</.text_link>
          </:actions>
          <:media>
            <img src="/images/guide/wellness-breakfast.jpg" alt="" />
          </:media>
        </.split_hero>
      </div>

      <div class="public-home__approach">
        <.feature_grid id="approach" title={@copy["public.home.whole_person.title"]}>
          <:body>
            <p>{@copy["public.home.whole_person.body"]}</p>
          </:body>
          <:item :for={pillar <- ~w(self everyday restart)}>
            <article class="public-home__pillar">
              <h3>{@copy["public.home.pillars.#{pillar}.title"]}</h3>
              <p>{@copy["public.home.pillars.#{pillar}.body"]}</p>
            </article>
          </:item>
        </.feature_grid>
      </div>

      <div class="public-home__temperament">
        <.split_hero id="temperament" title={@copy["public.home.temperament.title"]}>
          <:body>
            <p>{@copy["public.home.temperament.body"]}</p>
          </:body>
          <:media><img src="/images/guide/wellness-walk.jpg" alt="" loading="lazy" /></:media>
        </.split_hero>
      </div>

      <section class="public-home__faith" aria-labelledby="faith-title">
        <div>
          <h2 id="faith-title">{@copy["public.home.faith.title"]}</h2>
          <p>{@copy["public.home.faith.body"]}</p>
        </div>
      </section>

      <section
        id="getting-started"
        class="public-home__started"
        aria-labelledby="getting-started-title"
      >
        <div class="public-home__started-intro">
          <h2 id="getting-started-title">{@copy["public.home.getting_started.title"]}</h2>
          <p>{@copy["public.home.getting_started.body"]}</p>
        </div>
        <ol class="public-home__steps">
          <li :for={{step, number} <- Enum.with_index(~w(language explore account), 1)}>
            <span aria-hidden="true">{String.pad_leading(Integer.to_string(number), 2, "0")}</span>
            <div>
              <h3>{@copy["public.home.getting_started.#{step}.title"]}</h3>
              <p>{@copy["public.home.getting_started.#{step}.body"]}</p>
            </div>
          </li>
        </ol>
        <p class="public-home__notice">{@copy["public.home.account_access.notice"]}</p>
      </section>

      <div class="public-home__faq">
        <.faq id="faq" title={@copy["public.home.faq.title"]}>
          <:item
            :for={item <- ~w(audience browse)}
            question={@copy["public.home.faq.#{item}.question"]}
          >
            <p>{@copy["public.home.faq.#{item}.answer"]}</p>
          </:item>
        </.faq>
      </div>

      <section class="public-home__closing" aria-labelledby="closing-title">
        <div>
          <h2 id="closing-title">{@copy["public.home.closing.title"]}</h2>
          <p>{@copy["public.home.closing.body"]}</p>
          <.text_link :if={@register} href={@register}>{@copy["shared.navigation.create_account"]}</.text_link>
          <div :if={@registration_unavailable} class="public-home__availability">
            <h3>{@copy["public.home.availability.registration.title"]}</h3>
            <p>{@copy["public.home.availability.registration.body"]}</p>
          </div>
        </div>
      </section>
    </div>
    """
  end
end
