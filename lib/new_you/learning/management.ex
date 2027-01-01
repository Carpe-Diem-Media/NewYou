defmodule NewYou.Learning.Management do
  @moduledoc "Edition, synthetic roster and submission operations for the learning workspace."
  alias NewYou.Learning.{Course, Progress}

  @invalid {:error, "Check the selected item and try again."}
  @duplicate {:error, "That learner is already on the list."}
  @person_error {:error, "Enter a fictional name and an address ending in @example.test."}

  @doc "Applies one management event to the current workspace and transient UI."
  @spec change(map(), map(), String.t(), map(), Date.t()) ::
          {:ok, map(), map()} | {:error, String.t()}
  def change(data, ui, "manage-publish", %{"id" => id}, _) do
    if Enum.any?(data["courses"], &(&1["id"] == id)) do
      {:ok, data, ui |> Map.delete("reuse") |> Map.put("publish", id)}
    else
      @invalid
    end
  end

  def change(data, ui, "manage-filter", %{"query" => query, "status" => status}, _)
      when is_binary(query) and status in ["all", "active", "suspended", "completed"] do
    {:ok, data, Map.merge(ui, %{"query" => query, "status" => status})}
  end

  def change(data, ui, "manage-reuse", %{"edition" => id}, _) do
    with %{} = edition <- Enum.find(data["editions"], &(&1["id"] == id)),
         course_id = edition["course"]["id"],
         true <- Enum.any?(data["courses"], &(&1["id"] == course_id)) do
      {:ok, data, Map.merge(ui, %{"publish" => course_id, "reuse" => id})}
    else
      _ -> @invalid
    end
  end

  def change(data, ui, event, %{"edition" => id} = params, _)
      when event in ["manage-pause", "manage-resume", "manage-suspend", "manage-restore"] do
    with %{} = edition <- Enum.find(data["editions"], &(&1["id"] == id)),
         true <-
           event in ["manage-pause", "manage-resume"] or params["person"] in edition["members"] do
      suspended = Map.get(edition, "suspended", [])
      person = params["person"]

      updated =
        case event do
          "manage-pause" -> Map.put(edition, "paused", true)
          "manage-resume" -> Map.put(edition, "paused", false)
          "manage-suspend" -> Map.put(edition, "suspended", Enum.uniq([person | suspended]))
          "manage-restore" -> Map.put(edition, "suspended", List.delete(suspended, person))
        end

      {:ok, %{data | "editions" => replace(data["editions"], edition, updated)}, ui}
    else
      _ -> @invalid
    end
  end

  def change(data, ui, "manage-create", params, today) when is_map(params) do
    members = params["members"]
    people = MapSet.new(data["people"], & &1["id"])
    name = clean(params["name"])

    with %{} = course <- Enum.find(data["courses"], &(&1["id"] == ui["publish"])),
         true <- String.length(name) in 1..100,
         {:ok, start} <- Date.from_iso8601(clean(params["start"])),
         {days, ""} when days >= 0 <- Integer.parse(clean(params["access_days"])),
         :ok <- check_course(course, days),
         true <- is_list(members) and members != [],
         true <- Enum.all?(members, &MapSet.member?(people, &1)) do
      version =
        data["editions"]
        |> Enum.filter(&(&1["course"]["id"] == course["id"]))
        |> Enum.map(& &1["version"])
        |> Enum.max(fn -> 0 end)

      edition = %{
        "id" => Course.id(),
        "course" => course,
        "name" => name,
        "start" => Date.to_iso8601(start),
        "access_days" => days,
        "members" => Enum.uniq(members),
        "version" => version + 1
      }

      updated = %{data | "editions" => [edition | data["editions"]]}

      {:ok, start_relative(updated, edition, edition["members"], today),
       Map.drop(ui, ["publish", "reuse"])}
    else
      {:error, message} = error when is_binary(message) ->
        error

      _ ->
        {:error,
         "Check the draft, edition name, start date and access days. Select at least one learner."}
    end
  end

  def change(data, ui, "manage-enrol", %{"edition" => id, "members" => members}, today)
      when is_list(members) and members != [] do
    with %{} = ed <- Enum.find(data["editions"], &(&1["id"] == id)),
         available = Enum.map(data["people"], & &1["id"]) -- ed["members"],
         true <- Enum.all?(members, &(&1 in available)) do
      updated = %{ed | "members" => ed["members"] ++ Enum.uniq(members)}

      data = %{data | "editions" => replace(data["editions"], ed, updated)}

      {:ok, start_relative(data, updated, Enum.uniq(members), today), ui}
    else
      _ -> @invalid
    end
  end

  def change(data, ui, "manage-add", params, _) when is_map(params) do
    case classify(params["name"], params["email"], emails(data)) do
      %{"status" => "ready"} = row -> add(data, ui, [row])
      %{"status" => "duplicate"} -> @duplicate
      _ -> @person_error
    end
  end

  def change(data, ui, "manage-preview", %{"rows" => rows}, _) when is_binary(rows) do
    {preview, _} =
      rows
      |> String.split(~r/\R/u, trim: true)
      |> Enum.map(&columns/1)
      |> Enum.drop_while(
        &(Enum.map(&1, fn col -> String.downcase(col) end) in [
            ["name", "email"],
            ["naam", "epos"],
            ["naam", "e-pos"]
          ])
      )
      |> Enum.map_reduce(emails(data), fn
        [name, email], seen ->
          row = classify(name, email, seen)
          {row, MapSet.put(seen, row["email"])}

        _, seen ->
          {%{"status" => "invalid"}, seen}
      end)

    if preview == [], do: @person_error, else: {:ok, data, Map.put(ui, "preview", preview)}
  end

  def change(data, %{"preview" => preview} = ui, "manage-confirm", _, _) do
    ready = Enum.filter(preview, &(&1["status"] == "ready"))
    existing = emails(data)

    if ready != [] and not Enum.any?(ready, &MapSet.member?(existing, &1["email"])) do
      add(data, ui, ready)
    else
      {:error, "Preview the list again and check for new learners."}
    end
  end

  def change(data, ui, "manage-cancel", %{"key" => key}, _) when key in ["publish", "preview"] do
    {:ok, data, Map.drop(ui, if(key == "publish", do: [key, "reuse"], else: [key]))}
  end

  def change(
        data,
        ui,
        "manage-feedback",
        %{"attempt" => id, "block" => block, "feedback" => value},
        _
      ) do
    feedback = clean(value)

    with true <- String.length(feedback) in 1..1000,
         %{} = attempt <- Enum.find(data["attempts"], &(&1["id"] == id)),
         %{} = edition <- Enum.find(data["editions"], &(&1["id"] == attempt["edition_id"])),
         true <- Enum.any?(submissions(edition, attempt), &(&1.id == block)) do
      updated = put_in(attempt, ["feedback", block], feedback)

      attempts = replace(data["attempts"], attempt, updated)

      {:ok, %{data | "attempts" => attempts}, ui}
    else
      _ -> {:error, "Choose a submitted image and enter feedback."}
    end
  end

  def change(_, _, _, _, _), do: @invalid

  @doc "Membership access independent of lesson release and expiry dates."
  @spec active?(map(), String.t()) :: boolean()
  def active?(edition, person_id) do
    person_id in edition["members"] and not Map.get(edition, "paused", false) and
      person_id not in Map.get(edition, "suspended", [])
  end

  def summary(edition, attempts) do
    members = MapSet.new(edition["members"])
    enrolled = MapSet.size(members)

    records =
      for attempt <- attempts,
          attempt["edition_id"] == edition["id"],
          MapSet.member?(members, attempt["person_id"]),
          into: %{},
          do: {attempt["person_id"], attempt}

    completed = Enum.count(records, fn {_, a} -> a["completed"] != nil end)
    started = Enum.count(records, fn {_, a} -> a["current"] != nil or a["completed"] != nil end)

    %{
      edition: edition,
      attempts: records,
      enrolled: enrolled,
      completed: completed,
      started: started,
      rate: div(100 * completed, max(enrolled, 1))
    }
  end

  @doc "Aggregate counts only, with quoted cells and spreadsheet formula protection."
  def csv(summaries, lang) do
    header =
      if lang == "af",
        do: "Uitgawe,Weergawe,Ingeskryf,Begin,Voltooi,Voltooiing (%)",
        else: "Edition,Version,Enrolled,Started,Completed,Completion (%)"

    rows =
      for row <- summaries do
        name = String.trim(row.edition["name"])
        safe = if String.starts_with?(name, ["=", "+", "-", "@"]), do: "'" <> name, else: name
        quoted = ~s("#{String.replace(safe, ~s("), ~s(""))}")

        Enum.join(
          [quoted, row.edition["version"], row.enrolled, row.started, row.completed, row.rate],
          ","
        )
      end

    Enum.join([header | rows], "\r\n")
  end

  @doc "Projects only image submissions from this member's published edition."
  @spec submissions(map(), map()) :: [map()]
  def submissions(edition, attempt) do
    for lesson <- Course.lessons(edition["course"]),
        attempt["edition_id"] == edition["id"],
        attempt["person_id"] in edition["members"],
        topic <- lesson["topics"],
        %{"type" => "submission", "id" => id} = block <- topic["blocks"],
        image = attempt["responses"][id],
        is_binary(image) and
          Regex.match?(~r/\Adata:image\/(jpeg|png);base64,[A-Za-z0-9+\/]+=*\z/, image) do
      %{
        id: id,
        lesson: lesson["title"],
        title: block["title"],
        image: image,
        feedback: attempt["feedback"][id]
      }
    end
  end

  defp replace(list, old, new),
    do: Enum.map(list, fn item -> if item == old, do: new, else: item end)

  defp check_course(course, days) do
    if Course.ready?(course, days),
      do: :ok,
      else:
        {:error,
         "Check the cover image, complete each block and make sure release days fit the course and access period."}
  end

  defp start_relative(data, %{"course" => %{"mode" => "relative"}} = edition, members, today) do
    start = Enum.max([today, Date.from_iso8601!(edition["start"])], Date)
    attempts = Enum.map(members, &Progress.attempt(edition, &1, start))
    Map.update!(data, "attempts", &(attempts ++ &1))
  end

  defp start_relative(data, _, _, _), do: data

  defp columns(line) do
    separator = if String.contains?(line, "\t"), do: "\t", else: ~r/,(?=(?:[^"]*"[^"]*")*[^"]*$)/

    line
    |> String.split(separator)
    |> Enum.map(fn value ->
      value |> String.trim() |> String.trim("\"") |> String.replace("\"\"", "\"")
    end)
  end

  defp classify(name, email, seen) do
    name = clean(name)
    email = String.downcase(clean(email))

    cond do
      String.length(name) not in 1..80 or
          not Regex.match?(~r/\A[a-z0-9][a-z0-9._+-]{0,63}@example\.test\z/, email) ->
        %{"status" => "invalid"}

      MapSet.member?(seen, email) ->
        %{"status" => "duplicate", "email" => email}

      true ->
        %{"status" => "ready", "name" => name, "email" => email}
    end
  end

  defp add(data, ui, rows) do
    people =
      Enum.map(rows, fn row ->
        %{"id" => Course.id(), "name" => row["name"], "email" => row["email"]}
      end)

    {:ok, %{data | "people" => data["people"] ++ people}, Map.delete(ui, "preview")}
  end

  defp emails(data), do: MapSet.new(data["people"], &String.downcase(&1["email"]))
  defp clean(value) when is_binary(value), do: String.trim(value)
  defp clean(_), do: ""
end
