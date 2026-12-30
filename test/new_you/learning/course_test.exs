defmodule NewYou.Learning.CourseTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.Course

  test "new course has an editable tree and unique ids" do
    course = Course.new()
    assert Course.valid?(course)
    assert [%{"topics" => [%{"blocks" => [%{"type" => "text"}]}]}] = Course.lessons(course)
    assert length(ids(course)) == length(Enum.uniq(ids(course)))
  end

  test "round trip imports a fresh course with new ids and preserves content and schedule" do
    original = %{Course.new() | "mode" => "scheduled", "duration" => 90, "title" => "Example"}
    assert {:ok, copy} = original |> Course.export_json() |> Course.import_json()
    assert copy["title"] == "Example"
    assert copy["duration"] == 90
    assert copy["mode"] == "scheduled"
    assert MapSet.disjoint?(MapSet.new(ids(original)), MapSet.new(ids(copy)))
    assert Course.valid?(copy)
  end

  test "rejects malformed shapes, duplicate ids and unknown components" do
    course = Course.new()
    refute Course.valid?(Map.put(course, "extra", true))
    refute Course.valid?(put_in(course, ["modules", Access.at(0), "id"], course["id"]))

    refute Course.valid?(
             put_in(
               course,
               [
                 "modules",
                 Access.at(0),
                 "lessons",
                 Access.at(0),
                 "topics",
                 Access.at(0),
                 "blocks",
                 Access.at(0),
                 "type"
               ],
               "script"
             )
           )

    assert {:error, _} = Course.import_json(Jason.encode!(Map.put(course, "extra", true)))
    assert {:error, _} = Course.import_json("{")
  end

  test "a structurally valid quiz draft may import, but publication requires nonblank feedback" do
    path = ["modules", Access.at(0), "lessons", Access.at(0), "topics", Access.at(0), "blocks"]

    quiz = %{
      Course.block("quiz")
      | "title" => "Quiz for proof",
        "body" => "Choose one",
        "options" => ["A", "B"],
        "answer" => 0
    }

    for feedback <- ["", "  \n\t "] do
      draft = put_in(Course.new(), path, [%{quiz | "feedback" => feedback}])
      assert Course.valid?(draft)
      assert {:ok, imported} = draft |> Course.export_json() |> Course.import_json()
      refute Course.ready?(imported, 0)

      corrected =
        update_in(imported, path ++ [Access.at(0), "feedback"], fn _ -> "Good choice" end)

      assert Course.ready?(corrected, 0)
    end
  end

  test "imported topics and submissions must have names for their published controls" do
    topics = ["modules", Access.at(0), "lessons", Access.at(0), "topics"]
    image = %{Course.block("submission") | "title" => "Sample photo", "body" => "Choose a sample"}

    first = %{
      Course.topic()
      | "title" => "Read first",
        "blocks" => [%{Course.block("text") | "body" => "Read"}]
    }

    second = %{Course.topic() | "title" => "Share a sample", "blocks" => [image]}
    complete = put_in(Course.new(), topics, [first, second])
    assert Course.ready?(complete, 0)

    for {path, corrected_name} <- [
          {topics ++ [Access.at(1), "title"], "Share a sample"},
          {topics ++ [Access.at(1), "blocks", Access.at(0), "title"], "Sample photo"}
        ],
        blank <- ["", "  \n\t "] do
      draft = put_in(complete, path, blank)
      assert Course.valid?(draft)
      assert {:ok, imported} = draft |> Course.export_json() |> Course.import_json()
      refute Course.ready?(imported, 0)
      assert Course.ready?(put_in(imported, path, corrected_name), 0)
    end
  end

  test "URL allowlist rejects script schemes and local traversal" do
    assert Course.safe_url?("")
    assert Course.safe_url?("/images/guide/hills.jpg")
    assert Course.safe_url?("https://example.com/asset")

    for url <- [
          "javascript:alert(1)",
          "data:text/html,x",
          "http://example.com",
          "/images/guide/../private",
          "/images/guide/%2e%2e/private",
          "https://example.com/\nfoo"
        ] do
      refute Course.safe_url?(url)
    end
  end

  defp ids(course) do
    modules = course["modules"]
    lessons = Enum.flat_map(modules, & &1["lessons"])
    topics = Enum.flat_map(lessons, & &1["topics"])
    blocks = Enum.flat_map(topics, & &1["blocks"])
    Enum.map([course] ++ modules ++ lessons ++ topics ++ blocks, & &1["id"])
  end
end
