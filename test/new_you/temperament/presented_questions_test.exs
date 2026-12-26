defmodule NewYou.Temperament.PresentedQuestionsTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.{CandidatePackage, PresentedQuestions}

  setup do
    one = CandidatePackage.neutral()

    two =
      Enum.reduce(~w(questions en af), one, fn key, acc ->
        second =
          update_in(one[key]["q1"], ["options"], fn opts ->
            Map.new(opts, fn {id, option} -> {"v" <> id, option} end)
          end)

        put_in(acc, [key, "q2"], second)
      end)

    subject = %{two | "scored" => ["q2", "q1"]}
    {:ok, digest} = CandidatePackage.validate(subject)

    pin = %{
      id: "fictional-package",
      version: 1,
      digest: digest,
      reviews: %{"methodology" => "fictional-review"}
    }

    saved = %{binding: pin, locale: "af", answers: %{"q2" => "vo2", "q1" => "o1"}}
    %{subject: subject, pin: pin, saved: saved}
  end

  test "the existing screen keeps the bound question order, option IDs and exact language", c do
    subject =
      Enum.reduce(
        [
          {"en", "Garden", ~w(Flower Branch Leaf Root)},
          {"af", "Tuin", ~w(Blom Tak Blaar Wortel)}
        ],
        c.subject,
        fn {locale, prompt, labels}, subject ->
          subject = put_in(subject, [locale, "q2", "text"], prompt)

          labels
          |> Enum.with_index(1)
          |> Enum.reduce(subject, fn {label, n}, acc ->
            put_in(acc, [locale, "q2", "options", "vo#{n}", "text"], label)
          end)
        end
      )

    {:ok, digest} = CandidatePackage.validate(subject)
    pin = %{c.pin | digest: digest}

    assert PresentedQuestions.render(subject, pin, "en") ==
             {:ok,
              [
                %{
                  id: "q2",
                  label: "Garden",
                  options: [
                    {"vo1", "Flower"},
                    {"vo2", "Branch"},
                    {"vo3", "Leaf"},
                    {"vo4", "Root"}
                  ]
                },
                %{
                  id: "q1",
                  label: "Test",
                  options: [{"o1", "One"}, {"o2", "Two"}, {"o3", "Three"}, {"o4", "Four"}]
                }
              ]}

    assert PresentedQuestions.render(subject, pin, "af") ==
             {:ok,
              [
                %{
                  id: "q2",
                  label: "Tuin",
                  options: [{"vo1", "Blom"}, {"vo2", "Tak"}, {"vo3", "Blaar"}, {"vo4", "Wortel"}]
                },
                %{
                  id: "q1",
                  label: "Toets",
                  options: [{"o1", "Een"}, {"o2", "Twee"}, {"o3", "Drie"}, {"o4", "Vier"}]
                }
              ]}
  end

  test "complete means all rendered semantic question IDs have their own valid option; feedback is separate",
       c do
    for locale <- ["af", "en"], feedback <- [:omit, true, false] do
      saved = %{c.saved | locale: locale}
      saved = if feedback == :omit, do: saved, else: Map.put(saved, :feedback, feedback)
      assert :ok = PresentedQuestions.validate_complete(c.subject, c.pin, locale, saved)
    end

    for answers <- [
          %{},
          %{"q1" => "o1"},
          %{"q1" => "o1", "extra" => "x"},
          %{"q2" => "o2", "q1" => "o1"},
          %{"q1" => "o1", "q2" => "vo1", "feedback" => true},
          %{"q1" => 0, "q2" => "vo1"},
          "private-sentinel",
          %MapSet{}
        ] do
      assert {:error, :unavailable} =
               PresentedQuestions.validate_complete(c.subject, c.pin, "af", %{
                 c.saved
                 | answers: answers
               })
    end
  end

  test "the saved locale and exact owner binding must still match even when both versions have the same IDs",
       c do
    for change <- [
          %{binding: %{c.pin | version: 2}},
          %{binding: %{c.pin | digest: String.duplicate("0", 64)}},
          %{binding: %{c.pin | id: "different"}},
          %{binding: %{c.pin | reviews: %{}}},
          %{locale: "en"}
        ] do
      assert {:error, :unavailable} =
               PresentedQuestions.validate_complete(
                 c.subject,
                 c.pin,
                 "af",
                 Map.merge(c.saved, change)
               )
    end
  end

  test "a mismatch between the subject and independently supplied pin, malformed inputs or unsupported locale fail closed",
       c do
    changed = put_in(c.subject, ["af", "q1", "text"], "Veranderde toets")

    for {subject, pin, locale} <- [
          {changed, c.pin, "af"},
          {c.subject, %{c.pin | version: 2}, "af"},
          {c.subject, c.pin, "de"},
          {%{}, c.pin, "en"},
          {c.subject, nil, "en"}
        ] do
      assert {:error, :unavailable} = PresentedQuestions.render(subject, pin, locale)

      assert {:error, :unavailable} =
               PresentedQuestions.validate_complete(subject, pin, locale, %{
                 c.saved
                 | binding: pin,
                   locale: locale
               })
    end

    assert {:error, :unavailable} =
             PresentedQuestions.validate_complete(c.subject, c.pin, "af", nil)
  end
end
