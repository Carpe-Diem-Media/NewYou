defmodule NewYou.Learning.Schedule do
  @moduledoc "Draft lesson scheduling and review."
  alias NewYou.Learning.Course

  def change(course, ui, "schedule-bulk", %{"start" => start, "interval" => interval}) do
    with start when is_integer(start) <- number(start, 1),
         interval when is_integer(interval) <- number(interval, 0) do
      {modules, _} = Enum.map_reduce(course["modules"], start, &schedule_module(&1, &2, interval))
      {:ok, Map.put(course, "modules", modules), ui}
    else
      _ -> {:error, :invalid}
    end
  end

  def change(course, ui, "schedule-day", %{"item_id" => id, "day" => day}) when is_binary(id) do
    with day when is_integer(day) <- number(day, 1),
         true <- Enum.any?(Course.lessons(course), &(&1["id"] == id)) do
      draft =
        update_in(
          course,
          ["modules", Access.all(), "lessons", Access.filter(&(&1["id"] == id)), "day"],
          fn _ -> day end
        )

      {:ok, draft, ui}
    else
      _ -> {:error, :invalid}
    end
  end

  def change(_, _, _, _), do: {:error, :invalid}

  defp schedule_module(mod, start, interval) do
    {lessons, next} =
      Enum.map_reduce(mod["lessons"], start, fn lesson, day ->
        {Map.put(lesson, "day", day), day + interval}
      end)

    {Map.put(mod, "lessons", lessons), next}
  end

  # Review uses the same access window as preview. Publication checks its edition window.
  def ready?(course), do: Course.ready?(course, 0)

  def issues(course) do
    course_issues =
      issue(blank?(course["title"]), course["id"], :course_title) ++
        issue(blank?(course["cover"]), course["id"], :cover)

    course_issues ++ Enum.flat_map(course["modules"], &module_issues(&1, course))
  end

  defp module_issues(mod, course) do
    issue(blank?(mod["title"]), mod["id"], :module_title, mod["title"]) ++
      Enum.flat_map(mod["lessons"], &lesson_issues(&1, mod, course))
  end

  defp lesson_issues(lesson, mod, course) do
    issue(blank?(lesson["title"]), lesson["id"], :lesson_title, mod["title"]) ++
      issue(not Course.reachable?(course, lesson, 0), lesson["id"], :release_day, lesson["title"]) ++
      Enum.flat_map(lesson["topics"], &topic_issues(&1, lesson["title"]))
  end

  defp topic_issues(topic, context) do
    blocks =
      for block <- topic["blocks"],
          not Course.ready_block?(block),
          do: %{id: block["id"], kind: block_issue_kind(block), context: context}

    issue(blank?(topic["title"]), topic["id"], :topic_title, context) ++ blocks
  end

  defp block_issue_kind(block) do
    cond do
      block["type"] == "quiz" and blank?(block["feedback"]) -> :quiz_feedback
      block["type"] == "submission" and blank?(block["title"]) -> :submission_title
      true -> :activity
    end
  end

  defp issue(test, id, kind, context \\ nil)
  defp issue(true, id, kind, context), do: [%{id: id, kind: kind, context: context}]
  defp issue(false, _, _, _), do: []
  defp blank?(value), do: not is_binary(value) or String.trim(value) == ""

  defp number(value, min) when is_binary(value) and byte_size(value) <= 9 do
    case Integer.parse(value) do
      {n, ""} when n >= min -> n
      _ -> nil
    end
  end

  defp number(_, _), do: nil
end
