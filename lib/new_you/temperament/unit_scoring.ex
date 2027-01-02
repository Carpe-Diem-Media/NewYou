defmodule NewYou.Temperament.UnitScoring do
  @moduledoc """
  Pure, internal equal-unit calculation, with separate neutral and pinned
  semantic-input contracts. Each rank group is unordered; equal counts never
  acquire a tie-break. No assessment is accepted, published or persisted.

  Neither calculation is an authorization check. The owning caller must obtain
  the expected binding from trusted, immutable source and saved-input state;
  request-supplied assertions cannot establish that authority. The pinned
  contract contains no proprietary text, actual method or activation path.
  """

  alias NewYou.Temperament.CandidatePackage

  @axes ~w(a b c d)
  @invalid {:error, :invalid_scoring_input}
  @max_questions 128
  @max_version 2_147_483_647

  @type result :: %{
          raw: %{required(String.t()) => non_neg_integer()},
          rank_groups: [MapSet.t(String.t())]
        }
  @type distribution :: %{
          raw: %{required(String.t()) => non_neg_integer()},
          rank_groups: [MapSet.t(String.t())],
          fractions: %{required(String.t()) => {non_neg_integer(), pos_integer()}}
        }
  @type pin :: %{id: String.t(), version: pos_integer(), digest: String.t()}
  @type binding :: %{
          pin: pin(),
          revision: non_neg_integer(),
          locale: String.t(),
          source_digest: String.t()
        }

  defmodule Result do
    @moduledoc """
    Inert internal result with calculation provenance. Opaque inspection
    protects against accidental output; it is not access control. No selected
    IDs, participant identifier, question text or acceptance state is retained.
    """
    @derive {Inspect, only: []}
    @enforce_keys [:projection]
    defstruct @enforce_keys

    @type projection :: %{
            pin: NewYou.Temperament.UnitScoring.pin(),
            revision: non_neg_integer(),
            locale: String.t(),
            source_digest: String.t(),
            raw: %{required(String.t()) => non_neg_integer()},
            rank_groups: [MapSet.t(String.t())],
            fractions: %{required(String.t()) => {non_neg_integer(), pos_integer()}}
          }
    @opaque t :: %__MODULE__{projection: projection()}

    @doc "Return the exact mathematical distribution and source/revision provenance to the owner."
    @spec project(t()) :: projection()
    def project(%__MODULE__{projection: projection}), do: projection
  end

  @doc """
  Count exactly one selected option per scored question in the closed neutral
  candidate package. Unknown, incomplete, unsupported or differently pinned
  inputs yield one opaque error.
  """
  @spec score(term(), term(), term()) :: {:ok, result()} | {:error, :invalid_scoring_input}
  def score(%{"version" => version} = subject, %{version: version, digest: digest} = pin, answers)
      when map_size(pin) == 2 and is_integer(version) and
             is_binary(digest) and byte_size(digest) == 64 and
             is_map(answers) and not is_map_key(answers, :__struct__) and
             map_size(answers) in 1..@max_questions do
    with true <-
           Enum.all?(answers, fn {id, choice} -> bounded_id?(id) and bounded_id?(choice) end),
         {:ok, ^digest} <- CandidatePackage.validate(subject),
         true <- map_size(answers) == map_size(subject["questions"]),
         {:ok, raw} <- count(neutral_options(subject["questions"]), answers, @axes) do
      {:ok, %{raw: raw, rank_groups: group_by_count(raw)}}
    else
      _ -> @invalid
    end
  end

  def score(_, _, _), do: @invalid

  @doc """
  Calculate the exact equal-unit distribution for a separately pinned semantic
  package and saved-input binding. The package is a map with id, version,
  policy (= :equal_unit), four distinct axis identifiers, EN/AF source digests,
  and a map of scored question IDs to four distinct option-ID/axis pairs.
  The expected package digest is SHA-256 of its deterministic Erlang term
  encoding, after validating this closed structure. No label or display
  position participates in calculation.

  The expected owner binding includes the package pin, saved revision, locale
  and exact locale source digest. The input must match that binding and contain
  a list of question/option pairs; duplicate or missing questions, unsupported
  shapes and foreign values return one opaque error. The structural/digest
  match does not establish current authority or linguistic equivalence.
  """
  @spec score_pinned(term(), term(), term()) ::
          {:ok, Result.t()} | {:error, :invalid_scoring_input}
  def score_pinned(
        method,
        %{pin: pin, locale: locale, source_digest: source_digest} = binding,
        %{choices: choices} = input
      ) do
    with true <- matching_binding?(binding, input),
         true <- valid_method?(method, pin),
         ^source_digest <- Map.get(method.locale_digests, locale),
         {:ok, answers} <- collect_choices(choices, method.questions, %{}),
         {:ok, raw} <- count(method.questions, answers, method.axes) do
      projection =
        %{raw: raw, rank_groups: group_by_count(raw)}
        |> with_fractions()
        |> Map.merge(binding)

      {:ok, %Result{projection: projection}}
    else
      _ -> @invalid
    end
  end

  def score_pinned(_, _, _), do: @invalid

  if Mix.env() == :test do
    @doc """
    Project the pinned neutral test policy's exact distribution. Each pair is
    {axis units, total units}; keep the original denominator even for zero axes.
    This is not a percentage of a participant or an interpretation.
    """
    @spec distribution(term(), term(), term()) ::
            {:ok, distribution()} | {:error, :invalid_scoring_input}
    def distribution(subject, pin, answers) do
      with {:ok, result} <- score(subject, pin, answers), do: {:ok, with_fractions(result)}
    end
  end

  # Validate both closed, bounded bindings before comparing arbitrary terms.
  defp matching_binding?(expected, input) when map_size(expected) == 4 and map_size(input) == 5 do
    actual = Map.delete(input, :choices)
    valid_binding?(expected) and valid_binding?(actual) and expected === actual
  end

  defp matching_binding?(_, _), do: false

  defp valid_binding?(%{
         pin: pin,
         revision: revision,
         locale: locale,
         source_digest: source_digest
       })
       when is_integer(revision) and revision in 0..@max_version and locale in ["en", "af"],
       do: valid_pin?(pin) and digest?(source_digest)

  defp valid_binding?(_), do: false

  defp valid_pin?(%{id: id, version: version, digest: digest} = pin)
       when map_size(pin) == 3 and is_integer(version) and version in 1..@max_version,
       do: identifier?(id) and digest?(digest)

  defp valid_pin?(_), do: false

  defp valid_method?(
         %{
           id: id,
           version: version,
           policy: :equal_unit,
           axes: axes,
           questions: questions,
           locale_digests: locales
         } = method,
         %{id: id, version: version, digest: digest}
       )
       when map_size(method) == 6 do
    valid_axes?(axes) and valid_locales?(locales) and valid_questions?(questions, axes) and
      package_digest(method) === digest
  end

  defp valid_method?(_, _), do: false

  defp valid_axes?([a, b, c, d] = axes),
    do: Enum.all?([a, b, c, d], &identifier?/1) and MapSet.size(MapSet.new(axes)) == 4

  defp valid_axes?(_), do: false

  defp valid_locales?(%{"en" => en, "af" => af} = locales) when map_size(locales) == 2,
    do: digest?(en) and digest?(af)

  defp valid_locales?(_), do: false

  defp valid_questions?(questions, axes)
       when is_map(questions) and not is_map_key(questions, :__struct__) and
              map_size(questions) in 1..@max_questions,
       do: Enum.all?(questions, &valid_question?(&1, axes))

  defp valid_questions?(_, _), do: false

  defp valid_question?({id, options}, axes)
       when is_map(options) and not is_map_key(options, :__struct__) and map_size(options) == 4 do
    identifier?(id) and
      Enum.all?(options, fn {option, axis} ->
        identifier?(option) and axis in axes
      end) and MapSet.new(Map.values(options)) == MapSet.new(axes)
  end

  defp valid_question?(_, _), do: false

  defp package_digest(method) do
    :crypto.hash(:sha256, :erlang.term_to_binary(method, [:deterministic]))
    |> Base.encode16(case: :lower)
  end

  defp digest?(value),
    do: is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)

  defp identifier?(value),
    do: bounded_id?(value) and Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, value)

  defp bounded_id?(id), do: is_binary(id) and byte_size(id) in 1..48

  # Consume at most the exact scored inventory. Unlike Map.new/1, this rejects
  # duplicate pairs instead of silently trusting the last selection.
  defp collect_choices([], questions, seen) when map_size(seen) == map_size(questions),
    do: {:ok, seen}

  defp collect_choices([{id, option} | rest], questions, seen)
       when map_size(seen) < map_size(questions) do
    with true <- identifier?(id) and identifier?(option),
         false <- Map.has_key?(seen, id),
         {:ok, options} <- Map.fetch(questions, id),
         true <- Map.has_key?(options, option) do
      collect_choices(rest, questions, Map.put(seen, id, option))
    else
      _ -> @invalid
    end
  end

  defp collect_choices(_, _, _), do: @invalid

  # The existing neutral candidate validator guarantees this representation.
  defp neutral_options(questions) do
    Map.new(questions, fn {id, question} ->
      {id,
       Map.new(question["options"], fn {option, %{"contributions" => contribution}} ->
         [{axis, 1}] = Map.to_list(contribution)
         {option, axis}
       end)}
    end)
  end

  defp count(questions, answers, axes) do
    Enum.reduce_while(questions, {:ok, Map.new(axes, &{&1, 0})}, fn {id, options},
                                                                    {:ok, counts} ->
      case Map.fetch(options, Map.get(answers, id)) do
        {:ok, axis} -> {:cont, {:ok, Map.update!(counts, axis, &(&1 + 1))}}
        :error -> {:halt, @invalid}
      end
    end)
  end

  defp with_fractions(%{raw: raw} = result) do
    total = raw |> Map.values() |> Enum.sum()
    Map.put(result, :fractions, Map.new(raw, fn {axis, units} -> {axis, {units, total}} end))
  end

  defp group_by_count(raw) do
    raw
    |> Enum.group_by(fn {_axis, n} -> n end, fn {axis, _n} -> axis end)
    |> Enum.sort_by(fn {n, _axes} -> n end, :desc)
    |> Enum.map(fn {_n, axes} -> MapSet.new(axes) end)
  end
end
