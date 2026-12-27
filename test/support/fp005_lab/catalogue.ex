defmodule FP005Lab.Catalogue do
  @moduledoc """
  Synthetic, value-only catalogue experiment. Its approvals and content are
  fictional and do not confer production eligibility or clinical authority.
  """

  alias FP005Lab.{CompositionWell399, ContentCompatibility}

  def example(snapshot) do
    primary = %{id: "recipe-a", version: "recipe-a-1"}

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
          protocol: %{version: version, approved: true},
          goal: %{id: goal, protocol_version: version, approved: true},
          recipes: recipes,
          substitutions: substitutions,
          composition: composition
        } = input
      )
      when is_binary(version) and byte_size(version) > 0 and is_binary(goal) and
             byte_size(goal) > 0 do
    with {:ok, pin} <- ContentCompatibility.pin(snapshot),
         true <- valid_catalogue?(recipes, substitutions, composition, pin, version),
         {:ok, witness} <-
           CompositionWell399.compose(%{
             composition
             | slots: Enum.map(composition.slots, &Map.delete(&1, :primary))
           }) do
      # Primary identity is authored separately from the unordered candidate options.
      primaries = Map.new(composition.slots, &{&1.id, &1.primary})

      canonical = %{
        input
        | recipes: Enum.sort_by(recipes, & &1.id),
          substitutions: Enum.sort(substitutions),
          composition: witness.basis
      }

      digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({canonical, primaries, witness}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      {:ok, %{digest: digest, result: witness.result, pin: pin}}
    else
      false -> {:error, :invalid_catalogue}
      {:error, _} = error -> error
    end
  end

  def compose(_), do: {:error, :invalid_catalogue}

  defp valid_catalogue?(
         recipes,
         substitutions,
         %{catalogue: catalogue, slots: slots, protocol_version: version},
         pin,
         version
       )
       when is_list(recipes) and recipes != [] and is_list(substitutions) and is_list(catalogue) and
              is_list(slots) do
    valid_recipes?(recipes, pin) and valid_catalogue_items?(catalogue, recipes) and
      valid_substitutions?(substitutions, recipes) and valid_slots?(slots, substitutions, recipes)
  end

  defp valid_catalogue?(_, _, _, _, _), do: false

  defp valid_recipes?(recipes, pin) do
    Enum.all?(recipes, fn
      %{id: id, version: recipe_version, content: shared, approved: true} ->
        is_binary(id) and id != "" and is_binary(recipe_version) and recipe_version != "" and
          shared == pin.shared

      _ ->
        false
    end) and length(recipes) == length(Enum.uniq_by(recipes, & &1.id))
  end

  defp valid_catalogue_items?(catalogue, recipes) do
    Enum.all?(catalogue, fn
      %{id: id, version: recipe_version, locales: locales}
      when locales in [["en", "af"], ["af", "en"]] ->
        Enum.any?(recipes, &(&1.id == id and &1.version == recipe_version))

      _ ->
        false
    end) and length(catalogue) == length(recipes)
  end

  defp valid_substitutions?(substitutions, recipes) do
    versions = Map.new(recipes, &{&1.id, &1.version})

    Enum.all?(substitutions, fn
      %{
        from: from,
        from_version: from_version,
        to: to,
        to_version: to_version,
        equivalent: true,
        approved: true
      } ->
        from != to and Map.fetch(versions, from) == {:ok, from_version} and
          Map.fetch(versions, to) == {:ok, to_version}

      _ ->
        false
    end)
  end

  defp valid_slots?(slots, substitutions, recipes) do
    versions = Map.new(recipes, &{&1.id, &1.version})

    Enum.all?(slots, fn
      %{primary: %{id: primary, version: version} = authored, options: options} = slot
      when map_size(slot) == 3 and map_size(authored) == 2 and is_list(options) ->
        Map.fetch(versions, primary) == {:ok, version} and
          Enum.all?(options, fn option ->
            option == primary or
              Enum.any?(substitutions, &(&1.from == primary and &1.to == option))
          end)

      _ ->
        false
    end)
  end
end
