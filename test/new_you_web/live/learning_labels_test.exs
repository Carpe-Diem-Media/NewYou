defmodule NewYouWeb.LearningLabelsTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest

  alias NewYou.Learning.{Course, Examples, Progress}
  alias NewYouWeb.LearningLive

  test "learners with the same name remain identifiable in the selector and management feedback" do
    today = Date.utc_today()
    data = Examples.seed(today)
    [first, second] = data["people"]
    second = %{second | "name" => first["name"]}
    [edition | _] = data["editions"]
    block = Course.block("submission")

    course =
      put_in(
        edition["course"],
        ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"],
        [block]
      )

    edition = %{edition | "course" => course}

    attempt =
      Progress.attempt(edition, first["id"], today)
      |> put_in(["responses", block["id"]], "data:image/png;base64,YQ==")

    data = %{data | "people" => [first, second], "editions" => [edition], "attempts" => [attempt]}

    for lang <- ["en", "af"] do
      html = render_workspace(data, first, today, "manage", lang)
      assert html =~ "#{first["name"]} · #{first["email"]}"
      assert html =~ "#{second["name"]} · #{second["email"]}"
      assert html =~ ~s(aria-label="#{first["name"]} · #{first["email"]}")
      document = LazyHTML.from_fragment(html)

      assert document |> LazyHTML.query("#learn-person option[selected]") |> LazyHTML.text() =~
               first["email"]

      assert document |> LazyHTML.query("#learn-person + p") |> LazyHTML.text() =~ first["email"]

      assert document
             |> LazyHTML.query("form[phx-submit=manage-feedback] label")
             |> LazyHTML.text() =~ first["email"]

      assert html =~
               ~s(alt="#{if lang == "en", do: "Image submitted by ", else: "Beeld ingedien deur "}#{first["name"]} · #{first["email"]}")
    end
  end

  test "progress, saved lessons and certificates identify editions with the same name" do
    today = Date.utc_today()
    data = Examples.seed(today)
    person = hd(data["people"])
    original = hd(data["editions"])
    first = %{original | "name" => "Same edition", "version" => 1}
    second = %{first | "id" => "second-edition", "version" => 2}
    lesson = hd(Course.lessons(first["course"]))

    attempts =
      for edition <- [first, second] do
        Progress.attempt(edition, person["id"], today)
        |> Map.put("bookmarks", [lesson["id"]])
        |> Map.put("done", Enum.map(Course.lessons(edition["course"]), & &1["id"]))
        |> Map.put("completed", Date.to_iso8601(today))
      end

    data = %{data | "editions" => [first, second], "attempts" => attempts}

    for {lang, version} <- [{"en", "Version"}, {"af", "Weergawe"}],
        screen <- ~w(progress resources certificates) do
      html = render_workspace(data, person, today, screen, lang)
      assert html =~ "Same edition · #{version} 1"
      assert html =~ "Same edition · #{version} 2"
    end
  end

  defp render_workspace(data, person, today, screen, lang) do
    render_component(&LearningLive.render/1, %{
      data: data,
      person: person,
      today: today,
      screen: screen,
      lang: lang,
      notice: nil,
      error: nil,
      error_context: nil,
      ui: %{},
      uploads: %{}
    })
  end
end
