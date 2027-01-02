defmodule NewYou.Content.EditorialVersionsTest do
  use ExUnit.Case, async: true

  alias NewYou.Content

  @shared_id "12345678-1234-4234-8234-123456789abc"
  @en_id "12345678-1234-4234-8234-123456789abd"
  @af_id "12345678-1234-4234-8234-123456789abe"
  @other_id "12345678-1234-4234-8234-123456789abf"

  test "resolves the exact requested original and translation in either source direction and order" do
    for source_locale <- ["en", "af"] do
      {shared, original, translated} = versions(source_locale)

      for pair <- [[original, translated], [translated, original]], expected <- pair do
        assert {:ok, ^expected} =
                 Content.editorial_version_reference(shared, pair, expected.locale)
      end

      assert original.source == nil
      assert translated.source == Map.take(original, [:id, :revision, :digest, :locale])

      # Neither a source revision nor a successor can rewrite a retained value.
      successor = %{shared | revision: 2}

      assert {:error, :unavailable} =
               Content.editorial_version_reference(
                 successor,
                 [original, translated],
                 original.locale
               )

      assert {:ok, ^original} =
               Content.editorial_version_reference(
                 shared,
                 [original, translated],
                 original.locale
               )
    end
  end

  test "missing, repeated, unsupported and mismatched source or request locales never fall back" do
    {shared, original, translated} = versions("en")

    for locales <- [
          [],
          [original],
          [original, translated, translated],
          [original, original],
          [original, %{translated | locale: "en"}],
          [original, %{translated | locale: "fr"}],
          [original | translated],
          %{en: original, af: translated}
        ] do
      assert {:error, :unavailable} = Content.editorial_version_reference(shared, locales, "en")
    end

    for requested <- ["fr", "EN", :en, nil, ""] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(shared, [original, translated], requested)
    end

    assert {:error, :unavailable} =
             Content.editorial_version_reference(
               %{shared | source_locale: "af"},
               [original, translated],
               "af"
             )
  end

  test "rejects stale or wrong shared bindings and reused identities" do
    {shared, original, translated} = versions("en")

    for wrong_shared <- [
          %{shared | id: @other_id},
          %{shared | revision: 2},
          %{shared | digest: digest("different shared")}
        ] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(
                 shared,
                 [original, %{translated | shared: wrong_shared}],
                 "af"
               )
    end

    for reused <- [original.id, shared.id] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(
                 shared,
                 [original, %{translated | id: reused}],
                 "af"
               )
    end
  end

  test "rejects translation source substitution and stale original revision or digest" do
    {shared, original, translated} = versions("af")

    for source <- [
          nil,
          %{translated.source | id: @other_id},
          %{translated.source | revision: 2},
          %{translated.source | digest: digest("old source")},
          %{translated.source | locale: "en"},
          Map.put(translated.source, :approved, true)
        ] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(
                 shared,
                 [original, %{translated | source: source}],
                 "en"
               )
    end

    for newer <- [%{original | revision: 2}, %{original | digest: digest("new source")}] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(shared, [newer, translated], "af")
    end

    assert {:error, :unavailable} =
             Content.editorial_version_reference(
               shared,
               [%{original | source: translated.source}, translated],
               "af"
             )
  end

  test "exact bounded metadata rejects authority flags, text, malformed ids, hashes and revisions" do
    {shared, original, translated} = versions("en")

    for bad <- [
          nil,
          Map.delete(shared, :digest),
          Map.put(shared, :approved, true),
          %{shared | id: String.upcase(@shared_id)},
          %{shared | id: String.duplicate("a", 37)},
          %{shared | id: <<255::size(8), 0::size(280)>>},
          %{shared | digest: String.upcase(shared.digest)},
          %{shared | digest: String.duplicate("g", 64)},
          %{shared | digest: String.duplicate("a", 65)},
          %{shared | revision: 0},
          %{shared | revision: 2_147_483_648},
          %{shared | revision: 1.0}
        ] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(bad, [original, translated], "en")
    end

    for bad <- [
          Map.put(translated, :authorized, true),
          Map.put(translated, :text, "fictional wording"),
          Map.delete(translated, :source),
          %{translated | revision: "1"},
          %{translated | id: "not-a-uuid"}
        ] do
      assert {:error, :unavailable} =
               Content.editorial_version_reference(shared, [original, bad], "af")
    end
  end

  defp versions(source_locale) do
    shared = %{
      id: @shared_id,
      revision: 1,
      digest: digest("shared"),
      source_locale: source_locale
    }

    other_locale = if source_locale == "en", do: "af", else: "en"
    original = locale_version(shared, source_locale, nil)

    translated =
      locale_version(shared, other_locale, Map.take(original, [:id, :revision, :digest, :locale]))

    {shared, original, translated}
  end

  defp locale_version(shared, locale, source) do
    %{
      id: if(locale == "en", do: @en_id, else: @af_id),
      revision: 1,
      digest: digest(locale),
      locale: locale,
      shared: shared,
      source: source
    }
  end

  defp digest(value), do: Base.encode16(:crypto.hash(:sha256, value), case: :lower)
end
