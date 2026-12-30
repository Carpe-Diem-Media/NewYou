defmodule NewYou.Learning.ExamplesTest do
  use ExUnit.Case, async: true

  alias NewYou.Learning.{Course, Examples, Progress}

  @today ~D[2026-12-28]

  test "seeds synthetic Mia progress in the scheduled challenge" do
    data = Examples.seed(@today)

    assert [
             %{"title" => "Nuwe Jy 50-dae uitdaging"} = challenge,
             %{} = journal
           ] = data["courses"]

    assert Course.valid?(challenge)
    assert Course.valid?(journal)
    assert Course.ready?(challenge, 0)
    assert Course.ready?(journal, 0)
    assert challenge["cover"] == "/images/guide/hills.jpg"
    assert challenge["duration"] == 50
    assert challenge["mode"] == "scheduled"
    assert String.contains?(challenge["summary"], "non-medical")

    assert [scheduled, self_paced] = data["editions"]
    assert scheduled["course"] == challenge
    assert self_paced["course"] == journal
    assert journal["cover"] == "/images/guide/journal.jpg"
    assert journal["mode"] == "free"
    assert journal["duration"] < challenge["duration"]

    assert [
             %{"name" => "Mia Jacobs", "email" => "mia.jacobs@example.test"} = mia,
             other
           ] = data["people"]

    assert String.ends_with?(other["email"], ".test")
    member_ids = Enum.map(data["people"], & &1["id"])
    assert scheduled["members"] == member_ids
    assert self_paced["members"] == member_ids

    assert [attempt] = data["attempts"]
    assert attempt["edition_id"] == scheduled["id"]
    assert attempt["person_id"] == mia["id"]
    assert length(data["attempts"]) == 1

    [first, current, third] = Course.lessons(challenge)
    assert Enum.map([first, current, third], & &1["day"]) == [1, 2, 3]
    assert attempt["done"] == [first["id"]]
    assert attempt["bookmarks"] == [first["id"]]
    assert attempt["current"] == current["id"]
    assert Date.diff(@today, Date.from_iso8601!(scheduled["start"])) == 2

    assert :done == Progress.status(scheduled, attempt, first, @today)
    assert :available == Progress.status(scheduled, attempt, current, @today)
    assert :available == Progress.status(scheduled, attempt, third, @today)
    assert current == Progress.next(scheduled, attempt, @today)
  end

  test "includes the requested demo lesson activities and video transcript" do
    lessons = Examples.seed(@today)["courses"] |> hd() |> Course.lessons()

    blocks =
      Enum.flat_map(lessons, fn lesson ->
        Enum.flat_map(lesson["topics"], & &1["blocks"])
      end)

    assert Enum.any?(blocks, fn block ->
             block["type"] == "video" and block["url"] == "/images/guide/flower.mp4" and
               String.starts_with?(block["body"], "Transcript:")
           end)

    assert Enum.any?(blocks, &(&1["type"] == "action"))
    assert Enum.any?(blocks, &(&1["type"] == "reflection"))
    assert Enum.any?(blocks, &(&1["type"] == "image"))
    assert Enum.any?(blocks, &(&1["type"] == "table"))

    assert Enum.any?(blocks, fn block ->
             block["type"] == "quiz" and block["answer"] in 0..(length(block["options"]) - 1) and
               block["feedback"] != ""
           end)
  end
end
