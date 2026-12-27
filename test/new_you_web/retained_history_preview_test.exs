defmodule NewYouWeb.RetainedHistoryPreviewTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYouWeb.RetainedHistoryPreview

  defp row(locale, source, label, current?),
    do: %{locale: locale, source: source, label: label, current?: current?}

  defp html(locale, rows),
    do: render_component(&RetainedHistoryPreview.history/1, locale: locale, rows: rows)

  defp nodes(markup, selector),
    do: markup |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> Enum.to_list()

  defp texts(markup, selector),
    do: Enum.map(nodes(markup, selector), &(&1 |> LazyHTML.text() |> String.trim()))

  test "preserves source order and explicit older choice in both languages, with a passive accessible table" do
    cases = [
      {"en", "Profile history", ["Entry", "Source", "Current choice"],
       ["Digital assessment", "Declared profile"], ["No", "Yes"]},
      {"af", "Profielgeskiedenis", ["Inskrywing", "Bron", "Huidige keuse"],
       ["Digitale assessering", "Verklaarde profiel"], ["Nee", "Ja"]}
    ]

    for {locale, caption, headings, sources, selected} <- cases do
      markup =
        html(locale, [row(locale, :digital, "B", false), row(locale, :declared, "A", true)])

      assert texts(markup, "[lang='#{locale}'] caption") == [caption]
      assert texts(markup, "thead th[scope=col]") == headings
      assert texts(markup, "tbody th[scope=row]") == ["B", "A"]
      assert texts(markup, "tbody tr td:first-of-type") == sources
      assert texts(markup, "tbody tr td:last-child") == selected

      assert nodes(markup, "form, button, a, input, select, [id], [phx-click], [phx-value-id]") ==
               []
    end
  end

  test "first digital entry can be current in the named, keyboard-focusable history region" do
    for {locale, caption, sources, choices} <- [
          {"en", "Profile history", ["Digital assessment", "Declared profile"], ["Yes", "No"]},
          {"af", "Profielgeskiedenis", ["Digitale assessering", "Verklaarde profiel"],
           ["Ja", "Nee"]}
        ] do
      markup =
        html(locale, [row(locale, :digital, "B", true), row(locale, :declared, "A", false)])

      region = "[role=region][lang='#{locale}'][tabindex='0'][aria-label='#{caption}']"
      assert [_region] = nodes(markup, "[role=region]")
      assert texts(markup, "#{region} > table > caption") == [caption]
      assert texts(markup, "#{region} tbody th[scope=row]") == ["B", "A"]
      assert texts(markup, "#{region} tbody tr td:first-of-type") == sources
      assert texts(markup, "#{region} tbody tr td:last-child") == choices
    end
  end

  test "no implicit choice is made even for one or several digital records" do
    first = row("en", :digital, "A", false)

    for rows <- [[first], [first, %{first | label: "B"}]] do
      assert texts(html("en", rows), "tbody tr td:last-child") ==
               List.duplicate("No", length(rows))
    end
  end

  test "renders an empty successful page distinctly in the exact locale" do
    for {locale, empty} <- [
          {"en", "No history entries."},
          {"af", "Geen inskrywings in jou geskiedenis nie."}
        ] do
      markup = html(locale, [])
      assert texts(markup, "[role=status][lang='#{locale}']") == [empty]
      assert nodes(markup, "table") == []
    end
  end

  test "invalid or conflicting rows withhold the entire preview with no fallback or partial data" do
    accepted = row("en", :declared, "Synthetic entry A", true)

    for rows <- [
          [accepted, %{accepted | locale: "af", current?: false}],
          [accepted, %{accepted | label: "B"}],
          [%{accepted | source: :unknown}],
          [Map.put(accepted, :cursor, "never-render")],
          [Map.delete(accepted, :current?)],
          [%{accepted | current?: "yes"}],
          [%{accepted | label: "   "}],
          [%{accepted | label: :missing}],
          [%{accepted | label: <<255>>}],
          [%{accepted | label: String.duplicate("x", 129)}],
          [accepted | :invalid],
          :not_rows
        ] do
      assert String.trim(html("en", rows)) == ""
    end

    assert String.trim(html("nl", [accepted])) == ""
    assert String.trim(html("AF", [])) == ""
  end

  test "rejects oversized pages without truncation and treats projected names as plain text" do
    entry = row("en", :declared, "Sample <A&B>", false)
    markup = html("en", List.duplicate(entry, 25))
    assert texts(markup, "tbody th") == List.duplicate("Sample <A&B>", 25)
    refute markup =~ "<A&B>"
    assert String.trim(html("en", List.duplicate(entry, 26))) == ""
  end
end
