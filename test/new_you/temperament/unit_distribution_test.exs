defmodule NewYou.Temperament.UnitDistributionTest do
  use ExUnit.Case, async: true

  alias NewYou.Temperament.{CandidatePackage, UnitScoring}

  test "exact policy reference vector retains raw counts, tied groups, and all four unreduced fractions" do
    {bank, pin, answers} = fixture(~w(o1 o2 o1 o3))
    assert {:ok, result} = UnitScoring.distribution(bank, pin, answers)

    assert result === %{
             raw: %{"a" => 2, "b" => 1, "c" => 1, "d" => 0},
             fractions: %{"a" => {2, 4}, "b" => {1, 4}, "c" => {1, 4}, "d" => {0, 4}},
             rank_groups: [MapSet.new(["a"]), MapSet.new(["b", "c"]), MapSet.new(["d"])]
           }

    # The neutral reference vector is listed in a/b/c/d order.
    assert Enum.map(~w(a b c d), &Tuple.to_list(result.fractions[&1])) ===
             bank["policy"]["vectors"]["fractions"]
  end

  test "uses exactly one common denominator even when decimal representation would repeat" do
    {bank, pin, answers} = fixture(~w(o4 o4 o2))
    expected = %{"a" => {0, 3}, "b" => {1, 3}, "c" => {0, 3}, "d" => {2, 3}}
    assert {:ok, %{fractions: ^expected} = result} = UnitScoring.distribution(bank, pin, answers)
    assert {:ok, ^result} = UnitScoring.distribution(bank, pin, answers)
  end

  test "fictional bank sizes use a pinned common denominator, not a fixed percentage" do
    for {n, units, groups} <- [
          {25, [11, 8, 4, 2], [~w(a), ~w(b), ~w(c), ~w(d)]},
          {25, [10, 10, 4, 1], [~w(a b), ~w(c), ~w(d)]},
          {25, [13, 6, 6, 0], [~w(a), ~w(b c), ~w(d)]},
          {25, [25, 0, 0, 0], [~w(a), ~w(b c d)]},
          {37, [10, 10, 10, 7], [~w(a b c), ~w(d)]},
          {37, [1, 1, 1, 34], [~w(d), ~w(a b c)]},
          {37, [37, 0, 0, 0], [~w(a), ~w(b c d)]},
          {36, [9, 9, 9, 9], [~w(a b c d)]}
        ] do
      choices =
        ~w(o1 o2 o3 o4)
        |> Enum.zip(units)
        |> Enum.flat_map(fn {option, count} -> List.duplicate(option, count) end)

      {bank, pin, answers} = fixture(choices)
      assert map_size(bank["questions"]) == n
      expected_raw = Map.new(Enum.zip(~w(a b c d), units))
      expected_fractions = Map.new(expected_raw, fn {axis, count} -> {axis, {count, n}} end)
      expected_groups = Enum.map(groups, &MapSet.new/1)

      assert {:ok, result} = UnitScoring.distribution(bank, pin, answers)

      assert result === %{
               raw: expected_raw,
               fractions: expected_fractions,
               rank_groups: expected_groups
             }

      assert {:ok, ^result} = UnitScoring.distribution(bank, pin, answers)
    end
  end

  test "four-way ties are preserved without a winner and presentation does not select the numerator" do
    {bank, pin, answers} = fixture(~w(o1 o2 o3 o4))

    revised =
      bank |> put_in(["policy", "revision"], 2) |> put_in(["policy", "presentation"], ~w(d c b a))

    shares = Map.new(~w(a b c d), &{&1, {1, 4}})
    ties = [MapSet.new(~w(a b c d))]

    assert {:ok, %{fractions: ^shares, rank_groups: ^ties} = result} =
             UnitScoring.distribution(bank, pin, answers)

    assert {:ok, ^result} = UnitScoring.distribution(revised, pin(revised), answers)

    unequal = %{answers | "q4" => "o1"}
    expected = %{"a" => {2, 4}, "b" => {1, 4}, "c" => {1, 4}, "d" => {0, 4}}

    assert {:ok, %{fractions: ^expected}} =
             UnitScoring.distribution(revised, pin(revised), unequal)
  end

  test "no result on empty, incomplete or invalid selections, changed pin, or a non-unit policy" do
    {bank, pin, answers} = fixture(~w(o1 o3))
    changed = put_in(bank["questions"]["q1"]["weight"], 2)

    for {subject, trusted, choices} <- [
          {bank, pin, %{}},
          {bank, pin, Map.delete(answers, "q1")},
          {bank, pin, Map.put(answers, "q1", "not-an-option")},
          {bank, %{pin | version: pin.version + 1}, answers},
          {bank, %{pin | digest: String.duplicate("x", 64)}, answers},
          {changed, pin(changed), answers}
        ] do
      assert {:error, :invalid_scoring_input} ==
               UnitScoring.distribution(subject, trusted, choices)
    end
  end

  defp fixture(choices) do
    seed = CandidatePackage.neutral()
    ids = Enum.map(1..length(choices), &"q#{&1}")

    bank =
      Enum.reduce(["questions", "en", "af"], %{seed | "scored" => ids}, fn field, acc ->
        Map.put(acc, field, Map.new(ids, &{&1, seed[field]["q1"]}))
      end)

    {bank, pin(bank), Map.new(Enum.zip(ids, choices))}
  end

  defp pin(bank) do
    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary(bank, [:deterministic]))
      |> Base.encode16(case: :lower)

    %{version: bank["version"], digest: digest}
  end
end
