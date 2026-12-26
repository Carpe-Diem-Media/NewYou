defmodule FP005Lab.Catalogue do
  @moduledoc """
  Synthetic, value-only catalogue experiment. Its approvals and content are
  fictional and do not confer production eligibility or clinical authority.
  """

  alias FP005Lab.{CompositionWell399, ContentCompatibility}

  def example(snapshot), do: for_edition(snapshot)

  def for_edition(snapshot) do
    primary = %{id: "recipe-a", version: "recipe-a-1"}

    catalogue = [
      Map.put(primary, :locales, ["en", "af"]),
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
      substitutions: [
        %{
          from: "recipe-a",
          from_version: "recipe-a-1",
          to: "recipe-b",
          to_version: "recipe-b-1",
          equivalent: true,
          approved: true
        }
      ],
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
        slots: Enum.map(1..7, &%{id: &1, primary: primary, options: ["recipe-a", "recipe-b"]}),
        catalogue: catalogue
      }
    }
  end

  def compose(
        %{
          snapshot: snapshot,
          composition: %{slots: slots} = composition,
          recipes: recipes,
          substitutions: substitutions
        } = input
      )
      when is_list(recipes) and is_list(slots) and is_list(substitutions) do
    with {:ok, pin} <- ContentCompatibility.pin(snapshot),
         true <- valid_locale_pins?(snapshot, pin),
         fixture = example(snapshot),
         true <- exact_fixture?(input, fixture),
         {:ok, candidates, primaries} <-
           directed_slots(slots, fixture.composition.slots, substitutions),
         {:ok, witness} <- CompositionWell399.compose(%{composition | slots: candidates}) do
      # The generic selector orders candidates; this witness keeps the
      # approved, versioned authoring identity independently of display.
      basis = authored_basis(witness.basis, primaries)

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

  defp valid_locale_pins?(snapshot, pin) do
    map_size(snapshot.locales) == 2 and pin.en != pin.af and
      Enum.all?(Map.values(pin), &(String.valid?(&1) and String.trim(&1) != ""))
  end

  # Check the authored primary and each option before canonical ordering or
  # filtering. A pinned alternate never becomes a primary through preference.
  defp directed_slots(slots, authored, substitutions) do
    primaries = Map.new(authored, &{&1.id, &1.primary})

    if Enum.all?(slots, &directed_slot?(&1, primaries, substitutions)) do
      {:ok, Enum.map(slots, &Map.delete(&1, :primary)), primaries}
    else
      {:error, :invalid_catalogue}
    end
  end

  defp directed_slot?(
         %{id: id, primary: %{id: from} = primary, options: options} = slot,
         primaries,
         substitutions
       )
       when map_size(slot) == 3 and is_list(options) do
    Map.get(primaries, id) == primary and
      Enum.all?(options, &approved_option?(from, &1, substitutions))
  end

  defp directed_slot?(_, _, _), do: false

  defp approved_option?(from, to, _substitutions) when from == to, do: true

  defp approved_option?(from, to, substitutions) do
    Enum.any?(substitutions, fn
      %{from: ^from, to: ^to, equivalent: true, approved: true} -> true
      _ -> false
    end)
  end

  defp authored_basis(basis, primaries) do
    basis
    |> Map.delete(:locale)
    |> Map.update!(:slots, fn slots ->
      Enum.map(slots, &Map.put(&1, :primary, Map.fetch!(primaries, &1.id)))
    end)
  end

  # The selected id/version comes from this exact approved catalogue; the
  # directed relation cannot authorize that id at a different version.
  defp exact_fixture?(input, expected) do
    variable = [:recipes, :composition]

    Map.drop(input, variable) == Map.drop(expected, variable) and
      Enum.sort(input.recipes) == Enum.sort(expected.recipes) and
      Map.get(input.composition, :pins) == expected.composition.pins and
      exact_catalogue?(Map.get(input.composition, :catalogue), expected.composition.catalogue)
  end

  defp exact_catalogue?(items, expected) when is_list(items) do
    Enum.all?(items, fn
      %{locales: locales} -> locales in [["en", "af"], ["af", "en"]]
      _ -> false
    end) and Enum.sort(Enum.map(items, &%{&1 | locales: ["en", "af"]})) == Enum.sort(expected)
  end

  defp exact_catalogue?(_, _), do: false

  def digest(provenance) do
    :crypto.hash(:sha256, :erlang.term_to_binary(provenance, [:deterministic]))
    |> Base.encode16(case: :lower)
  end
end
