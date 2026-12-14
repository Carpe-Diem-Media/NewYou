defmodule NewYouWeb.PricingOperatorCopy do
  @moduledoc false

  @root Path.expand("../../docs/delivery/content-evidence/copy/evidence", __DIR__)
  @source Path.join(@root, "FP002_PRICING_OPERATOR_CANDIDATE_v0.1.0.md")
  @approval Path.join(@root, "FP002_PRICING_OPERATOR_APPROVED_v0.1.0.json")
  @external_resource @source
  @external_resource @approval

  for {path, expected} <- [
        {@source, "376a4f2deab4497c64924ff0c166ec5b8352d75c6ec48bb6c8074a66f0f5f32d"},
        {@approval, "f42094cd28c5c7c66527ec78d155bb225798ed32899daeb42f34bdd9652385a9"}
      ] do
    unless Base.encode16(:crypto.hash(:sha256, File.read!(path)), case: :lower) == expected do
      raise "WELL-211 operator wording or approval changed"
    end
  end

  [_, rows | _] = String.split(File.read!(@source), "```text\n")

  @copy rows
        |> String.split("\n```")
        |> hd()
        |> String.split("\n", trim: true)
        |> Map.new(fn line ->
          [key, _class, _context, en, af] = String.split(line, " | ")
          {key, %{"en" => en, "af" => af}}
        end)

  def get(key, locale), do: @copy |> Map.fetch!(key) |> Map.fetch!(locale)
end
