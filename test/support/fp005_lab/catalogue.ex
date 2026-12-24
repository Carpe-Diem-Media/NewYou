defmodule FP005Lab.Catalogue do
  @moduledoc """
  Synthetic, value-only catalogue experiment. Its approvals and content are
  fictional and do not confer production eligibility or clinical authority.
  """

  alias FP005Lab.{CompositionWell399, ContentCompatibility}

  def example(snapshot), do: for_edition(snapshot)

  def for_edition(snapshot) do
    catalogue = [
      %{id: "recipe-a", version: "recipe-a-1", locales: ["en", "af"]},
      %{id: "recipe-b", version: "recipe-b-1", locales: ["en", "af"]}
    ]

    %{
      snapshot: snapshot,
      protocol: %{version: "protocol-1", approved: true},
      goal: %{id: "fictional-goal", protocol_version: "protocol-1", approved: true},
      recipes: [
        %{id: "recipe-a", version: "recipe-a-1", content: snapshot.shared, approved: true},
        %{id: "recipe-b", version: "recipe-b-1", content: snapshot.shared, approved: true}
      ],
      substitutions: [%{from: "recipe-a", to: "recipe-b", equivalent: true, approved: true}],
      composition: %{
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
        locale: "en",
        forbidden: [],
        preferred: ["recipe-a"],
        slots: Enum.map(1..7, &%{id: &1, options: ["recipe-a", "recipe-b"]}),
        catalogue: catalogue
      }
    }
  end

  def compose(%{snapshot: snapshot, composition: composition, recipes: recipes} = input)
      when is_list(recipes) do
    with {:ok, pin} <- ContentCompatibility.pin(snapshot),
         true <- map_size(snapshot.locales) == 2 and pin.en != pin.af,
         true <- Enum.all?(Map.values(pin), &(String.valid?(&1) and String.trim(&1) != "")),
         {:ok, witness} <- CompositionWell399.compose(composition),
         true <- exact_fixture?(input, witness.basis) do
      # Both translations are required. Display language has no effect on selection.
      basis = Map.delete(witness.basis, :locale)

      provenance = %{
        pin: pin,
        basis: basis,
        recipes: Enum.sort(recipes),
        substitutions: input.substitutions,
        protocol: input.protocol,
        goal: input.goal,
        result: witness.result
      }

      {:ok,
       %{digest: digest(provenance), provenance: provenance, result: witness.result, pin: pin}}
    else
      false -> {:error, :invalid_catalogue}
      {:error, _} = error -> error
    end
  end

  def compose(_), do: {:error, :invalid_catalogue}

  # The fixture pins the only approved pair of versions and its directed
  # equivalence. Option order cannot grant or reverse that approval.
  defp exact_fixture?(input, basis) do
    expected = for_edition(input.snapshot)
    variable = [:recipes, :composition]

    Map.drop(input, variable) == Map.drop(expected, variable) and
      Enum.sort(input.recipes) == Enum.sort(expected.recipes) and
      basis.pins == expected.composition.pins and
      basis.catalogue ==
        Enum.map(expected.composition.catalogue, &%{&1 | locales: Enum.sort(&1.locales)})
  end

  def digest(provenance) do
    :crypto.hash(:sha256, :erlang.term_to_binary(provenance, [:deterministic]))
    |> Base.encode16(case: :lower)
  end
end
