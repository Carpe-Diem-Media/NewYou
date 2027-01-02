if Mix.env() == :test do
  defmodule NewYou.Temperament.ExternalAssessmentSource do
    @moduledoc """
    A controlled external assessment source for isolated TEST owner operations.

    A privileged local fixture must independently verify and register the exact
    candidate digest, synthetic author, candidate version, private packet and
    method provenance before any domain operation. This module never installs
    receipts, reads files, imports private text from an untrusted request, or
    grants an actor permission. The local registry is configuration, not a
    request field or production methodology authority.

    An exact immutable receipt is required at every supported owner validation.
    Configure this registry before the isolated fixture starts; live registry
    mutation is not an authorization/transaction protocol. No external package
    becomes a generic participant, browser or production source.
    """

    @invalid {:error, :invalid_candidate}
    @source "external-test-v1"
    @ticket "WELL-607"
    @registry :external_assessment_source_receipts
    @max_questions 128
    @max_version 2_147_483_647

    @doc """
    Validate the closed package, verify its separately configured owner receipt,
    and return only the exact digest and pure semantic method provenance.
    """
    @spec validate(term(), term()) :: {:ok, map()} | {:error, :invalid_candidate}
    def validate(subject, author_id) do
      with true <- uuid?(author_id),
           {:ok, method, receipt} <- method(subject),
           method_digest = hash(method),
           true <- method_digest === receipt["method_digest"],
           digest = hash(subject),
           true <- registered?(receipt, author_id, subject["version"], digest) do
        {:ok,
         %{
           digest: digest,
           method: method,
           method_pin: %{id: method.id, version: method.version, digest: method_digest}
         }}
      else
        _ -> @invalid
      end
    end

    defp method(
           %{
             "source" => @source,
             "requirements" => ~w(methodology content en af editorial),
             "version" => version,
             "policy" => %{"kind" => "equal-unit-v1", "axes" => axes} = policy,
             "scored" => scored,
             "questions" => questions,
             "en" => en,
             "af" => af,
             "tie_breaks" => [],
             "distance_thresholds" => [],
             "receipt" => receipt
           } = subject
         )
         when map_size(subject) == 11 and map_size(policy) == 2 and
                is_integer(version) and version in 1..@max_version do
      with true <- valid_axes?(axes) and valid_receipt?(receipt),
           true <- matching_inventory?(questions, en, af),
           {:ok, empty} when map_size(empty) == 0 <- consume(scored, questions),
           {:ok, mapping} <- semantic_mapping(questions, en, af, axes) do
        method = %{
          id: receipt["method_id"],
          version: receipt["method_version"],
          policy: :equal_unit,
          axes: axes,
          locale_digests: receipt["locale_digests"],
          questions: mapping
        }

        {:ok, method, receipt}
      else
        _ -> @invalid
      end
    end

    defp method(_), do: @invalid

    defp valid_axes?([a, b, c, d] = axes),
      do: Enum.all?([a, b, c, d], &identifier?/1) and MapSet.size(MapSet.new(axes)) == 4

    defp valid_axes?(_), do: false

    defp valid_receipt?(
           %{
             "id" => id,
             "ticket" => @ticket,
             "packet_digest" => packet_digest,
             "method_id" => method_id,
             "method_version" => method_version,
             "method_digest" => method_digest,
             "locale_digests" => %{"en" => en, "af" => af} = locales
           } = receipt
         )
         when map_size(receipt) == 7 and map_size(locales) == 2 and
                is_integer(method_version) and method_version in 1..@max_version do
      identifier?(id) and identifier?(method_id) and
        Enum.all?([packet_digest, method_digest, en, af], &digest?/1)
    end

    defp valid_receipt?(_), do: false

    defp matching_inventory?(questions, en, af)
         when is_map(questions) and not is_map_key(questions, :__struct__) and
                is_map(en) and not is_map_key(en, :__struct__) and
                is_map(af) and not is_map_key(af, :__struct__) do
      map_size(questions) in 1..@max_questions and map_size(en) == map_size(questions) and
        map_size(af) == map_size(questions)
    end

    defp matching_inventory?(_, _, _), do: false

    defp consume([], remaining), do: {:ok, remaining}

    defp consume([id | rest], remaining) when map_size(remaining) > 0 do
      if identifier?(id) and Map.has_key?(remaining, id),
        do: consume(rest, Map.delete(remaining, id)),
        else: @invalid
    end

    defp consume(_, _), do: @invalid

    defp semantic_mapping(questions, en, af, axes) do
      Enum.reduce_while(questions, {:ok, %{}}, fn {id, question}, {:ok, acc} ->
        with true <- identifier?(id),
             {:ok, options} <- question_mapping(question, en[id], af[id], axes) do
          {:cont, {:ok, Map.put(acc, id, options)}}
        else
          _ -> {:halt, @invalid}
        end
      end)
    end

    defp question_mapping(
           %{"weight" => 1, "options" => options} = question,
           %{"text" => en_text, "options" => en_options} = en,
           %{"text" => af_text, "options" => af_options} = af,
           axes
         )
         when map_size(question) == 2 and map_size(en) == 2 and map_size(af) == 2 do
      with true <- option_inventory?(options, en_options, af_options),
           true <- text?(en_text) and text?(af_text),
           {:ok, mapping, meanings} <- option_mapping(options, en_options, af_options, axes),
           true <- MapSet.size(meanings) == 4,
           true <- MapSet.new(Map.values(mapping)) == MapSet.new(axes) do
        {:ok, mapping}
      else
        _ -> @invalid
      end
    end

    defp question_mapping(_, _, _, _), do: @invalid

    defp option_inventory?(options, en, af)
         when is_map(options) and not is_map_key(options, :__struct__) and
                is_map(en) and not is_map_key(en, :__struct__) and
                is_map(af) and not is_map_key(af, :__struct__),
         do: map_size(options) == 4 and map_size(en) == 4 and map_size(af) == 4

    defp option_inventory?(_, _, _), do: false

    defp option_mapping(options, en, af, axes) do
      Enum.reduce_while(options, {:ok, %{}, MapSet.new()}, fn {id, option},
                                                              {:ok, mapping, meanings} ->
        case semantic_option(id, option, en[id], af[id], axes) do
          {:ok, axis, meaning} ->
            {:cont, {:ok, Map.put(mapping, id, axis), MapSet.put(meanings, meaning)}}

          _ ->
            {:halt, @invalid}
        end
      end)
    end

    defp semantic_option(
           id,
           %{"weight" => 1, "meaning" => meaning, "contributions" => contribution} = option,
           %{"text" => en_text, "meaning" => en_meaning} = en,
           %{"text" => af_text, "meaning" => af_meaning} = af,
           axes
         )
         when map_size(option) == 3 and map_size(en) == 2 and map_size(af) == 2 and
                is_map(contribution) and not is_map_key(contribution, :__struct__) and
                map_size(contribution) == 1 do
      with true <- identifier?(id) and identifier?(meaning),
           true <- meaning === en_meaning and meaning === af_meaning,
           true <- text?(en_text) and text?(af_text),
           [{axis, 1}] <- Map.to_list(contribution),
           true <- axis in axes do
        {:ok, axis, meaning}
      else
        _ -> @invalid
      end
    end

    defp semantic_option(_, _, _, _, _), do: @invalid

    defp registered?(receipt, author_id, version, digest) do
      expected = %{
        author_id: author_id,
        ticket: @ticket,
        version: version,
        candidate_digest: digest,
        packet_digest: receipt["packet_digest"],
        method_id: receipt["method_id"],
        method_version: receipt["method_version"],
        method_digest: receipt["method_digest"],
        locale_digests: receipt["locale_digests"]
      }

      case Application.get_env(:new_you, @registry, %{}) do
        registry when is_map(registry) ->
          Map.fetch(registry, receipt["id"]) === {:ok, expected}

        _ ->
          false
      end
    end

    defp identifier?(value),
      do:
        is_binary(value) and byte_size(value) in 1..48 and
          Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, value)

    defp digest?(value),
      do:
        is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

    defp text?(value),
      do:
        is_binary(value) and byte_size(value) in 1..1024 and String.valid?(value) and
          not String.contains?(value, <<0>>) and String.trim(value) != ""

    defp hash(value),
      do:
        :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
        |> Base.encode16(case: :lower)
  end
end
