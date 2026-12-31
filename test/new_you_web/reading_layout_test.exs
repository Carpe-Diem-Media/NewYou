defmodule NewYouWeb.ReadingLayoutTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.Components.Design.Reading

  test "the versioned reading layout places one plain-text paragraph after its heading" do
    html =
      render_component(&Reading.reading/1, %{
        version: "1",
        locale: "en",
        heading: "English content example",
        text:
          "Paragraphs share a readable measure and one spacing rhythm. Headings introduce a larger pause."
      })

    dom = LazyHTML.from_fragment(html)
    assert dom |> LazyHTML.query("article.ds-prose[lang=en] > h1 + p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> LazyHTML.text() =~ "Paragraphs share"
  end

  test "unsupported versions and locales withhold the reading" do
    assigns = %{
      version: "1",
      locale: "en",
      heading: "English content example",
      text:
        "Paragraphs share a readable measure and one spacing rhythm. Headings introduce a larger pause."
    }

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
    html =
      render_component(&Reading.reading/1, %{
        version: "1",
        locale: "af",
        heading: "Afrikaanse inhoudsvoorbeeld",
        text:
          "Langer inhoud moet leesbaar bly wanneer teks vergroot of die beskikbare ruimte nouer word."
      })

    dom = LazyHTML.from_fragment(html)
    assert dom |> LazyHTML.query("article.ds-prose[lang=af] > h1 + p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> Enum.count() == 1
    assert dom |> LazyHTML.query("article > p") |> LazyHTML.text() =~ "Langer inhoud"
  end
end
