defmodule NewYouWeb.SavedAnswerReviewTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYou.Temperament.CandidatePackage
  alias NewYouWeb.Components.SavedAnswerReview

  defp render_review(assigns),
    do: render_component(Function.capture(SavedAnswerReview, :saved_answer_review, 1), assigns)

  defp fixture(locale) do
    one = CandidatePackage.neutral()

    two =
      Enum.reduce(~w(questions en af), one, fn key, acc ->
        put_in(acc, [key, "q2"], one[key]["q1"])
      end)
      |> put_in(["en", "q2", "text"], "English second")
      |> put_in(["af", "q2", "text"], "Afrikaans tweede")
      |> put_in(["en", "q2", "options", "o2", "text"], "Selected & literal <example>")
      |> put_in(["af", "q2", "options", "o2", "text"], "Gekies & letterlik <voorbeeld>")

    subject = %{two | "scored" => ["q2", "q1"]}
    {:ok, digest} = CandidatePackage.validate(subject)

    binding = %{
      id: "fixture-package-not-for-display",
      version: 1,
      digest: digest,
      reviews: %{"methodology" => "fixture-review-not-for-display"}
    }

    saved = %{
      id: "fixture-attempt-not-for-display",
      binding: binding,
      locale: locale,
      revision: 17,
      answers: %{"q2" => "o2", "q1" => "o1"},
      feedback: true
    }

    %{subject: subject, binding: binding, locale: locale, revision: 17, saved: saved}
  end

  test "shows only the selected escaped labels in exact saved order and language" do
    cases = [
      {"en", ["English second", "Test"], ["Selected & literal <example>", "One"]},
      {"af", ["Afrikaans tweede", "Toets"], ["Gekies & letterlik <voorbeeld>", "Een"]}
    ]

    for {locale, questions, answers} <- cases do
      input = fixture(locale)
      html = render_review(input)
      doc = LazyHTML.from_fragment(html)

      assert doc |> LazyHTML.query("section") |> LazyHTML.attribute("lang") == [locale]

      assert doc |> LazyHTML.query("section h2") |> LazyHTML.text() |> String.trim() ==
               if(locale == "en",
                 do: "Review your saved answers",
                 else: "Gaan jou gestoorde antwoorde na"
               )

      assert Enum.map(LazyHTML.query(doc, "dl dt"), &LazyHTML.text/1) == questions
      assert Enum.map(LazyHTML.query(doc, "dl dd"), &LazyHTML.text/1) == answers

      assert Enum.empty?(
               LazyHTML.query(
                 doc,
                 "button, input, form, a, [phx-click], [phx-change], [phx-submit], [phx-hook], example, voorbeeld"
               )
             )

      for token <-
            ~w(fixture-package-not-for-display fixture-attempt-not-for-display fixture-review-not-for-display q1 q2 o1 o2 feedback Three Drie),
          do: refute(html =~ token)

      refute html =~ input.binding.digest
    end
  end

  test "incomplete, extra or mismatched saved data has no review panel" do
    input = fixture("af")
    saved = input.saved

    changes = [
      %{saved: %{saved | answers: %{"q1" => "o1"}}},
      %{saved: %{saved | answers: %{"q1" => "o1", "q2" => "bad"}}},
      %{saved: %{saved | answers: Map.put(saved.answers, "q3", "o1")}},
      %{saved: %{saved | revision: 18}},
      %{saved: %{saved | locale: "en"}},
      %{saved: %{saved | binding: %{input.binding | id: "different"}}},
      %{subject: put_in(input.subject, ["af", "q2", "text"], "Verander")},
      %{locale: "de"}
    ]

    for change <- changes do
      assert input |> Map.merge(change) |> render_review() |> String.trim() == ""
    end
  end

  test "matching blank method IDs have no review panel in either locale" do
    for locale <- ~w(en af) do
      input = fixture(locale)
      doc = input |> render_review() |> LazyHTML.from_fragment()

      assert doc |> LazyHTML.query("section") |> LazyHTML.attribute("lang") == [locale]

      for id <- ["", " \t "] do
        binding = %{input.binding | id: id}
        saved = %{input.saved | binding: binding}

        assert input
               |> Map.merge(%{binding: binding, saved: saved})
               |> render_review()
               |> String.trim() == ""
      end
    end
  end

  test "feedback does not change the readout" do
    input = fixture("af")

    assert render_review(input) ==
             render_review(%{input | saved: Map.delete(input.saved, :feedback)})
  end
end
