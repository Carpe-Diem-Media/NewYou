defmodule NewYouWeb.PasswordResetResultNavigationTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.{PasswordResetCopy, PasswordResetHTML}

  @locales [
    {"en", %{login: "Log in", request: "Request a new reset link"}},
    {"af",
     %{
       login: "Meld aan",
       request: "Vra ’n nuwe wagwoordskakel aan"
     }}
  ]

  test "generic unavailable remains neutral and offers only the approved localized new-link option" do
    for {locale, copy} <- @locales do
      page = result(locale, :unavailable)
      assert navigation(page) == [{"/password/reset?locale=#{locale}", copy.request}]

      assert_status(page, locale, :unavailable)
    end
  end

  test "uncertainty puts the existing login first, as the approved instructions say" do
    for {locale, copy} <- @locales do
      page = result(locale, :uncertain)

      assert navigation(page) == [
               {"/login?locale=#{locale}", copy.login},
               {"/password/reset?locale=#{locale}", copy.request}
             ]

      assert_status(page, locale, :uncertain)
    end
  end

  test "completion offers only fresh sign-in without automatic navigation" do
    for {locale, copy} <- @locales do
      page = result(locale, :complete)
      assert navigation(page) == [{"/login?locale=#{locale}", copy.login}]
      assert_status(page, locale, :complete)
    end
  end

  test "native result links stay grouped, touch sized, keyboard visible and free of actions" do
    for {locale, _} <- @locales, state <- [:complete, :uncertain, :unavailable] do
      page = result(locale, state)
      actions = LazyHTML.query(page, "#password-reset-result-actions")
      links = LazyHTML.query(actions, "a[href]")

      assert Enum.count(links) == if(state == :uncertain, do: 2, else: 1)
      assert ["grid", "justify-items-start"] -- classes(actions) == []

      for link <- links do
        assert "min-h-11" in classes(link)
        assert "focus-visible:outline-2" in classes(link)
      end

      assert Enum.empty?(
               LazyHTML.query(
                 page,
                 "form, input, script, [phx-click], [tabindex], meta[http-equiv]"
               )
             )
    end
  end

  defp result(locale, state) do
    prefix = copy_prefix(state)

    render_component(&PasswordResetHTML.confirmation_result/1, %{
      locale: locale,
      completed?: state == :complete,
      uncertain?: state == :uncertain,
      result_title: prefix <> ".title",
      result_body: prefix <> ".body"
    })
    |> LazyHTML.from_document()
  end

  defp navigation(page) do
    page
    |> LazyHTML.query("main a")
    |> Enum.map(fn link ->
      [href] = LazyHTML.attribute(link, "href")
      {href, String.trim(LazyHTML.text(link))}
    end)
  end

  defp assert_status(page, locale, state) do
    prefix = copy_prefix(state)

    assert LazyHTML.attribute(LazyHTML.query(page, "html"), "lang") == [locale]

    assert page |> LazyHTML.query("h1") |> LazyHTML.text() |> String.trim() ==
             PasswordResetCopy.text!(prefix <> ".title", locale, :well136)

    assert page |> LazyHTML.query("p[role=status]") |> LazyHTML.text() |> String.trim() ==
             PasswordResetCopy.text!(prefix <> ".body", locale, :well136)
  end

  defp classes(node), do: node |> LazyHTML.attribute("class") |> Enum.flat_map(&String.split/1)

  defp copy_prefix(:complete), do: "identity.password_reset.confirm.complete"
  defp copy_prefix(:uncertain), do: "identity.password_reset.uncertain"
  defp copy_prefix(:unavailable), do: "identity.password_reset.confirm.unavailable"
end
