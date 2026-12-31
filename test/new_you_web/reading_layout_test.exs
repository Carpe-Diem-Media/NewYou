defmodule NewYouWeb.ReadingLayoutTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.Components.Design.Reading
  alias NewYouWeb.ReadingFixture

  test "the versioned reading layout places one plain-text paragraph after its heading" do
    assert {:ok, %{locale: "en"} = assigns} =
             ReadingFixture.resolve("en", "primary", ReadingFixture.approved_context())

    html = render_component(&Reading.reading/1, assigns)

    dom = LazyHTML.from_fragment(html)
    assert dom |> LazyHTML.query("article.ds-prose[lang=en] > h1 + p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> Enum.count() == 1

    assert dom |> LazyHTML.query("article > h1") |> LazyHTML.text() |> String.trim() ==
             assigns.heading

    assert dom |> LazyHTML.query("article > p") |> LazyHTML.text() |> String.trim() ==
             assigns.text
  end

  test "unsupported versions and locales withhold the reading" do
    assert {:ok, assigns} =
             ReadingFixture.resolve("en", "primary", ReadingFixture.approved_context())

    for invalid <- [
          %{assigns | version: "2"},
          %{assigns | locale: "unknown"},
          Map.put(assigns, :style, "unapproved"),
          %{assigns | text: ""}
        ] do
      assert String.trim(render_component(&Reading.reading/1, invalid)) == ""
    end
  end

  test "the renderer escapes text instead of interpreting markup" do
    html =
      render_component(&Reading.reading/1, %{
        version: "1",
        locale: "en",
        heading: "Example",
        text: "<script>unsafe</script> & text"
      })

    assert html =~ "&lt;script&gt;unsafe&lt;/script&gt; &amp; text"
    refute html =~ "<script>"
  end

  test "the same path accepts the alternate Afrikaans specimen" do
    assert {:ok, %{locale: "af"} = assigns} =
             ReadingFixture.resolve("af", "alternate", ReadingFixture.approved_context())

    html = render_component(&Reading.reading/1, assigns)

    dom = LazyHTML.from_fragment(html)
    assert dom |> LazyHTML.query("article.ds-prose[lang=af] > h1 + p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> Enum.count() == 1

    assert dom |> LazyHTML.query("article > h1") |> LazyHTML.text() |> String.trim() ==
             assigns.heading

    assert dom |> LazyHTML.query("article > p") |> LazyHTML.text() |> String.trim() ==
             assigns.text
  end
end
