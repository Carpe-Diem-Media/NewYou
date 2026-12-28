defmodule NewYou.Learning.Editor do
  @moduledoc false
  alias NewYou.Learning.Course

  @children %{
    "course" => "modules",
    "modules" => "lessons",
    "lessons" => "topics",
    "topics" => "blocks"
  }
  @types Course.types()
  @invalid {:error, "Check the fields and try again."}

  def types, do: @types

  def selection(course, ui) do
    {item, kind, path} = locate(course, "course", ui["selected"], []) || {course, "course", []}

    topic =
      case kind do
        "blocks" -> get_in(course, Enum.drop(path, -2))
        "topics" -> item
        "lessons" -> List.first(item["topics"])
        _ -> nil
      end

    {item, kind, topic}
  end

  def change(course, ui, "editor-save", %{"item_id" => id} = params),
    do: change(course, ui, "editor-save", params |> Map.delete("item_id") |> Map.put("id", id))

  def change(course, ui, event, %{"id" => id} = params) when is_binary(id) do
    case locate(course, "course", id, []) do
      nil -> {:error, "This item is no longer available."}
      {item, kind, path} -> apply_event(event, course, ui, item, kind, path, params)
    end
  end

  def change(_, _, _, _), do: @invalid

  defp locate(%{"id" => id} = item, kind, id, path), do: {item, kind, path}

  defp locate(item, kind, id, path) do
    key = @children[kind]

    item
    |> Map.get(key, [])
    |> Enum.with_index()
    |> Enum.find_value(fn {child, index} ->
      locate(child, key, id, path ++ [key, Access.at(index)])
    end)
  end

  defp apply_event("editor-select", course, ui, item, _, _, _), do: selected(course, ui, item)

  defp apply_event("editor-add", course, ui, item, kind, path, params) do
    key = @children[kind]

    child =
      case {key, params["type"]} do
        {"modules", nil} -> Course.module()
        {"lessons", nil} -> Course.lesson()
        {"topics", nil} -> Course.topic()
        {"blocks", type} when type in @types -> Course.block(type)
        _ -> nil
      end

    if child do
      selected(put_in(course, path ++ [key], item[key] ++ [child]), ui, child)
    else
      @invalid
    end
  end

  defp apply_event("editor-save", course, ui, item, kind, path, params) do
    with {:ok, fields} <- fields(kind, item, params),
         true <- present?(params["title"]) do
      updated = item |> Map.merge(fields) |> Map.put("title", String.trim(params["title"]))
      selected(if(path == [], do: updated, else: put_in(course, path, updated)), ui, updated)
    else
      false -> {:error, "Enter a title."}
      error -> error
    end
  end

  defp apply_event(event, course, ui, item, _kind, path, _)
       when path != [] and event in ~w(editor-up editor-down editor-remove) do
    list_path = Enum.drop(path, -1)
    siblings = get_in(course, list_path)
    index = Enum.find_index(siblings, &(&1["id"] == item["id"]))
    target = if event == "editor-up", do: index - 1, else: index + 1

    cond do
      event == "editor-remove" and length(siblings) == 1 ->
        {:error, "Keep at least one item in each section."}

      event == "editor-remove" ->
        parent = parent_item(course, Enum.drop(path, -2))
        selected(put_in(course, list_path, List.delete_at(siblings, index)), ui, parent)

      target in 0..(length(siblings) - 1) ->
        selected(put_in(course, list_path, Enum.slide(siblings, index, target)), ui, item)

      true ->
        @invalid
    end
  end

  defp apply_event(_, _, _, _, _, _, _), do: @invalid

  defp parent_item(course, []), do: course
  defp parent_item(course, path), do: get_in(course, path)

  defp selected(course, ui, item), do: {:ok, course, Map.put(ui, "selected", item["id"])}

  defp fields(
         "course",
         _,
         %{"mode" => mode, "duration" => duration, "cover" => cover, "summary" => summary} = p
       )
       when mode in ~w(free linear scheduled relative hybrid) and is_binary(summary) and
              is_binary(cover) do
    with n when is_integer(n) <- if(duration == "0", do: 0, else: positive(duration)),
         true <- Course.safe_url?(cover) do
      {:ok,
       %{
         "mode" => mode,
         "duration" => n,
         "cover" => cover,
         "summary" => summary,
         "certificate" => p["certificate"] == "true"
       }}
    else
      _ -> {:error, "Check the duration and cover URL."}
    end
  end

  defp fields("lessons", _, %{"layout" => layout, "day" => day})
       when layout in ~w(reading video exercise) do
    case positive(day) do
      nil -> {:error, "Enter a release day starting at 1."}
      n -> {:ok, %{"layout" => layout, "day" => n}}
    end
  end

  defp fields(kind, _, _) when kind in ~w(modules topics), do: {:ok, %{}}

  defp fields("blocks", %{"type" => "form"}, %{"options" => options, "body" => body})
       when is_binary(options) do
    labels = options |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    if labels != [] and present?(body),
      do: {:ok, %{"body" => body, "options" => labels}},
      else: {:error, "Enter instructions and at least one form field."}
  end

  defp fields("blocks", %{"type" => "quiz"}, %{
         "options" => options,
         "answer" => answer,
         "feedback" => feedback,
         "body" => body
       })
       when is_binary(options) do
    choices = options |> String.split(~r/\r?\n/) |> Enum.map(&String.trim/1)
    n = positive(answer)

    if present?(body) and present?(feedback) and length(choices) >= 2 and
         Enum.all?(choices, &present?/1) and is_integer(n) and n <= length(choices) do
      {:ok, %{"options" => choices, "answer" => n - 1, "feedback" => feedback, "body" => body}}
    else
      {:error, "Enter a question, at least two choices, a matching answer number and feedback."}
    end
  end

  defp fields("blocks", %{"type" => type}, %{"body" => body, "url" => url})
       when type in ~w(image video audio download) and is_binary(url) do
    if present?(body) and present?(url) and Course.safe_url?(url),
      do: {:ok, %{"body" => body, "url" => url}},
      else: {:error, "Provide accessible text and a valid media URL."}
  end

  defp fields("blocks", %{"type" => type}, %{"body" => body})
       when type in ~w(text table reflection action submission) do
    if present?(body),
      do: {:ok, %{"body" => body}},
      else: {:error, "Enter content for this block."}
  end

  defp fields(_, _, _), do: @invalid

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp positive(value) when is_binary(value) and byte_size(value) <= 9 do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp positive(_), do: nil
end
