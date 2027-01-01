defmodule NewYou.Learning.ChallengeTest do
  use ExUnit.Case, async: true

  alias NewYou.Learning.{Challenge, Course, Progress}

  test "builds a ready, complete scheduled challenge in English and Afrikaans" do
    for language <- ["en", "af"] do
      course = Challenge.course(language)
      lessons = Course.lessons(course)
      blocks = blocks(course)

      assert course["title"] == "Nuwe Jy 50-dae uitdaging"
      assert course["mode"] == "scheduled"
      assert course["duration"] == 50
      assert course["certificate"]
      assert String.contains?(course["summary"], "DEV/TEST")
      assert Course.valid?(course)
      assert Course.ready?(course, 50)

      assert length(course["modules"]) == 10
      assert Enum.all?(course["modules"], &(length(&1["lessons"]) == 5))
      assert Enum.map(lessons, & &1["day"]) == Enum.to_list(1..50)
      assert length(Enum.map(lessons, & &1["title"])) == 50
      assert length(Enum.uniq(Enum.map(lessons, & &1["title"]))) == 50

      assert Enum.all?(lessons, fn lesson ->
               lesson["topics"] != [] and
                 Enum.any?(lesson["topics"], fn topic ->
                   Enum.any?(topic["blocks"], &(&1["type"] == "text")) and
                     Enum.any?(topic["blocks"], &(&1["type"] == "action"))
                 end)
             end)

      quizzes = Enum.filter(blocks, &(&1["type"] == "quiz"))
      assert length(quizzes) in 5..10
      assert Enum.all?(quizzes, &(&1["feedback"] != ""))
      assert Enum.all?(quizzes, &(&1["answer"] in 0..(length(&1["options"]) - 1)))

      choice_days =
        for lesson <- lessons, %{"type" => "choice"} <- Progress.blocks(lesson), do: lesson["day"]

      assert choice_days == [7, 16, 23, 34, 41, 47]
      refute Enum.any?(blocks, &(&1["type"] == "form"))
      assert Enum.any?(blocks, &(&1["type"] == "table"))
      assert Enum.any?(blocks, &(&1["type"] == "reflection"))
      assert Enum.all?(blocks, &(String.trim(&1["body"]) != ""))

      assert Enum.all?(
               blocks,
               &(&1["url"] == "" or String.starts_with?(&1["url"], "/images/guide/"))
             )
    end
  end

  test "localizes lesson titles and tasks for the requested language" do
    english = Challenge.course("en")
    afrikaans = Challenge.course("af")

    assert english["summary"] != afrikaans["summary"]

    assert Enum.map(english["modules"], & &1["title"]) !=
             Enum.map(afrikaans["modules"], & &1["title"])

    for {english_lesson, afrikaans_lesson} <-
          Enum.zip(Course.lessons(english), Course.lessons(afrikaans)) do
      refute english_lesson["title"] == afrikaans_lesson["title"]
      assert action_body(english_lesson) != action_body(afrikaans_lesson)
    end
  end

  test "builds fresh ids and survives the Course JSON import and export path" do
    original = Challenge.course("en")
    another = Challenge.course("en")

    assert MapSet.disjoint?(MapSet.new(ids(original)), MapSet.new(ids(another)))
    assert {:ok, imported} = original |> Course.export_json() |> Course.import_json()
    assert Course.valid?(imported)
    assert Course.ready?(imported, 50)
    assert MapSet.disjoint?(MapSet.new(ids(original)), MapSet.new(ids(imported)))
    assert without_ids(original) == without_ids(imported)
  end

  test "every release can be completed on its day, with the award only on day 50" do
    start = ~D[2026-12-01]
    course = Challenge.course("af")

    edition = %{
      "id" => "practice",
      "course" => course,
      "start" => Date.to_iso8601(start),
      "access_days" => 50,
      "members" => ["participant"]
    }

    attempt = Progress.attempt(edition, "participant", start)

    final =
      Enum.reduce(Course.lessons(course), attempt, fn lesson, current ->
        day = Date.add(start, lesson["day"] - 1)
        assert is_nil(current["completed"])
        assert :future == Progress.status(edition, current, lesson, Date.add(day, -1))
        assert lesson == Progress.next(edition, current, day)
        responses = Map.new(Progress.blocks(lesson), &{&1["id"], answer(&1)})
        assert {:ok, answered} = Progress.update(edition, current, lesson["id"], responses, day)
        assert {:ok, completed} = Progress.complete(edition, answered, lesson["id"], day)
        assert {:ok, ^completed} = Progress.complete(edition, completed, lesson["id"], day)
        completed
      end)

    assert final["completed"] == "2027-01-19"
    assert Progress.percent(edition, final) == 100
  end

  defp answer(%{"type" => "quiz", "answer" => answer}), do: to_string(answer)
  defp answer(%{"type" => "choice"}), do: "1"
  defp answer(%{"type" => "action"}), do: "yes"

  defp answer(%{"type" => "form", "options" => options}),
    do: options |> Enum.with_index() |> Map.new(fn {_, i} -> {to_string(i), "Demo"} end)

  defp answer(_), do: nil

  defp blocks(course) do
    course
    |> Course.lessons()
    |> Enum.flat_map(& &1["topics"])
    |> Enum.flat_map(& &1["blocks"])
  end

  defp action_body(lesson) do
    lesson["topics"]
    |> Enum.flat_map(& &1["blocks"])
    |> Enum.find(&(&1["type"] == "action"))
    |> Map.fetch!("body")
  end

  defp ids(course) do
    modules = course["modules"]
    lessons = Course.lessons(course)
    topics = Enum.flat_map(lessons, & &1["topics"])
    blocks = Enum.flat_map(topics, & &1["blocks"])
    Enum.map([course] ++ modules ++ lessons ++ topics ++ blocks, & &1["id"])
  end

  defp without_ids(map) when is_map(map) do
    map
    |> Map.delete("id")
    |> Map.new(fn {key, value} -> {key, without_ids(value)} end)
  end

  defp without_ids(list) when is_list(list), do: Enum.map(list, &without_ids/1)
  defp without_ids(value), do: value
end
