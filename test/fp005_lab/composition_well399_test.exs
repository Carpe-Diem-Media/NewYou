unless Process.whereis(ExUnit.Server), do: ExUnit.start()

unless Code.ensure_loaded?(FP005Lab.CompositionWell399),
  do: Code.require_file("../support/fp005_lab/composition_well399.ex", __DIR__)

defmodule FP005Lab.CompositionWell399Test do
  use ExUnit.Case, async: true
  alias FP005Lab.CompositionWell399, as: Composition

  defp basis do
    %{
      pins: %{
        input: "input-1",
        protocol: "protocol-1",
        catalogue: "catalogue-1",
        locale: "locale-1"
      },
      input_version: "input-1",
      protocol_version: "protocol-1",
      catalogue_version: "catalogue-1",
      locale_version: "locale-1",
      locale: "x",
      forbidden: ["b"],
      preferred: ["b", "c"],
      slots: Enum.map(1..7, fn n -> %{id: n, options: ["a", "b", "c"]} end),
      catalogue: [
        %{id: "a", version: "a-1", locales: ["x"]},
        %{id: "b", version: "b-1", locales: ["x"]},
        %{id: "c", version: "c-1", locales: ["x"]}
      ]
    }
  end

  test "returns exactly seven ordered selections with hard constraints before preferences" do
    assert {:ok, witness} = Composition.compose(basis())
    assert witness.result == Enum.map(1..7, &%{slot: &1, option: "c", version: "c-1"})
    assert witness.basis.input_version == "input-1"
    assert witness.basis.protocol_version == "protocol-1"
    assert witness.basis.catalogue_version == "catalogue-1"
    assert witness.basis.locale_version == "locale-1"
    assert Composition.bound?(witness, basis())
  end

  test "canonical order, ties and repeated runs yield the same witness" do
    input = %{basis() | preferred: [], forbidden: []}

    reordered = %{
      input
      | slots: Enum.reverse(input.slots) |> Enum.map(&%{&1 | options: Enum.reverse(&1.options)}),
        catalogue: Enum.reverse(input.catalogue)
    }

    assert {:ok, first} = Composition.compose(input)
    assert first.result == Enum.map(1..7, &%{slot: &1, option: "a", version: "a-1"})
    assert {:ok, ^first} = Composition.compose(reordered)
    assert {:ok, ^first} = Composition.compose(input)
  end

  test "binding distinguishes an integer slot ordinal from its decimal presentation" do
    input = basis()
    assert {:ok, witness} = Composition.compose(input)
    assert Composition.bound?(witness, input)

    decimal_slot = put_in(witness, [:result, Access.at(0), :slot], 1.0)
    refute Composition.bound?(decimal_slot, input)
  end

  test "nonempty preference and exclusion order do not alter the bound selection" do
    input = %{basis() | forbidden: ["a", "b"], preferred: ["b", "c"]}
    assert {:ok, witness} = Composition.compose(input)
    assert Enum.all?(witness.result, &(&1.option == "c"))

    for preferred <- [input.preferred, Enum.reverse(input.preferred)],
        forbidden <- [input.forbidden, Enum.reverse(input.forbidden)] do
      assert Composition.bound?(witness, %{input | preferred: preferred, forbidden: forbidden})
    end
  end

  test "permuting approved locale lists preserves the exact bilingual selection" do
    input = %{
      basis()
      | locale: "af",
        preferred: ["a", "c"],
        catalogue: [
          %{id: "a", version: "a-1", locales: ["en"]},
          %{id: "b", version: "b-1", locales: ["af", "en"]},
          %{id: "c", version: "c-1", locales: ["en", "af"]}
        ]
    }

    reordered = %{
      input
      | catalogue: Enum.map(input.catalogue, &%{&1 | locales: Enum.reverse(&1.locales)})
    }

    assert {:ok, witness} = Composition.compose(input)
    assert witness.result == Enum.map(1..7, &%{slot: &1, option: "c", version: "c-1"})
    assert {:ok, ^witness} = Composition.compose(reordered)
    assert Composition.bound?(witness, reordered)

    assert {:ok, english} = Composition.compose(%{input | locale: "en"})
    assert english.result == Enum.map(1..7, &%{slot: &1, option: "a", version: "a-1"})
  end

  test "binding includes exact inputs and selected content versions" do
    input = basis()
    assert {:ok, witness} = Composition.compose(input)
    refute Composition.bound?(witness, %{input | input_version: "input-2"})
    changed_input = %{input | input_version: "input-2", pins: %{input.pins | input: "input-2"}}
    assert {:ok, changed_witness} = Composition.compose(changed_input)
    refute witness.digest == changed_witness.digest
    refute Composition.bound?(witness, changed_input)

    changed = %{
      input
      | catalogue:
          Enum.map(input.catalogue, fn item ->
            if item.id == "c", do: %{item | version: "c-2"}, else: item
          end)
    }

    assert {:ok, other} = Composition.compose(changed)
    refute witness.digest == other.digest
    refute Composition.bound?(witness, changed)
  end

  test "rejects missing, empty, mismatched and ambiguous versions and malformed inputs" do
    input = basis()

    for invalid <- [
          Map.delete(input, :input_version),
          %{input | protocol_version: ""},
          %{input | locale_version: "locale-2"},
          %{input | pins: Map.delete(input.pins, :catalogue)},
          %{input | catalogue: input.catalogue ++ [hd(input.catalogue)]},
          %{input | slots: tl(input.slots)},
          %{input | slots: [hd(input.slots) | tl(input.slots)] ++ [hd(input.slots)]},
          %{input | forbidden: ["b", "b"]},
          %{input | slots: :invalid},
          %{input | catalogue: []},
          %{input | catalogue: [%{id: "a", version: "", locales: ["x"]}]}
        ] do
      assert {:error, :invalid_basis} = Composition.compose(invalid)
    end
  end

  test "infeasible hard constraints and missing locale return no partial result" do
    input = basis()
    assert {:error, :infeasible} = Composition.compose(%{input | forbidden: ["a", "b", "c"]})
    assert {:error, :infeasible} = Composition.compose(%{input | locale: "y"})
    last = List.last(input.slots)
    slots = List.replace_at(input.slots, 6, %{last | options: ["b"]})
    assert {:error, :infeasible} = Composition.compose(%{input | slots: slots})
  end

  test "whitespace cannot identify a version even when pins agree" do
    input = basis()

    assert {:error, :invalid_basis} =
             Composition.compose(%{input | input_version: " ", pins: %{input.pins | input: " "}})
  end
end
