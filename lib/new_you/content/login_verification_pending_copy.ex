defmodule NewYou.Content.LoginVerificationPendingCopy do
  @moduledoc """
  Content-owned exact EN/AF wording for the WELL-329 password sign-in
  verification-pending journey.

  Owner decision 3e70e85f-14ca-4d02-aa39-b61211ac903f approves immutable version
  `NEWYOU-LOGIN-VERIFICATION-PENDING-EN-AF-V1.0` for bounded non-production use
  only. It narrowly succeeds the unused `identity.login.unverified` prohibition
  in WELL-134 C-01 receipt 5071ff0e-21e4-406c-9c69-0a3e1f6cf498 for the context
  "current correct password, otherwise eligible, email unverified". The WELL-134
  evidence is preserved unchanged. `identity.verification.resend.action` keeps
  the same bytes as the existing registry entry (en/af sha256 900852de…/3aff5afe…).

  The approval source, canonical payload and every locale's bytes/digest are
  pinned at compile time and rechecked at runtime. There is no fallback: a
  missing, changed or out-of-scope artifact makes the copy unavailable. Changes
  need a successor approval and a new pinned version, never regeneration.
  """

  @development_build Mix.env() in [:dev, :test]
  @version "NEWYOU-LOGIN-VERIFICATION-PENDING-EN-AF-V1.0"
  @applicability "bounded_non_production_password_sign_in_verification_pending"
  @payload_path Path.expand(
                  "../../../docs/development/fixtures/well329-login-verification-pending-v1.0.json",
                  __DIR__
                )
  @source_path Path.expand(
                 "../../../docs/development/fixtures/well329-login-verification-pending-owner-approval.json",
                 __DIR__
               )
  @external_resource @payload_path
  @external_resource @source_path
  @payload_digest "cae8376dda3759c142d16ceb2c611fa3c88b4207fc4e9d994e1f96290ff735ad"
  @source_digest "c766d2ed40bb5fec6585c2f1df190c87f26a45db0dbfbb9b2089e8a926cc3e85"

  # Per-locale evidence recorded with the owner decision: {utf8 bytes, sha256}.
  @locale_evidence %{
    "identity.login.unverified" => %{
      "en" => {121, "9ce2e944ed6fd9b217122108b60b1d62ee0f69f4db999a84f3133402c00b2be9"},
      "af" => {130, "a1a732af26e414789b630d277ac0e0d8feff65178c1b0e82f86149360c310600"}
    },
    "identity.login.verification_pending.back" => %{
      "en" => {14, "30a8b4cdec8864213fb67d42bb69ae3eaed29bdcb71dbacb2343f290b15f2886"},
      "af" => {19, "7951cb6fbd18269e1c214bf8000c800c8e62fa87840e22a69f8b5d36c6547231"}
    },
    "identity.login.verification_pending.resend_prompt" => %{
      "en" => {25, "fe3ac3ada82e4723599dc8b2ed6755260b25f8933958eb94a80c847de6d7e37f"},
      "af" => {33, "79a3291af8041576ff4cf6905cbe87ada34496930bb313d5437808af79fab6df"}
    },
    "identity.login.verification_pending.title" => %{
      "en" => {25, "e4b357d6d9328853a83497c90b72edc718b5dc83c81d49ecbce9a99aa23aef21"},
      "af" => {23, "950bf81b6dd8799e6015acdb87a83de37c30e63d5d65721e3bb81d04eb9c1d6b"}
    },
    "identity.verification.resend.action" => %{
      "en" => {25, "900852de7cb8725f4e7f6ea076b7a7be127729c5510212f13973a14640fd232a"},
      "af" => {28, "3aff5afe5c65bbc6c4730c9df523d161774e22fa1a7962fd0741e0133a31028c"}
    }
  }

  # Decode the same bytes whose digest was checked, never a second file read.
  payload_bytes = File.read!(@payload_path)
  source_bytes = File.read!(@source_path)
  sha = fn bytes -> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) end

  unless sha.(payload_bytes) == @payload_digest and sha.(source_bytes) == @source_digest do
    raise ArgumentError, "WELL-329 compile-time copy is not the pinned owner-approved version"
  end

  payload = Jason.decode!(payload_bytes)

  unless payload["version"] == @version and payload["applicability"] == @applicability and
           Map.keys(payload["entries"]) |> Enum.sort() ==
             Map.keys(@locale_evidence) |> Enum.sort() and
           Enum.all?(@locale_evidence, fn {key, locales} ->
             Map.keys(payload["entries"][key]) |> Enum.sort() == ~w(af en) and
               Enum.all?(locales, fn {locale, {size, digest}} ->
                 text = payload["entries"][key][locale]
                 is_binary(text) and byte_size(text) == size and sha.(text) == digest
               end)
           end) do
    raise ArgumentError,
          "WELL-329 approved payload is out of scope or its locale evidence differs"
  end

  @entries payload["entries"]

  @doc "Checks the current immutable artifacts and the compile-time development boundary."
  @spec available?() :: boolean()
  def available? do
    :erlang.andalso(
      @development_build,
      current_file?(@payload_path, @payload_digest) and
        current_file?(@source_path, @source_digest)
    )
  end

  @doc "Reads one exact approved locale, without fallback or token interpolation."
  @spec text!(String.t(), String.t()) :: String.t()
  def text!(key, locale) when locale in ["en", "af"] do
    unless available?(), do: raise(ArgumentError, "WELL-329 development copy is unavailable")
    @entries |> Map.fetch!(key) |> Map.fetch!(locale)
  end

  def text!(_, _), do: raise(ArgumentError, "unsupported sign-in locale")

  @doc false
  @spec version() :: String.t()
  def version, do: @version

  # Both paths are fixed module attributes, never supplied by a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp current_file?(path, expected) do
    case File.read(path) do
      {:ok, bytes} -> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == expected
      _ -> false
    end
  end
end
