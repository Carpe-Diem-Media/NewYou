defmodule NewYou.Temperament.PinnedUnitScoringTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.UnitScoring
  alias NewYou.Temperament.UnitScoring.Result

  @axes ~w(axis_a axis_b axis_c axis_d)
  @options ~w(slot_alpha slot_beta slot_gamma slot_delta)
  @invalid {:error, :invalid_scoring_input}

  test "versioned equal units produce exact mathematical shares and unresolved groups" do
    for {version, counts, groups} <- [
          {25, [11, 8, 4, 2], [[0], [1], [2], [3]]},
          {25, [10, 10, 4, 1], [[0, 1], [2], [3]]},
          {25, [13, 6, 6, 0], [[0], [1, 2], [3]]},
          {25, [7, 7, 7, 4], [[0, 1, 2], [3]]},
          {25, [25, 0, 0, 0], [[0], [1, 2, 3]]},
          {37, [10, 10, 10, 7], [[0, 1, 2], [3]]},
          {37, [1, 1, 1, 34], [[3], [0, 1, 2]]},
          {37, [37, 0, 0, 0], [[0], [1, 2, 3]]},
          {36, [9, 9, 9, 9], [[0, 1, 2, 3]]}
        ] do
      method = method(counts, version)
      expected_pin = pin(method)
      raw = Map.new(Enum.zip(@axes, counts))
      shares = Map.new(raw, fn {axis, count} -> {axis, {count, Enum.sum(counts)}} end)

      ranks =
        Enum.map(groups, fn indices ->
          indices |> Enum.map(&Enum.at(@axes, &1)) |> MapSet.new()
        end)

      for locale <- ~w(en af) do
        request = input(method, counts, locale)
        assert {:ok, result} = UnitScoring.score_pinned(method, owner_binding(request), request)

        expected = %{
          pin: expected_pin,
          revision: request.revision,
          locale: locale,
          source_digest: method.locale_digests[locale],
          raw: raw,
          fractions: shares,
          rank_groups: ranks
        }

        assert Result.project(result) === expected

        assert {:ok, reordered} =
                 UnitScoring.score_pinned(method, owner_binding(request), %{
                   request
                   | choices: Enum.reverse(request.choices)
                 })

        assert Result.project(reordered) === expected
      end
    end
  end

  test "old source and denominator remain pinned after another version exists" do
    counts = [11, 8, 4, 2]
    old = method(counts, 1)
    newer = method([10, 10, 10, 7], 2)
    request = input(old, counts, "en")

    assert {:ok, original} = UnitScoring.score_pinned(old, owner_binding(request), request)

    assert @invalid ==
             UnitScoring.score_pinned(
               newer,
               owner_binding(input(newer, [10, 10, 10, 7], "en")),
               request
             )

    assert @invalid == UnitScoring.score_pinned(newer, owner_binding(request), request)
    assert {:ok, original_again} = UnitScoring.score_pinned(old, owner_binding(request), request)
    assert Result.project(original) === Result.project(original_again)
    assert Result.project(original).fractions["axis_a"] == {11, 25}
  end

  test "exact semantic option identity, not a locale label or display position, chooses an axis" do
    counts = [1, 1, 0, 0]
    method = method(counts, 1)
    swapped = put_in(method.questions["q2"], Map.new(Enum.zip(@options, Enum.reverse(@axes))))
    request = input(swapped, counts, "af")

    assert {:ok, result} = UnitScoring.score_pinned(swapped, owner_binding(request), request)

    assert Result.project(result).raw ==
             %{"axis_a" => 1, "axis_b" => 0, "axis_c" => 1, "axis_d" => 0}

    original_pin = pin(method)
    wrong_input = %{request | pin: original_pin}
    assert @invalid == UnitScoring.score_pinned(swapped, owner_binding(wrong_input), wrong_input)
  end

  test "invalid selections fail without producing a partial result or echoing private terms" do
    counts = [2, 1, 1, 0]
    method = method(counts, 1)
    request = input(method, counts, "en")
    [first | rest] = request.choices

    invalid_choices = [
      [],
      rest,
      [first, first | Enum.drop(rest, 1)],
      request.choices ++ [first],
      [{"unknown_question", "slot_alpha"} | rest],
      [{"q1", "unknown_option"} | rest],
      [{"q1", "slot_alpha", "extra"} | rest],
      [{"q1", 1} | rest],
      [{"q1", String.duplicate("x", 49)} | rest],
      [first | :improper],
      Map.new(request.choices),
      List.duplicate(first, 129)
    ]

    for choices <- invalid_choices do
      assert @invalid ==
               UnitScoring.score_pinned(method, owner_binding(request), %{
                 request
                 | choices: choices
               })
    end

    for bad <- [
          %{request | locale: "other"},
          %{request | source_digest: method.locale_digests["af"]},
          %{request | pin: %{request.pin | id: "another"}},
          %{request | revision: -1},
          %{request | revision: 8},
          Map.put(request, :feedback, "private_feedback_marker"),
          Map.put(request, :__struct__, Fake)
        ] do
      assert @invalid == UnitScoring.score_pinned(method, owner_binding(request), bad)
    end

    for invalid_binding <- [
          %{owner_binding(request) | pin: %{request.pin | digest: String.duplicate("c", 64)}},
          %{owner_binding(request) | pin: %{request.pin | id: String.duplicate("x", 49)}},
          %{
            owner_binding(request)
            | pin: %{request.pin | id: %{arbitrary: [String.duplicate("x", 256)]}}
          },
          %{owner_binding(request) | source_digest: String.duplicate("a", 65)},
          %{owner_binding(request) | source_digest: method.locale_digests["af"]}
        ] do
      matched_input = Map.merge(request, invalid_binding)
      assert @invalid == UnitScoring.score_pinned(method, invalid_binding, matched_input)
    end

    assert {:ok, result} = UnitScoring.score_pinned(method, owner_binding(request), request)
    refute inspect(result) =~ "slot_alpha"
    refute inspect(result) =~ "axis_a"
    refute inspect(result) =~ request.source_digest
    refute Map.has_key?(Result.project(result), :choices)
  end

  test "malformed or unsupported method cannot pass even with a matching raw digest" do
    counts = [2, 1, 1, 0]
    method = method(counts, 1)

    invalid_methods = [
      %{method | policy: :weighted},
      Map.put(method, :tie_breaks, []),
      %{method | version: 0},
      %{method | id: String.duplicate("x", 49)},
      %{method | axes: ~w(axis_a axis_a axis_b axis_c)},
      %{method | axes: ["axis_a" | :improper]},
      %{method | locale_digests: %{"en" => method.locale_digests["en"]}},
      put_in(method.locale_digests["af"], "invalid"),
      put_in(method.questions["q1"]["slot_alpha"], "axis_b"),
      put_in(method.questions["q1"]["slot_alpha"], %{"axis_a" => 2}),
      put_in(method.questions["q1"]["unknown"], "axis_a"),
      %{method | questions: %{}},
      %{method | questions: Map.new(1..129, &{"q#{&1}", method.questions["q1"]})}
    ]

    for invalid <- invalid_methods do
      # Deliberately match the digest of the invalid structure; shape must still reject.
      request = input(invalid, counts, "en")
      assert @invalid == UnitScoring.score_pinned(invalid, owner_binding(request), request)
    end

    request = input(method, counts, "en")

    assert @invalid ==
             UnitScoring.score_pinned(
               method,
               %{
                 owner_binding(request)
                 | pin: %{pin(method) | digest: String.duplicate("b", 64)}
               },
               request
             )

    assert @invalid ==
             UnitScoring.score_pinned(
               method,
               Map.put(owner_binding(request), :approved, true),
               request
             )
  end

  test "maximum permitted bounded inventory passes exactly one unit per question" do
    counts = [32, 32, 32, 32]
    method = method(counts, 1)

    request = input(method, counts, "en")
    assert {:ok, result} = UnitScoring.score_pinned(method, owner_binding(request), request)
    assert Result.project(result).fractions == Map.new(@axes, &{&1, {32, 128}})
    assert Result.project(result).rank_groups == [MapSet.new(@axes)]
  end

  defp method(counts, version) do
    options = Map.new(Enum.zip(@options, @axes))

    %{
      id: "fictional_method",
      version: version,
      policy: :equal_unit,
      axes: @axes,
      locale_digests: %{"en" => String.duplicate("a", 64), "af" => String.duplicate("b", 64)},
      questions: Map.new(1..Enum.sum(counts), &{"q#{&1}", options})
    }
  end

  defp pin(method) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary(method, [:deterministic]))
    %{id: method.id, version: method.version, digest: Base.encode16(digest, case: :lower)}
  end

  defp owner_binding(request), do: Map.take(request, [:pin, :locale, :source_digest, :revision])

  defp input(method, counts, locale) do
    choices =
      @options
      |> Enum.zip(counts)
      |> Enum.flat_map(fn {option, count} -> List.duplicate(option, count) end)
      |> Enum.with_index(1)
      |> Enum.map(fn {option, n} -> {"q#{n}", option} end)

    %{
      pin: pin(method),
      revision: 7,
      locale: locale,
      source_digest: method.locale_digests[locale],
      choices: choices
    }
  end
end
