defmodule NewYou.Temperament.CandidatePackage do
  @moduledoc false

  # A closed, synthetic requirement basis. No uploaded rule, locale, weight
  # or publisher flag can select another interpretation of this subject.
  @policy %{
    "revision" => 1,
    "source" => %{"id" => "neutral-test-v1", "axes" => ~w(a b c d), "unit" => 1},
    "normalization" => %{
      "numerator" => "axis_units",
      "denominator" => "total_units",
      "zero_total" => "undefined",
      "rounding" => "none"
    },
    "ranking" => %{"key" => "axis_units", "direction" => "descending", "equal" => "same_group"},
    "tie" => "unresolved",
    "mask" => "disabled",
    "presentation" => ~w(a b c d),
    "vectors" => %{
      "raw" => [2, 1, 1, 0],
      "fractions" => [[2, 4], [1, 4], [1, 4], [0, 4]],
      "groups" => [["a"], ["b", "c"], ["d"]],
      "tie" => "unresolved",
      "mask" => false
    },
    "interpretation" => "none"
  }
  @reversed %{@policy | "revision" => 2, "presentation" => ~w(d c b a)}
  @axes ~w(a b c d)
  @invalid {:error, :invalid_candidate}

  # Candidate containers are document objects, not structs with custom Access/Enumerable behaviour.
  defguardp document?(value) when is_map(value) and not is_map_key(value, :__struct__)

  defguardp same_question_sets_size?(questions, en, af)
            when document?(questions) and document?(en) and document?(af) and
                   map_size(questions) in 1..128 and map_size(en) == map_size(questions) and
                   map_size(af) == map_size(questions)

  if Mix.env() == :test do
    def neutral(version \\ 1) do
      options =
        for {axis, n} <- Enum.with_index(~w(a b c d), 1), into: %{} do
          {"o#{n}", %{"meaning" => "m#{n}", "weight" => 1, "contributions" => %{axis => 1}}}
        end

      %{
        "source" => "neutral-test-v1",
        "requirements" => ~w(methodology content en af editorial),
        "version" => version,
        "scored" => ["q1"],
        "questions" => %{"q1" => %{"weight" => 1, "options" => options}},
        "policy" => @policy,
        "tie_breaks" => [],
        "distance_thresholds" => [],
        "en" => locale("Test", ~w(One Two Three Four)),
        "af" => locale("Toets", ~w(Een Twee Drie Vier))
      }
    end

    @doc "Validate a supported TEST owner package without changing the closed neutral validator."
    @spec validate_application(term(), term()) :: {:ok, String.t()} | {:error, :invalid_candidate}
    def validate_application(%{"source" => "external-test-v1"} = subject, author_id) do
      with {:ok, %{digest: digest}} <-
             NewYou.Temperament.ExternalAssessmentSource.validate(subject, author_id),
           do: {:ok, digest}
    end

    def validate_application(subject, _author_id), do: validate(subject)

    @doc """
    Project the exact validated TEST pure scoring method and pin without reading
    or authorizing an attempt. An owning caller must establish source,
    publication and saved-input authority separately.
    """
    @spec scoring_method(term(), term()) :: {:ok, map()} | {:error, :invalid_candidate}
    def scoring_method(%{"source" => "external-test-v1"} = subject, author_id) do
      with {:ok, result} <-
             NewYou.Temperament.ExternalAssessmentSource.validate(subject, author_id),
           do: {:ok, Map.take(result, [:method, :method_pin])}
    end

    def scoring_method(subject, _author_id) do
      with {:ok, _} <- validate(subject) do
        questions = Map.new(subject["questions"], &neutral_scoring_question/1)

        method = %{
          id: subject["source"],
          version: subject["version"],
          policy: :equal_unit,
          axes: @axes,
          locale_digests: Map.new(~w(en af), &{&1, hash(subject[&1])}),
          questions: questions
        }

        {:ok,
         %{
           method: method,
           method_pin: %{id: method.id, version: method.version, digest: hash(method)}
         }}
      end
    end

    defp neutral_scoring_question({id, question}) do
      {id, Map.new(question["options"], &neutral_scoring_option/1)}
    end

    defp neutral_scoring_option({option, %{"contributions" => contribution}}) do
      [{axis, 1}] = Map.to_list(contribution)
      {option, axis}
    end

    defp hash(value),
      do:
        :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
        |> Base.encode16(case: :lower)

    defp locale(text, labels) do
      options =
        for {label, n} <- Enum.with_index(labels, 1), into: %{} do
          {"o#{n}", %{"meaning" => "m#{n}", "text" => label}}
        end

      %{"q1" => %{"text" => text, "options" => options}}
    end
  end

  @spec validate(term()) :: {:ok, String.t()} | {:error, :invalid_candidate}
  def validate(%{"tie_breaks" => [], "distance_thresholds" => []} = subject) do
    with {:ok, ^subject} <- represent(subject),
         true <- Enum.all?(subject["questions"], fn {_, q} -> unit_question?(q) end) do
      {:ok,
       :crypto.hash(:sha256, :erlang.term_to_binary(subject, [:deterministic]))
       |> Base.encode16(case: :lower)}
    else
      _ -> @invalid
    end
  end

  def validate(_), do: @invalid

  @doc """
  Validate structure only. Scored and tie-break ID lists partition the questions.
  Question and option weights and each axis contribution are positive integers.
  Distance thresholds are strictly increasing integer gaps. Representation
  confers no eligibility and never evaluates an answer.
  """
  @spec represent(term()) :: {:ok, map()} | {:error, :invalid_candidate}
  def represent(
        %{
          "source" => "neutral-test-v1",
          "requirements" => ~w(methodology content en af editorial),
          "version" => version,
          "policy" => policy,
          "questions" => questions,
          "scored" => [_ | _] = order,
          "en" => en,
          "af" => af,
          "tie_breaks" => ties,
          "distance_thresholds" => gaps
        } = subject
      )
      when map_size(subject) == 10 and is_integer(version) and version in 1..2_147_483_647 and
             same_question_sets_size?(questions, en, af) do
    with true <- policy === @policy or policy === @reversed,
         {:ok, remaining} <- consume(order, questions),
         {:ok, empty} when map_size(empty) == 0 <- consume(ties, remaining),
         true <- thresholds?(gaps, 0, 128),
         true <- Enum.all?(questions, fn {id, q} -> question?(q, en[id], af[id]) end) do
      {:ok, subject}
    else
      _ -> @invalid
    end
  end

  def represent(_), do: @invalid

  defp consume([], remaining), do: {:ok, remaining}

  defp consume([id | rest], remaining)
       when is_binary(id) and byte_size(id) <= 48 and is_map_key(remaining, id) do
    if identifier?(id), do: consume(rest, Map.delete(remaining, id)), else: @invalid
  end

  defp consume(_, _), do: @invalid

  defp thresholds?([], _, _), do: true

  defp thresholds?([gap | rest], last, n)
       when n > 0 and is_integer(gap) and gap > last and gap <= 2_147_483_647,
       do: thresholds?(rest, gap, n - 1)

  defp thresholds?(_, _, _), do: false

  defp unit_question?(%{"weight" => 1, "options" => options}) do
    Enum.all?(options, fn {_, o} ->
      o["weight"] === 1 and Map.values(o["contributions"]) === [1]
    end) and
      Enum.sort(Enum.flat_map(options, fn {_, o} -> Map.keys(o["contributions"]) end)) == @axes
  end

  defp unit_question?(_), do: false

  defp question?(%{"weight" => weight, "options" => options} = q, en, af)
       when map_size(q) == 2 and document?(options) and map_size(options) == 4 do
    weight?(weight) and Enum.all?(options, &option?/1) and
      length(Enum.uniq_by(options, fn {_, o} -> o["meaning"] end)) == 4 and variant?(en, options) and
      variant?(af, options)
  end

  defp question?(_, _, _), do: false

  defp option?(
         {id, %{"weight" => weight, "meaning" => meaning, "contributions" => points} = option}
       )
       when map_size(option) == 3 and document?(points) and map_size(points) in 1..4 do
    identifier?(id) and identifier?(meaning) and weight?(weight) and
      Enum.all?(points, fn {axis, units} -> axis in @axes and weight?(units) end)
  end

  defp option?(_), do: false
  defp weight?(n), do: is_integer(n) and n in 1..2_147_483_647

  defp variant?(%{"text" => text, "options" => labels} = variant, options)
       when map_size(variant) == 2 and document?(labels) and map_size(labels) == 4 do
    text?(text) and
      Enum.all?(options, fn {id, %{"meaning" => meaning}} ->
        case labels[id] do
          %{"text" => label, "meaning" => ^meaning} = row when map_size(row) == 2 -> text?(label)
          _ -> false
        end
      end)
  end

  defp variant?(_, _), do: false

  defp identifier?(v),
    do: is_binary(v) and byte_size(v) in 1..48 and Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, v)

  defp text?(v),
    do:
      is_binary(v) and byte_size(v) in 1..1024 and String.valid?(v) and
        not String.contains?(v, <<0>>) and String.trim(v) != ""
end
