defmodule NewYouWeb.LearningJourneyTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest

  alias NewYou.Learning.{Course, Examples, Progress}
  alias NewYouWeb.LearningJourney

  test "home offers the actual next lesson and a bounded path" do
    today = ~D[2026-01-03]
    data = Examples.seed(today)
    person = hd(data["people"])
    edition = hd(data["editions"])
    attempt = hd(data["attempts"])
    lessons = Course.lessons(edition["course"])
    journey = journey(edition, attempt, today)

    html =
      render_component(&LearningJourney.home/1, %{
        courses: [journey],
        person: person,
        today: today,
        lang: "en"
      })

    assert html =~ journey.next["title"]
    assert html =~ ~s(id="learn-resume")
    assert html =~ ~s(phx-click="path")

    assert Enum.count(LazyHTML.query(LazyHTML.from_fragment(html), ".learn-trail li")) ==
             min(length(lessons), 3)
  end

  test "course path shows release dates, locks and catch-up without lesson body" do
    today = ~D[2026-01-03]
    data = Examples.seed(today)
    person = hd(data["people"])
    edition = hd(data["editions"])
    attempt = Progress.attempt(edition, person["id"], today)
    [first, _, third] = Course.lessons(edition["course"])

    edition =
      put_in(edition, ["course", "modules", Access.at(0), "lessons", Access.at(2), "day"], 8)

    html =
      render_component(&LearningJourney.path/1, %{
        journey: journey(edition, attempt, today),
        today: today,
        lang: "en"
      })

    assert html =~ "Catch up"
    assert html =~ "2026-01-08"
    assert html =~ first["title"]
    assert html =~ third["title"]
    assert html =~ "Opens"
    refute html =~ "Transcript: In this clip"
    assert html =~ ~s(disabled)
  end

  test "empty dashboard and Afrikaans labels render" do
    html =
      render_component(&LearningJourney.home/1, %{
        courses: [],
        person: %{"name" => "Mia"},
        today: ~D[2026-01-03],
        lang: "af"
      })

    assert html =~ "Geen uitgawes"
  end

  defp journey(edition, attempt, today) do
    lessons = Course.lessons(edition["course"])

    %{
      edition: edition,
      course: edition["course"],
      attempt: attempt,
      lessons: lessons,
      pct: Progress.percent(edition, attempt),
      next: Progress.next(edition, attempt, today),
      can_open:
        Enum.any?(lessons, &(Progress.status(edition, attempt, &1, today) in [:available, :done]))
    }
  end
end
