defmodule NewYou.Learning.Course do
  @moduledoc "Pure course authoring data and JSON interchange for the learning workspace."

  @types ~w(text image video audio table quiz choice form reflection action submission download)
  @modes ~w(free linear scheduled relative hybrid)
  @layouts ~w(reading video exercise)

  def types, do: @types
  def id, do: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)

  @defaults %{
    "pass_percent" => 100,
    "award" => %{"title" => "", "issuer" => "", "message" => "", "template" => "classic"}
  }

  def defaults(course), do: Map.merge(@defaults, course)

  def new do
    %{
      "id" => id(),
      "title" => "Untitled course",
      "summary" => "",
      "cover" => "/images/guide/hills.jpg",
      "mode" => "free",
      "duration" => 0,
      "certificate" => false,
      "modules" => [module()]
    }
    |> defaults()
  end

  def module, do: %{"id" => id(), "title" => "Untitled module", "lessons" => [lesson()]}

  def lesson,
    do: %{
      "id" => id(),
      "title" => "Untitled lesson",
      "day" => 1,
      "layout" => "reading",
      "topics" => [topic()]
    }

  def topic, do: %{"id" => id(), "title" => "Untitled topic", "blocks" => [block("text")]}

  def block(type) when type in @types do
    %{
      "id" => id(),
      "type" => type,
      "title" => "",
      "body" => "",
      "url" => "",
      "options" => [],
      "answer" => 0,
      "feedback" => ""
    }
  end

  def lessons(%{"modules" => modules}) do
    Enum.flat_map(modules, & &1["lessons"])
  end

  def safe_url?(""), do: true

  def safe_url?("/images/guide/" <> path) do
    path != "" and Regex.match?(~r/\A[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+)*\.[A-Za-z0-9]+\z/, path)
  end

  def safe_url?(url) when is_binary(url) do
    uri = URI.parse(url)

    uri.scheme == "https" and is_binary(uri.host) and uri.host != "" and
      is_nil(uri.userinfo) and not Regex.match?(~r/[\x00-\x20\x7f\\]/, url)
  end

  def safe_url?(_), do: false

  def valid?(course) do
    case validate(course, :course) do
      {:ok, ids} -> length(ids) == MapSet.size(MapSet.new(ids))
      :error -> false
    end
  end

  def ready?(course, access_days) do
    valid?(course) and present?(course["title"]) and present?(course["cover"]) and
      Enum.all?(course["modules"], &present?(&1["title"])) and
      Enum.all?(lessons(course), &ready_lesson?(&1, course, access_days))
  end

  defp ready_lesson?(lesson, course, access_days) do
    present?(lesson["title"]) and reachable?(course, lesson, access_days) and
      Enum.all?(lesson["topics"], &ready_topic?/1)
  end

  defp ready_topic?(topic),
    do: present?(topic["title"]) and Enum.all?(topic["blocks"], &ready_block?/1)

  def reachable?(%{"mode" => mode, "duration" => duration}, lesson, access_days)
      when mode in ~w(scheduled relative hybrid) do
    Enum.all?([duration, access_days], &(&1 == 0 or lesson["day"] <= &1))
  end

  def reachable?(_, _, _), do: true

  def ready_block?(block) do
    present?(block["body"]) and
      case block["type"] do
        "form" ->
          ready_options?(block["options"], 1)

        "choice" ->
          ready_options?(block["options"], 2)

        "quiz" ->
          ready_quiz?(block)

        "submission" ->
          present?(block["title"])

        media when media in ~w(image audio video download) ->
          block["url"] != ""

        _ ->
          true
      end
  end

  defp ready_options?(options, minimum),
    do: length(options) >= minimum and Enum.all?(options, &present?/1)

  defp ready_quiz?(block) do
    options = block["options"]

    length(options) >= 2 and block["answer"] < length(options) and
      Enum.all?(options, &present?/1) and present?(block["feedback"])
  end

  defp present?(text), do: String.trim(text) != ""

  def export_json(course), do: Jason.encode!(course)

  def import_json(text) when is_binary(text) do
    with {:ok, course} <- Jason.decode(text),
         true <- valid?(course) do
      {:ok, renew_ids(defaults(course), :course)}
    else
      _ -> {:error, :invalid_course}
    end
  end

  def import_json(_), do: {:error, :invalid_course}

  defp validate(course, :course)
       when is_map(course) and not is_map_key(course, "award") and
              not is_map_key(course, "pass_percent"),
       do: validate(defaults(course), :course)

  defp validate(map, kind) when is_map(map) do
    {keys, children, child_kind} = schema(kind)

    if MapSet.new(Map.keys(map)) == MapSet.new(keys) and fields_valid?(map, kind) and
         (is_nil(children) or (is_list(map[children]) and map[children] != [])) do
      children = if children, do: map[children], else: []

      Enum.reduce_while(children, {:ok, [map["id"]]}, &collect_ids(&1, child_kind, &2))
    else
      :error
    end
  end

  defp validate(_, _), do: :error

  defp collect_ids(child, kind, {:ok, ids}) do
    case validate(child, kind) do
      {:ok, child_ids} -> {:cont, {:ok, child_ids ++ ids}}
      :error -> {:halt, :error}
    end
  end

  defp schema(:course),
    do:
      {~w(id title summary cover mode duration certificate pass_percent award modules), "modules",
       :module}

  defp schema(:module), do: {~w(id title lessons), "lessons", :lesson}
  defp schema(:lesson), do: {~w(id title day layout topics), "topics", :topic}
  defp schema(:topic), do: {~w(id title blocks), "blocks", :block}
  defp schema(:block), do: {~w(id type title body url options answer feedback), nil, nil}

  defp fields_valid?(m, kind) do
    is_binary(m["id"]) and m["id"] != "" and is_binary(m["title"]) and fields_for?(m, kind)
  end

  defp fields_for?(m, :course),
    do:
      is_binary(m["summary"]) and safe_url?(m["cover"]) and m["mode"] in @modes and
        is_integer(m["duration"]) and m["duration"] >= 0 and is_boolean(m["certificate"]) and
        m["pass_percent"] in 1..100 and valid_award?(m["award"])

  defp fields_for?(_, :module), do: true

  defp fields_for?(m, :lesson),
    do: is_integer(m["day"]) and m["day"] >= 1 and m["layout"] in @layouts

  defp fields_for?(_, :topic), do: true

  defp fields_for?(m, :block),
    do:
      m["type"] in @types and is_binary(m["body"]) and safe_url?(m["url"]) and
        is_list(m["options"]) and Enum.all?(m["options"], &is_binary/1) and
        is_integer(m["answer"]) and m["answer"] >= 0 and is_binary(m["feedback"])

  defp valid_award?(%{"template" => template} = award) do
    map_size(award) == 4 and template in ~w(classic modern) and
      Enum.all?([{"title", 100}, {"issuer", 100}, {"message", 300}], fn {key, limit} ->
        is_binary(award[key]) and String.length(award[key]) <= limit
      end)
  end

  defp valid_award?(_), do: false

  defp renew_ids(map, kind) do
    {_, children, child_kind} = schema(kind)
    map = Map.put(map, "id", id())

    if children,
      do: Map.update!(map, children, &Enum.map(&1, fn child -> renew_ids(child, child_kind) end)),
      else: map
  end
end
