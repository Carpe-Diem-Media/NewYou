defmodule NewYouWeb.AssessmentCommercialStatusPreviewTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.AssessmentCommercialStatusPreview

  @copy %{
    "en" => %{
      title: "Commercial status",
      outstanding: "Commercial follow-up is outstanding.",
      unknown: "The commercial status hasn’t been confirmed.",
      contested: "The commercial matter is disputed.",
      reconciled: "Reconciliation recorded."
    },
    "af" => %{
      title: "Kommersiële status",
      outstanding: "Kommersiële opvolgwerk is nog uitstaande.",
      unknown: "Die kommersiële status is nog nie bevestig nie.",
      contested: "Die kommersiële saak word betwis.",
      reconciled: "Rekonsiliasie is aangeteken."
    }
  }

  test "all four commercial states remain distinct using exact-locale fixture copy" do
    for {locale, copy} <- @copy, state <- [:outstanding, :unknown, :contested, :reconciled] do
      card = render_status(%{locale: locale, state: state}) |> LazyHTML.from_fragment()
      assert text(card, "article.ds-design-card[lang='#{locale}'] h2") == [copy.title]
      assert text(card, "article .ds-design-card-body p") == [Map.fetch!(copy, state)]
    end
  end

  test "unknown or absent input does not render a fallback, payment, or access status" do
    for input <- [
          %{locale: "en"},
          %{state: :reconciled},
          %{locale: "af-ZA", state: :outstanding},
          %{locale: "af", state: :paid},
          %{locale: "af", state: :refunded},
          %{locale: "en", state: :access_granted},
          %{locale: "en", state: :exhausted},
          %{locale: "en", state: "<fictional-unsupported>"}
        ] do
      assert String.trim(render_status(input)) == ""
    end
  end

  test "the card never reflects extra payload or adds a control or commercial action" do
    for locale <- Map.keys(@copy), state <- [:outstanding, :unknown, :contested, :reconciled] do
      html =
        render_status(%{
          locale: locale,
          state: state,
          reference: "fictional-ref-avoid",
          amount: "fictional-amount-avoid",
          report: "fictional-report-avoid",
          score: "fictional-score-avoid",
          answers: "fictional-answers-avoid"
        })

      refute html =~ "-avoid"

      assert [] =
               html
               |> LazyHTML.from_fragment()
               |> LazyHTML.query(
                 "a, button, form, input, script, [href], [id], [phx-click], [role=alert], [tabindex]"
               )
               |> Enum.to_list()
    end
  end

  defp render_status(attrs),
    do: render_component(&AssessmentCommercialStatusPreview.preview/1, attrs)

  defp text(dom, selector) do
    dom |> LazyHTML.query(selector) |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
