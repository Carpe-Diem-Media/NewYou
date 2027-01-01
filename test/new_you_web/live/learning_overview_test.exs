defmodule NewYouWeb.LearningOverviewTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Learning.{Course, Examples}
  alias NewYouWeb.LearningOverview

  defp assigns do
    %{data: Examples.seed(~D[2026-01-01]), today: ~D[2026-01-01], lang: "en", ui: %{}}
  end

  test "overview renders actual workspace totals and actionable courses without private answers" do
    data = assigns().data
    attempt = hd(data["attempts"]) |> put_in(["responses", "private"], "SECRET RESPONSE")

    html =
      render_component(&LearningOverview.overview/1, %{
        assigns()
        | data: %{data | "attempts" => [attempt]}
      })

    assert html =~ "Nuwe Jy 50-dae uitdaging"
    assert html =~ ~s(phx-click="edit")
    assert html =~ ~s(phx-value-id="#{hd(data["courses"])["id"]}")
    assert html =~ ~s(phx-click="challenge")
    assert html =~ ~s(phx-value-screen="submissions")
    refute html =~ "SECRET RESPONSE"
    refute html =~ "@example.test"
  end

  test "completion and review counts reflect edition membership and feedback" do
    course = Course.new()
    block = %{Course.block("submission") | "id" => "image"}

    course =
      put_in(
        course,
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        [block]
      )

    edition = %{
      "id" => "edition",
      "name" => "Spring",
      "course" => course,
      "members" => ["a", "b"]
    }

    attempt = %{
      "id" => "attempt",
      "edition_id" => "edition",
      "person_id" => "a",
      "completed" => "2026-01-01",
      "responses" => %{"image" => "data:image/png;base64,YQ=="},
      "feedback" => %{}
    }

    outsider = %{attempt | "person_id" => "outside"}

    data = %{
      "courses" => [course],
      "editions" => [edition],
      "attempts" => [attempt, outsider],
      "people" => []
    }

    html = render_component(&LearningOverview.overview/1, %{assigns() | data: data})
    assert html =~ "Spring"
    assert html =~ "1 / 2"
    assert html =~ ~r/>1<\/strong>\s*<span>submissions awaiting feedback/s
    refute html =~ "data:image/png"
    reviewed = put_in(attempt, ["feedback", "image"], "Thank you")

    html =
      render_component(&LearningOverview.overview/1, %{
        assigns()
        | data: %{data | "attempts" => [reviewed]}
      })

    assert html =~ ~r/>0<\/strong>\s*<span>submissions awaiting feedback/s
  end

  test "catalog offers each registered block and layout and updates its preview" do
    html =
      render_component(&LearningOverview.catalog/1, %{assigns() | ui: %{"component" => "quiz"}})

    for type <- Course.types() ++ ~w(layout-reading layout-exercise layout-video) do
      assert html =~ ~s(phx-value-type="#{type}")
    end

    assert html =~ ~s(phx-click="catalog-select")
    assert html =~ ~s(phx-click="component-course")
    assert html =~ ~s(aria-pressed="true")
    assert html =~ "Quiz"
  end

  test "the catalog previews an ungraded choice in Afrikaans" do
    html =
      render_component(&LearningOverview.catalog/1, %{
        assigns()
        | lang: "af",
          ui: %{"component" => "choice"}
      })

    assert html =~ "Enkelkeuse"
    assert html =~ "Kies een"
  end

  test "empty overview and Afrikaans labels are usable" do
    data = %{"courses" => [], "editions" => [], "attempts" => [], "people" => []}
    html = render_component(&LearningOverview.overview/1, %{assigns() | data: data, lang: "af"})
    assert html =~ "Nog geen kursusse nie"
    assert html =~ "Nuwe kursus"
  end
end
