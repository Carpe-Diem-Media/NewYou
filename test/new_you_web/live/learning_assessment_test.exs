defmodule NewYouWeb.LearningAssessmentTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Learning.Course
  alias NewYouWeb.LearningAssessment

  test "search filters quiz questions and keeps the course and question editor targets" do
    question = %{Course.block("quiz") | "body" => "Where is Cape Town?"}
    other = %{Course.block("quiz") | "body" => "Where is Durban?"}

    course =
      put_in(
        Course.new(),
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        [question, other]
      )

    html = panel(course, "quizzes", %{"quiz_search" => "CAPE"})
    assert html =~ question["body"]
    refute html =~ other["body"]
    assert html =~ ~s(phx-value-id="#{course["id"]}")
    assert html =~ ~s(phx-value-item="#{question["id"]}")
    assert html =~ ~s(value="100")
  end

  test "Afrikaans preview renders draft content and template without issuing a certificate" do
    course = Course.new()
    award = %{course["award"] | "title" => "Uitstekend", "template" => "modern"}

    html =
      panel(course, "awards", %{"award_preview" => %{"award" => award, "certificate" => true}})

    assert html =~ "Voorskou"
    assert html =~ "Uitstekend"
    assert html =~ ~s(data-template="modern")
    refute html =~ "learn-print"
  end

  defp panel(course, section, ui) do
    render_component(&LearningAssessment.panel/1, %{
      section: section,
      ui: ui,
      data: %{"courses" => [course]},
      lang: "af"
    })
  end
end
