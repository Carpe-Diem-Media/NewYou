defmodule NewYou.Learning.Assessment do
  @moduledoc "Quiz and certificate settings for editable learning courses."
  alias NewYou.Learning.Course

  @invalid {:error, :invalid}

  def selected(data, ui) do
    courses = data["courses"]
    course = Enum.find(courses, &(&1["id"] == ui["assessment_course"])) || List.first(courses)
    if course, do: Course.defaults(course)
  end

  def change(data, ui, "assessment-course", %{"course_id" => id}) do
    if Enum.any?(data["courses"], &(&1["id"] == id)) do
      ui = ui |> Map.drop(~w(award_preview quiz_search)) |> Map.put("assessment_course", id)
      {:ok, data, ui}
    else
      @invalid
    end
  end

  def change(data, ui, "assessment-search", %{"query" => query})
      when is_binary(query) and byte_size(query) <= 800,
      do: {:ok, data, Map.put(ui, "quiz_search", query)}

  def change(data, ui, event, %{"course_id" => id} = params) do
    with %{"id" => ^id} = course <- selected(data, ui),
         %{} = draft <- apply_settings(course, event, params),
         true <- Course.valid?(draft) do
      if event == "assessment-preview" do
        {:ok, data, Map.put(ui, "award_preview", Map.take(draft, ~w(award certificate)))}
      else
        courses =
          List.replace_at(
            data["courses"],
            Enum.find_index(data["courses"], &(&1["id"] == id)),
            draft
          )

        {:ok, %{data | "courses" => courses}, Map.delete(ui, "award_preview")}
      end
    else
      _ -> @invalid
    end
  end

  def change(_, _, _, _), do: @invalid

  defp apply_settings(course, "assessment-quiz", %{"pass_percent" => value})
       when is_binary(value) and byte_size(value) in 1..3 do
    case Integer.parse(value) do
      {percent, ""} when percent in 1..100 -> Map.put(course, "pass_percent", percent)
      _ -> @invalid
    end
  end

  defp apply_settings(course, event, %{"certificate" => enabled} = params)
       when event in ~w(assessment-preview assessment-award) and enabled in ~w(true false) do
    award = Map.take(params, ~w(title issuer message template))
    %{course | "certificate" => enabled == "true", "award" => award}
  end

  defp apply_settings(_, _, _), do: @invalid
end
