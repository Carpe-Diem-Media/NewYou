defmodule NewYouWeb.ReadingFixtureTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.Components.Design.Reading
  alias NewYouWeb.ReadingFixture

  test "both approved pairs are available only within the isolated example" do
    for locale <- ~w(en af), variant <- ~w(primary alternate) do
      assert {:ok, %{locale: ^locale, heading: heading, text: text, version: "1"}} =
               ReadingFixture.resolve(locale, variant, ReadingFixture.approved_context())

      assert byte_size(heading) > 0
      assert byte_size(text) > 0
    end
  end

  test "isolated browser pages use the checked fixture and withhold withdrawn content" do
    context = ReadingFixture.approved_context()

    pages =
      for locale <- ~w(en af), variant <- ~w(primary alternate), into: %{} do
        assert {:ok, assigns} = ReadingFixture.resolve(locale, variant, context)
        {{locale, variant}, render_component(&Reading.reading/1, assigns)}
      end

    assert :withheld = ReadingFixture.resolve("en", "primary", %{context | withdrawn: true})

    if directory = System.get_env("READING_BROWSER_DIR") do
      css = Path.expand("priv/static/assets/css/app.css")
      assert File.regular?(css)

      for {{locale, variant}, content} <- pages do
        document = """
        <!doctype html><html lang="#{locale}"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <link rel="stylesheet" href="file://#{css}"></head><body>
        <nav><a href="en-#{variant}.html">EN</a> <a href="af-#{variant}.html">AF</a></nav>
        <main>#{content}</main></body></html>
        """

        File.write!(Path.join(directory, "#{locale}-#{variant}.html"), document)
      end

      File.write!(Path.join(directory, "withdrawn.html"), "<!doctype html><main></main>")
    end
  end

  test "any source or permission uncertainty withholds both languages" do
    context = ReadingFixture.approved_context()

    for invalid <- [
          %{context | reviewed: false},
          %{context | permitted: false},
          %{context | rights: false},
          %{context | locale_reviewed: false},
          %{context | available: false},
          %{context | withdrawn: true},
          %{context | scope: :other},
          %{context | source_hash: "changed"},
          %{context | pair_hashes: %{}},
          %{context | placement: :other}
        ],
        locale <- ~w(en af) do
      assert :withheld = ReadingFixture.resolve(locale, "primary", invalid)
    end

    assert :withheld = ReadingFixture.resolve("other", "primary", context)
    assert :withheld = ReadingFixture.resolve("en", "other", context)
  end
end
