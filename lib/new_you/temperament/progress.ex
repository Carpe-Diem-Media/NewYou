if Mix.env() == :test do
  defmodule NewYou.Temperament.Progress do
    @moduledoc false
    alias NewYou.{Entitlements, Temperament.Candidate}
    @denied {:error, :unavailable}

    def valid?(%{binding: binding, locale: locale, revision: n, change: change} = input)
        when map_size(input) == 4 and is_integer(n) and n >= 0 and locale in ["en", "af"] and
               map_size(binding) == 4 do
      bounded?(change)
    end

    def valid?(_), do: false
    defp bounded?({:feedback, value}), do: is_boolean(value)

    defp bounded?(change) when map_size(change) == 1 do
      [{key, value}] = Map.to_list(change)
      is_binary(key) and byte_size(key) <= 128 and is_binary(value) and byte_size(value) <= 128
    end

    defp bounded?(_), do: false

    def view(row, binding) do
      Map.put(
        Map.take(row, [:id, :locale, :deadline, :revision, :answers, :feedback]),
        :binding,
        binding
      )
    end

    def presentation(row, binding) do
      with {:ok, %{digest: digest, subject: subject}} <-
             Ash.get(Candidate, row.candidate_id, authorize?: false),
           true <- digest == binding.digest,
           variants when is_map(variants) <- subject[row.locale] do
        {:ok, Enum.map(subject["scored"], &question(variants, &1))}
      else
        _ -> @denied
      end
    end

    defp question(variants, id) do
      %{"text" => label, "options" => options} = Map.fetch!(variants, id)

      choices =
        options
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {key, %{"text" => text}} -> {key, text} end)

      %{id: id, label: label, options: choices}
    end

    def save(row, right, binding, input, at) do
      with true <- input.binding == binding and input.locale == row.locale,
           {:ok, attrs} <- attributes(row, input.change) do
        cond do
          input.revision == row.revision ->
            persist(row, right, attrs, binding, at)

          input.revision + 1 == row.revision and Map.take(row, Map.keys(attrs)) == attrs ->
            view(row, binding)

          true ->
            @denied
        end
      else
        _ -> @denied
      end
    end

    # The revision identifies the predecessor. The field and its current value
    # identify the one edit that advanced it, without retaining prior answers.
    defp attributes(_, {:feedback, value}), do: {:ok, %{last_edit: "feedback", feedback: value}}

    defp attributes(row, change) do
      [{question, option}] = Map.to_list(change)

      with {:ok, %{subject: subject}} <- Ash.get(Candidate, row.candidate_id, authorize?: false),
           true <- question in subject["scored"],
           true <- is_map(get_in(subject, ["questions", question, "options", option])) do
        {:ok, %{last_edit: "answer:" <> question, answers: Map.merge(row.answers, change)}}
      else
        _ -> @denied
      end
    end

    defp persist(row, right, attrs, binding, at) do
      with {:ok, changes} <- claim(row, right, attrs, at),
           {:ok, updated} <-
             Ash.update(row, Map.put(changes, :revision, row.revision + 1),
               action: :save_progress,
               authorize?: false
             ) do
        view(updated, binding)
      else
        _ -> @denied
      end
    end

    defp claim(%{claim_id: nil}, right, %{answers: _} = attrs, at) do
      cycle = Ecto.UUID.generate()

      with :ok <- Entitlements.claim_assessment(right, cycle) do
        {:ok, Map.merge(attrs, %{claim_id: cycle, started_scoring_at: at})}
      end
    end

    defp claim(_, _, attrs, _), do: {:ok, attrs}
  end
end
