if Mix.env() in [:dev, :test] do
  defmodule NewYou.Content.EditorialVersions do
    @moduledoc """
    Structural shared/locale version contract for future native Content authoring.

    Validates complete, supplied references only. The caller must separately
    establish actual stored version identity, digest provenance and current
    author/editor permissions before any authoritative action. A reference
    passing this contract never grants review, approval, publication or access.
    """

    @type locale :: String.t()
    @type shared_version :: %{
            id: Ecto.UUID.t(),
            revision: pos_integer(),
            digest: String.t(),
            source_locale: locale()
          }
    @type source_ref :: %{
            id: Ecto.UUID.t(),
            revision: pos_integer(),
            digest: String.t(),
            locale: locale()
          }
    @type locale_version :: %{
            id: Ecto.UUID.t(),
            revision: pos_integer(),
            digest: String.t(),
            locale: locale(),
            shared: shared_version(),
            source: source_ref() | nil
          }

    @unavailable {:error, :unavailable}
    @reference_fields [:id, :revision, :digest]
    @shared_fields [:source_locale | @reference_fields]
    @source_fields [:locale | @reference_fields]
    @locale_fields [:shared, :source | @source_fields]
    @max_revision 2_147_483_647
    @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/
    @digest ~r/\A[0-9a-f]{64}\z/

    @doc "Validate both supplied locale references and return only the exact requested reference."
    @spec reference(term(), term(), term()) ::
            {:ok, locale_version()} | {:error, :unavailable}
    def reference(shared, [first, second], requested_locale)
        when requested_locale in ["en", "af"] do
      with true <- shared?(shared),
           true <- locale?(first, shared),
           true <- locale?(second, shared),
           true <- first.locale != second.locale,
           true <- first.id != second.id,
           {original, translated} <- source_order(first, second, shared.source_locale),
           nil <- original.source,
           true <- translated.source === Map.take(original, @source_fields) do
        {:ok, if(first.locale == requested_locale, do: first, else: second)}
      else
        _ -> @unavailable
      end
    end

    def reference(_, _, _), do: @unavailable

    defp shared?(shared) do
      exact?(shared, @shared_fields) and identity?(shared) and
        shared.source_locale in ["en", "af"]
    end

    defp locale?(version, shared) do
      exact?(version, @locale_fields) and identity?(version) and
        version.id != shared.id and version.locale in ["en", "af"] and
        version.shared === shared
    end

    defp source_order(%{locale: locale} = first, second, locale), do: {first, second}
    defp source_order(first, second, _locale), do: {second, first}

    defp identity?(%{id: id, revision: revision, digest: digest}) do
      is_integer(revision) and revision in 1..@max_revision and
        is_binary(id) and byte_size(id) == 36 and Regex.match?(@uuid, id) and
        is_binary(digest) and byte_size(digest) == 64 and Regex.match?(@digest, digest)
    end

    defp exact?(value, fields) when is_map(value) do
      map_size(value) == length(fields) and Enum.all?(fields, &Map.has_key?(value, &1))
    end

    defp exact?(_, _), do: false
  end
end
