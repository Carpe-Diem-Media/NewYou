defmodule NewYou.Learning.Study do
  @moduledoc "Private study state stored on a synthetic learner's attempt."

  def note(attempt, lesson_id), do: get_in(attempt, ["study_notes", lesson_id]) || ""

  def position(attempt, lesson_id, block_id),
    do: get_in(attempt, ["study_playback", lesson_id, block_id]) || 0

  def topic_completed?(attempt, lesson_id, topic_id),
    do: get_in(attempt, ["study_topics", lesson_id, topic_id]) == true

  def change(
        attempt,
        lesson,
        event,
        %{"attempt_id" => attempt_id, "lesson_id" => lesson_id} = params
      )
      when is_binary(attempt_id) and is_binary(lesson_id) do
    if attempt["id"] == attempt_id and lesson["id"] == lesson_id do
      apply_change(attempt, lesson, event, params)
    else
      {:error, :invalid}
    end
  end

  def change(_, _, _, _), do: {:error, :invalid}

  defp apply_change(attempt, lesson, "study-note", %{"note" => note})
       when is_binary(note) and byte_size(note) <= 20_000 do
    {:ok, put_nested(attempt, "study_notes", lesson["id"], note)}
  end

  defp apply_change(attempt, lesson, "study-topic", %{"topic_id" => id, "completed" => value})
       when value in ["true", "false"] do
    if Enum.any?(lesson["topics"], &(&1["id"] == id)) do
      {:ok, put_item(attempt, "study_topics", lesson["id"], id, value == "true")}
    else
      {:error, :invalid}
    end
  end

  defp apply_change(attempt, lesson, "study-playback", %{"block_id" => id, "position" => value})
       when is_binary(value) do
    media? =
      Enum.any?(lesson["topics"], fn topic ->
        Enum.any?(topic["blocks"], &(&1["id"] == id and &1["type"] in ["audio", "video"]))
      end)

    case Float.parse(value) do
      {position, ""} when media? and position >= 0 and position <= 864_000 ->
        {:ok, put_item(attempt, "study_playback", lesson["id"], id, position)}

      _ ->
        {:error, :invalid}
    end
  end

  defp apply_change(_, _, _, _), do: {:error, :invalid}

  defp put_nested(attempt, field, lesson_id, value) do
    Map.update(attempt, field, %{lesson_id => value}, &Map.put(&1, lesson_id, value))
  end

  defp put_item(attempt, field, lesson_id, id, value) do
    lessons = attempt[field] || %{}
    put_nested(attempt, field, lesson_id, Map.put(lessons[lesson_id] || %{}, id, value))
  end
end
