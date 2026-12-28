defmodule NewYou.Learning.StudyTest do
  use ExUnit.Case, async: true
  alias NewYou.Learning.Study

  @attempt %{"id" => "attempt-1"}
  @lesson %{
    "id" => "lesson-1",
    "topics" => [%{"id" => "topic-1", "blocks" => [%{"id" => "video-1", "type" => "video"}]}]
  }
  @identity %{"attempt_id" => "attempt-1", "lesson_id" => "lesson-1"}

  test "saves private notes per lesson and rejects stale identities" do
    assert {:ok, saved} =
             Study.change(@attempt, @lesson, "study-note", Map.put(@identity, "note", "My note"))

    assert Study.note(saved, "lesson-1") == "My note"

    assert {:error, :invalid} =
             Study.change(
               saved,
               @lesson,
               "study-note",
               Map.put(@identity, "attempt_id", "other") |> Map.put("note", "wrong")
             )
  end

  test "activity completion is explicit and can be undone" do
    assert {:ok, saved} =
             Study.change(
               @attempt,
               @lesson,
               "study-topic",
               Map.merge(@identity, %{"topic_id" => "topic-1", "completed" => "true"})
             )

    assert Study.topic_completed?(saved, "lesson-1", "topic-1")

    assert {:ok, saved} =
             Study.change(
               saved,
               @lesson,
               "study-topic",
               Map.merge(@identity, %{"topic_id" => "topic-1", "completed" => "false"})
             )

    refute Study.topic_completed?(saved, "lesson-1", "topic-1")

    assert {:error, :invalid} =
             Study.change(
               saved,
               @lesson,
               "study-topic",
               Map.merge(@identity, %{"topic_id" => "other", "completed" => "true"})
             )
  end

  test "saves nonnegative finite playback positions only for lesson media" do
    assert {:ok, saved} =
             Study.change(
               @attempt,
               @lesson,
               "study-playback",
               Map.merge(@identity, %{"block_id" => "video-1", "position" => "12.5"})
             )

    assert Study.position(saved, "lesson-1", "video-1") == 12.5

    for value <- ["-1", "NaN", "100x"] do
      assert {:error, :invalid} =
               Study.change(
                 saved,
                 @lesson,
                 "study-playback",
                 Map.merge(@identity, %{"block_id" => "video-1", "position" => value})
               )
    end

    assert {:error, :invalid} =
             Study.change(
               saved,
               @lesson,
               "study-playback",
               Map.merge(@identity, %{"block_id" => "other", "position" => "3"})
             )
  end
end
