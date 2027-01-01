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
  @invalid {:error, :invalid}

  def types, do: @types

  def drafts(course, courses) do
    [course | Enum.reject(courses || [], &(&1["id"] == course["id"]))]
  end

  def questions(courses) do
    for course <- courses,
        lesson <- Course.lessons(course),
        topic <- lesson["topics"],
        block <- topic["blocks"],
        block["type"] == "quiz",
        do: {course, block}
  end

  def media_urls(courses, type) do
    curated =
      case type do
        "image" -> ~w(hills.jpg forest.jpg mountains.jpg meadow.jpg sunrise.jpg journal.jpg)
        "video" -> ~w(flower.mp4)
        _ -> []
      end

    existing =
      Enum.flat_map(courses, fn course ->
        covers = if type == "image", do: [course["cover"]], else: []

        blocks =
          for lesson <- Course.lessons(course),
              topic <- lesson["topics"],
              block <- topic["blocks"],
              block["type"] == type,
              do: block["url"]

        covers ++ blocks
      end)

    (Enum.map(curated, &("/images/guide/" <> &1)) ++ existing)
    |> Enum.filter(&(is_binary(&1) and &1 != "" and Course.safe_url?(&1)))
    |> Enum.uniq()
  end

  def copy_question(course, ui, courses, params) do
    with %{"topic_id" => topic_id, "source_course_id" => source_id, "source_block_id" => block_id} <-
           params,
         {_, _, %{"id" => ^topic_id}} <- selection(course, ui),
         {topic, "topics", path} <- locate(course, "course", topic_id, []),
         %{} = source <- Enum.find(drafts(course, courses), &(&1["id"] == source_id)),
         {%{"type" => "quiz"} = block, "blocks", _} <- locate(source, "course", block_id, []) do
      copy = renew_ids(block, "blocks")
      selected(put_in(course, path ++ ["blocks"], topic["blocks"] ++ [copy]), ui, copy)
    else
      _ -> @invalid
    end
  end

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

  def change(course, ui, event, %{"item_id" => id} = params)
      when event in ~w(editor-save editor-move),
      do: change(course, ui, event, params |> Map.delete("item_id") |> Map.put("id", id))

  def change(course, ui, event, %{"id" => id} = params) when is_binary(id) do
    case locate(course, "course", id, []) do
      nil -> {:error, :unavailable}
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

  defp apply_event("editor-duplicate", course, ui, item, kind, path, _)
       when path != [] do
    list_path = Enum.drop(path, -1)
    siblings = get_in(course, list_path)
    index = Enum.find_index(siblings, &(&1["id"] == item["id"]))
    copy = renew_ids(item, kind)
    selected(put_in(course, list_path, List.insert_at(siblings, index + 1, copy)), ui, copy)
  end

  defp apply_event("editor-move", course, ui, item, kind, path, params)
       when kind in ~w(modules lessons topics) do
    with target_id when is_binary(target_id) <- params["target_id"],
         {_parent, parent_kind, parent_path} <- locate(course, "course", target_id, []),
         ^kind <- @children[parent_kind],
         source_path = Enum.drop(path, -1),
         target_path = parent_path ++ [kind],
         siblings = get_in(course, source_path),
         target_items = get_in(course, target_path),
         index = Enum.find_index(siblings, &(&1["id"] == item["id"])),
         position when is_integer(position) <-
           move_position(params["position"], length(target_items)),
         true <- position >= 0 and position <= length(target_items) do
      cond do
        source_path != target_path and length(siblings) == 1 ->
          {:error, :last_item}

        source_path == target_path ->
          position = insertion_index(position, index)
          reordered = siblings |> List.delete_at(index) |> List.insert_at(position, item)
          selected(put_in(course, source_path, reordered), ui, item)

        true ->
          # Removing a sibling can change indexed paths, so find the destination again.
          without = put_in(course, source_path, List.delete_at(siblings, index))
          {destination, _, destination_path} = locate(without, "course", target_id, [])
          updated = List.insert_at(destination[kind], position, item)
          selected(put_in(without, destination_path ++ [kind], updated), ui, item)
      end
    else
      _ -> @invalid
    end
  end

  defp apply_event("editor-save", course, ui, item, kind, path, params) do
    with {:ok, fields} <- fields(kind, item, params),
         true <- present?(params["title"]) do
      updated = item |> Map.merge(fields) |> Map.put("title", String.trim(params["title"]))
      selected(if(path == [], do: updated, else: put_in(course, path, updated)), ui, updated)
    else
      false -> {:error, :title}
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
        {:error, :last_item}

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

  defp insertion_index(position, index) when position > index, do: position - 1
  defp insertion_index(position, _), do: position

  defp move_position("end", length), do: length

  defp move_position(value, _) when is_binary(value) and byte_size(value) <= 9 do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp move_position(_, _), do: nil

  defp renew_ids(item, kind) do
    item = Map.put(item, "id", Course.id())

    case @children[kind] do
      nil -> item
      key -> Map.update!(item, key, &Enum.map(&1, fn child -> renew_ids(child, key) end))
    end
  end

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
         true <- present?(cover) and Course.safe_url?(cover) do
      {:ok,
       %{
         "mode" => mode,
         "duration" => n,
         "cover" => cover,
         "summary" => summary,
         "certificate" => p["certificate"] == "true"
       }}
    else
      _ -> {:error, :course}
    end
  end

  defp fields("lessons", _, %{"layout" => layout, "day" => day})
       when layout in ~w(reading video exercise) do
    case positive(day) do
      nil -> {:error, :day}
      n -> {:ok, %{"layout" => layout, "day" => n}}
    end
  end

  defp fields(kind, _, _) when kind in ~w(modules topics), do: {:ok, %{}}

  defp fields("blocks", %{"type" => "form"}, %{"options" => options, "body" => body})
       when is_binary(options) do
    labels = options |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    if labels != [] and present?(body),
      do: {:ok, %{"body" => body, "options" => labels}},
      else: {:error, :form}
  end

  defp fields("blocks", %{"type" => "choice"} = block, %{"options" => options, "body" => body})
       when is_binary(options) do
    choices = options |> String.split("\n") |> Enum.map(&String.trim/1)
    fields = %{"body" => body, "options" => choices}

    if Course.ready_block?(Map.merge(block, fields)), do: {:ok, fields}, else: {:error, :choice}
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
      {:error, :quiz}
    end
  end

  defp fields("blocks", %{"type" => type}, %{"body" => body, "url" => url})
       when type in ~w(image video audio download) and is_binary(url) do
    if present?(body) and present?(url) and Course.safe_url?(url),
      do: {:ok, %{"body" => body, "url" => url}},
      else: {:error, :media}
  end

  defp fields("blocks", %{"type" => type}, %{"body" => body})
       when type in ~w(text table reflection action submission) do
    if present?(body),
      do: {:ok, %{"body" => body}},
      else: {:error, :content}
  end

  defp fields(_, _, _), do: @invalid

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp positive(<<first, _::binary>> = value) when first in ?0..?9 and byte_size(value) <= 9 do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp positive(_), do: nil
end
