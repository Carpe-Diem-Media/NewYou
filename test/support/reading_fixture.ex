defmodule NewYouWeb.ReadingFixture do
  @moduledoc false

  # MG-575-01 permits these exact internal specimens only in the isolated TEST
  # example. This is fixture control, not a Content eligibility decision.
  @source "lib/new_you_web/live/design_system_content.ex"
  @source_hash "d586c0156306ce62f49b5cd85497b2bdb7eaf94117b5f323ec1267926e9a8092"
  @pairs %{
    {"en", :heading} => {25, "aaed3f97694ea33c4722d157163c198ac3c9ba4988c3ee849ce24860fb8c4f10"},
    {"af", :heading} => {75, "350dd3420369ba75711e4c6f8507c79a5029dd7e0c1eb91d5988f9aa73acb8d2"},
    {"en", "primary"} => {27, "51743819c42156c02ef3c81679bfa62e29e85b57ca7edbbbbf074be2896bc4d7"},
    {"af", "primary"} => {77, "eceb5a9b195e0beaf48a29a2f88bc49bae0acdc41be4f416a15640d00fba5838"},
    {"en", "alternate"} =>
      {30, "5f7be0b3accbc858a0003a8aead71473ff4e52d079b759cd656bcd9bcd73fae7"},
    {"af", "alternate"} =>
      {80, "626c9c1549d2f6f368c89dbc8ac73ded007aab296e3751a1177ed0563aeb6a14"}
  }

  def approved_context do
    %{
      reviewed: true,
      permitted: true,
      rights: true,
      locale_reviewed: true,
      available: true,
      withdrawn: false,
      scope: :isolated_test,
      placement: :first_body,
      source_hash: @source_hash,
      pair_hashes: @pairs
    }
  end

  def resolve(locale, variant, context)
      when locale in ~w(en af) and variant in ~w(primary alternate) do
    with true <- context == approved_context(),
         {:ok, source} <- File.read(@source),
         true <- digest(source) == @source_hash,
         lines = String.split(source, "\n"),
         {:ok, values} <- checked_values(lines) do
      {:ok,
       %{
         version: "1",
         locale: locale,
         heading: values[{locale, :heading}],
         text: values[{locale, variant}]
       }}
    else
      _ -> :withheld
    end
  end

  def resolve(_, _, _), do: :withheld

  defp checked_values(lines) do
    Enum.reduce_while(@pairs, {:ok, %{}}, fn {key, {line, expected}}, {:ok, values} ->
      value = lines |> Enum.at(line - 1, "") |> String.trim() |> strip_heading()

      if digest(value) == expected do
        {:cont, {:ok, Map.put(values, key, value)}}
      else
        {:halt, :withheld}
      end
    end)
  end

  defp strip_heading("<h3>" <> value), do: String.replace_suffix(value, "</h3>", "")
  defp strip_heading(value), do: value
  defp digest(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
