defmodule NewYouWeb.AssessmentReportPreviewTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.AssessmentReportPreview

  @expected %{
    "en" => %{
      pending:
        "We’ve received your assessment answers. Your report isn’t ready yet. You don’t need to submit your answers again.",
      ready: "Your temperament report is ready.",
      next_step: "View my report",
      headings: ["Your temperament report", "Your results", "What your results mean"],
      ambiguous: "Your answers don’t point clearly to one result. We won’t guess.",
      unavailable: "We can’t open your report right now. Please try again later."
    },
    "af" => %{
      pending:
        "Ons het jou assesseringsantwoorde ontvang. Jou verslag is nog nie gereed nie. Jy hoef nie jou antwoorde weer in te dien nie.",
      ready: "Jou temperamentverslag is gereed.",
      next_step: "Maak my verslag oop",
      headings: ["Jou temperamentverslag", "Jou resultate", "Wat jou resultate beteken"],
      ambiguous: "Jou antwoorde dui nie duidelik op een resultaat nie. Ons gaan nie raai nie.",
      unavailable: "Ons kan nie nou jou verslag oopmaak nie. Probeer asseblief later weer."
    }
  }

  test "pending, ready and temporarily unavailable each show only their exact approved copy" do
    for {locale, expected} <- @expected,
        state <- [:pending, :ready, :unavailable] do
      dom = fragment(locale, state)
      assert text(dom, "section[lang='#{locale}'] [role=status]") == [Map.fetch!(expected, state)]
      expected_next_step = if state == :ready, do: [expected.next_step], else: []
      assert text(dom, "section span[data-report-next-step]") == expected_next_step
      assert text(dom, "h2, h3") == []
    end
  end

  test "the optional ambiguity line is shown only in the explicitly selected fictional readout" do
    for {locale, expected} <- @expected do
      readout = fragment(locale, :readout)
      ambiguous = fragment(locale, :ambiguous_readout)

      headings = "section[lang='#{locale}'] h2, section[lang='#{locale}'] h3"
      assert text(readout, headings) == expected.headings
      assert text(readout, "section p") == []
      assert text(ambiguous, headings) == expected.headings
      assert text(ambiguous, "section p") == [expected.ambiguous]
      assert text(ambiguous, "[role=status], [data-report-next-step]") == []
    end
  end

  test "the ready label and every other state remain noninteractive" do
    for locale <- Map.keys(@expected),
        state <- [:pending, :ready, :unavailable, :readout, :ambiguous_readout] do
      assert [] =
               fragment(locale, state)
               |> LazyHTML.query("a, button, form, input, [phx-click], [href], [tabindex]")
               |> Enum.to_list()
    end
  end

  test "unknown locale or state cannot reflect caller input or fall back to approved words" do
    for {locale, state} <- [
          {"en-ZA", :ready},
          {"af-ZA", :pending},
          {"<caller-locale>", :ready},
          {"en", "<caller-state>"},
          {"af", :not_approved},
          {nil, :readout}
        ] do
      assert html(locale, state) |> String.trim() == ""
    end
  end

  defp html(locale, state),
    do: render_component(&AssessmentReportPreview.preview/1, %{locale: locale, state: state})

  defp fragment(locale, state), do: locale |> html(state) |> LazyHTML.from_fragment()

  defp text(dom, selector) do
    dom |> LazyHTML.query(selector) |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
