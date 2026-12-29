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

  test "scheduled trail follows release dates between releases and after completion" do
    {edition, attempt, person} = scheduled_fixture("scheduled")
    lessons = Course.lessons(edition["course"])
    done = Enum.take(lessons, 2) |> Enum.map(& &1["id"])

    assert trail_titles(edition, attempt, person, ~D[2025-12-31]) == [
             "Step 1",
             "Step 2",
             "Step 3"
           ]

    assert trail_titles(edition, %{attempt | "done" => ["lesson-1"]}, person, ~D[2026-01-01]) ==
             ["Step 1", "Step 2", "Step 3"]

    # A late learner's catch-up or saved step must remain in the short trail.
    returning = %{attempt | "current" => "lesson-7"}
    assert "Step 7" in trail_titles(edition, returning, person, ~D[2026-02-10])
    attempt = %{attempt | "done" => done}

    assert trail_titles(edition, attempt, person, ~D[2026-01-02]) ==
             ["Step 2", "Step 3", "Step 4"]

    html = home_html(edition, attempt, person, ~D[2026-01-02], "af")
    assert html =~ "Open 2026-01-03"
    assert html =~ ~s(phx-value-lesson="lesson-3")
    assert html =~ "disabled"
    assert html =~ ~s(id="learn-resume")

    done = Enum.map(lessons, & &1["id"])

    assert trail_titles(edition, %{attempt | "done" => done}, person, ~D[2026-03-01]) ==
             ["Step 48", "Step 49", "Step 50"]
  end

  test "relative trail uses enrollment start and sorts same-day releases by schedule" do
    {edition, attempt, person} = scheduled_fixture("relative")

    edition =
      put_in(edition, ["course", "modules", Access.at(0), "lessons", Access.at(1), "day"], 5)

    edition =
      put_in(edition, ["course", "modules", Access.at(0), "lessons", Access.at(2), "day"], 2)

    edition =
      put_in(edition, ["course", "modules", Access.at(0), "lessons", Access.at(3), "day"], 2)

    attempt = %{attempt | "started" => "2026-01-03", "done" => ["lesson-1"]}

    assert trail_titles(edition, attempt, person, ~D[2026-01-04]) ==
             ["Step 3", "Step 4", "Step 2"]
  end

  defp scheduled_fixture(mode) do
    data = Examples.seed(~D[2026-01-03])
    person = hd(data["people"])
    edition = hd(data["editions"]) |> Map.put("start", "2026-01-01")
    [template | _] = Course.lessons(edition["course"])

    lessons =
      for n <- 1..50, do: %{template | "id" => "lesson-#{n}", "title" => "Step #{n}", "day" => n}

    edition = put_in(edition, ["course", "modules", Access.at(0), "lessons"], lessons)
    edition = put_in(edition, ["course", "mode"], mode)
    {edition, Progress.attempt(edition, person["id"], ~D[2026-01-01]), person}
  end

  defp trail_titles(edition, attempt, person, today) do
    html = home_html(edition, attempt, person, today, "en")

    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(".learn-trail strong")
    |> Enum.map(&LazyHTML.text/1)
  end

  defp home_html(edition, attempt, person, today, lang) do
    render_component(&LearningJourney.home/1, %{
      courses: [journey(edition, attempt, today)],
      person: person,
      today: today,
      lang: lang
    })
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
