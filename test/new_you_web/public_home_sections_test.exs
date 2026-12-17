defmodule NewYouWeb.PublicHomeSectionsTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest

  alias NewYouWeb.PublicHomeSections

  defp copy do
    keys =
      ~w(hero.eyebrow hero.title hero.body hero.explore.action whole_person.title whole_person.body pillars.self.title pillars.self.body pillars.everyday.title pillars.everyday.body pillars.restart.title pillars.restart.body temperament.title temperament.body faith.title faith.body getting_started.title getting_started.body getting_started.language.title getting_started.language.body getting_started.explore.title getting_started.explore.body getting_started.account.title getting_started.account.body account_access.notice faq.title faq.audience.question faq.audience.answer faq.browse.question faq.browse.answer closing.title closing.body availability.registration.title availability.registration.body)

    Map.new(keys, fn key -> {"public.home." <> key, "copy " <> key} end)
    |> Map.put("shared.navigation.create_account", "Create account")
  end

  test "renders the complete page outline and native FAQ without unsupported care content" do
    html =
      render_component(&PublicHomeSections.page/1,
        copy: copy(),
        locale: "en",
        register: "/register?locale=en"
      )

    dom = LazyHTML.from_fragment(html)
    assert Enum.count(LazyHTML.query(dom, "h1")) == 1
    assert Enum.count(LazyHTML.query(dom, "#faq details > summary")) == 2
    assert html =~ "copy temperament.body"
    assert html =~ "copy faith.body"
    assert html =~ "copy account_access.notice"
    assert html =~ "copy closing.body"
    assert html =~ ~s(href="#approach")
    assert html =~ ~s(href="/register?locale=en")
    refute html =~ "faq.care"
  end

  test "keeps closing content and shows truthful availability when registration is unavailable" do
    html =
      render_component(&PublicHomeSections.page/1,
        copy: copy(),
        locale: "af",
        register: nil,
        registration_unavailable: true
      )

    assert html =~ "copy closing.title"
    assert html =~ "copy closing.body"
    assert html =~ "copy availability.registration.title"
    assert html =~ "copy availability.registration.body"
    refute html =~ "Create account"
    refute html =~ "/register"
  end
end
