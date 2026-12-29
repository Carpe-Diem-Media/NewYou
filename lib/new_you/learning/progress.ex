defmodule NewYou.Learning.Progress do
  @moduledoc "Release, availability and completion for a synthetic learning attempt."
  alias NewYou.Learning.{Course, Management, SubmissionImage}

  def attempt(edition, person_id, today) do
    %{
      "id" => Course.id(),
      "edition_id" => edition["id"],
      "person_id" => person_id,
      "started" => Date.to_iso8601(today),
      "current" => nil,
      "done" => [],
      "responses" => %{},
      "completed" => nil,
      "bookmarks" => [],
      "feedback" => %{}
    }
  end

  def percent(edition, attempt) do
    total = length(Course.lessons(edition["course"]))
    div(100 * length(attempt["done"]), max(total, 1))
  end

  def status(edition, attempt, lesson, today) do
    course = edition["course"]
    start = access_start(edition, attempt)
    day = Date.diff(today, start) + 1

    cond do
      attempt["edition_id"] != edition["id"] or
          not Management.active?(edition, attempt["person_id"]) ->
        :expired

      edition["access_days"] > 0 and day > edition["access_days"] ->
        :expired

      day < 1 ->
        :future

      lesson["id"] in attempt["done"] ->
        :done

      true ->
        release_status(course, attempt, lesson, day)
    end
  end

  def access_start(%{"course" => %{"mode" => "relative"}} = edition, attempt) do
    Enum.max([Date.from_iso8601!(edition["start"]), Date.from_iso8601!(attempt["started"])], Date)
  end

  def access_start(edition, _attempt), do: Date.from_iso8601!(edition["start"])

  defp release_status(course, attempt, lesson, day) do
    mode = course["mode"]

    cond do
      mode in ["scheduled", "relative", "hybrid"] and day < lesson["day"] ->
        :future

      mode in ["linear", "hybrid"] and previous_incomplete?(course, attempt, lesson) ->
        :prerequisite

      true ->
        :available
    end
  end

  defp previous_incomplete?(course, attempt, lesson) do
    course
    |> Course.lessons()
    |> Enum.take_while(&(&1["id"] != lesson["id"]))
    |> Enum.any?(&(&1["id"] not in attempt["done"]))
  end

  def next(edition, attempt, today) do
    choices =
      Enum.filter(
        Course.lessons(edition["course"]),
        &(status(edition, attempt, &1, today) == :available)
      )

    Enum.find(choices, &(&1["id"] == attempt["current"])) || List.first(choices)
  end

  def blocks(lesson), do: Enum.flat_map(lesson["topics"], & &1["blocks"])

  def update(edition, attempt, id, params, today) when is_map(params) do
    case accessible(edition, attempt, id, today) do
      {:ok, lesson, :available} ->
        answers =
          Enum.reduce(blocks(lesson), attempt["responses"], &record_response(&1, params, &2))

        {:ok, %{attempt | "responses" => answers, "current" => id}}

      {:ok, _, :done} ->
        {:ok, attempt}

      error ->
        error
    end
  end

  defp record_response(block, params, answers) do
    value = params[block["id"]]
    if accepted?(block, value), do: Map.put(answers, block["id"], value), else: answers
  end

  defp accepted?(%{"type" => type, "options" => options}, value) when type in ~w(quiz choice),
    do: value in Enum.map(Enum.with_index(options), fn {_, i} -> Integer.to_string(i) end)

  defp accepted?(%{"type" => "form", "options" => labels}, values) when is_map(values) do
    map_size(values) == length(labels) and
      Enum.all?(Enum.with_index(labels), fn {_, index} ->
        text = values[Integer.to_string(index)]
        is_binary(text) and byte_size(text) <= 2000
      end)
  end

  defp accepted?(%{"type" => "action"}, value), do: value in ["", "yes"]

  defp accepted?(%{"type" => "reflection"}, value),
    do: is_binary(value) and byte_size(value) <= 8000

  defp accepted?(_, _), do: false

  def score(course, lesson, responses) do
    questions = Enum.filter(blocks(lesson), &(&1["type"] == "quiz"))
    total = length(questions)
    threshold = Course.defaults(course)["pass_percent"]
    wrong = for q <- questions, responses[q["id"]] != to_string(q["answer"]), do: q["id"]
    unanswered = for q <- questions, not accepted?(q, responses[q["id"]]), do: q["id"]
    correct = total - length(wrong)
    percent = if total == 0, do: 100, else: div(100 * correct, total)
    missing = if percent >= threshold, do: unanswered, else: wrong

    %{
      total: total,
      correct: correct,
      percent: percent,
      threshold: threshold,
      passed?: missing == [],
      missing: missing
    }
  end

  def complete(edition, attempt, id, today) do
    case accessible(edition, attempt, id, today) do
      {:ok, _, :done} ->
        {:ok, attempt}

      {:ok, lesson, :available} ->
        missing =
          for b <- blocks(lesson),
              b["type"] != "quiz",
              not satisfied?(b, attempt["responses"][b["id"]]),
              do: b["id"]

        missing = score(edition["course"], lesson, attempt["responses"]).missing ++ missing

        finish(edition, attempt, id, today, missing)

      error ->
        error
    end
  end

  defp finish(edition, attempt, id, today, []) do
    updated = %{attempt | "done" => [id | attempt["done"]]}

    if percent(edition, updated) == 100,
      do: {:ok, %{updated | "completed" => Date.to_iso8601(today)}},
      else: {:ok, updated}
  end

  defp finish(_, _, _, _, missing), do: {:error, missing}

  defp accessible(edition, attempt, id, today) do
    with %{} = lesson <- Enum.find(Course.lessons(edition["course"]), &(&1["id"] == id)),
         state when state in [:available, :done] <- status(edition, attempt, lesson, today) do
      {:ok, lesson, state}
    else
      _ -> {:error, :locked}
    end
  end

  defp satisfied?(%{"type" => "choice"} = block, value), do: accepted?(block, value)

  defp satisfied?(%{"type" => "form"} = block, values) do
    accepted?(block, values) and Enum.all?(Map.values(values), &(String.trim(&1) != ""))
  end

  defp satisfied?(%{"type" => "action"}, val), do: val == "yes"

  defp satisfied?(%{"type" => "submission"}, val),
    do: SubmissionImage.valid?(val)

  defp satisfied?(_, _), do: true
end
