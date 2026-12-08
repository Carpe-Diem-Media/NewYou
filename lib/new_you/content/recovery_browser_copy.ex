defmodule NewYou.Content.RecoveryBrowserCopy do
  @moduledoc "Content-owned EN/AF browser wording for bounded WELL-183 Recovery."

  alias NewYou.Content.ProductAuthority

  @enabled Mix.env() in [:dev, :test]
  @root Path.expand("../../..", __DIR__)
  @document "FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED"
  @filename "#{@document}_v0.5.0.json"
  @path "docs/delivery/content-evidence/copy/evidence/#{@filename}"
  @sha "9404a53c6027b399636861a44e156c953db47eafb49a177773b8f7529cdbc3ec"
  @current_product_authorities ["PLATFORM_PRODUCT_LAW", "PRODUCT_DECISIONS"]

  @doc "Load the exact approved wording for the requested locale. Missing or changed evidence denies use."
  @spec load(String.t()) :: {:ok, %{String.t() => String.t()}} | {:error, :content_ineligible}
  def load(locale) when locale in ["en", "af"] do
    load_pinned(locale, @filename, @path, @sha)
  end

  def load(_), do: {:error, :content_ineligible}

  if Mix.env() == :test do
    # Test-only pins exercise the same loader pipeline against stale authority bindings.
    @doc false
    def load_with_pins_for_test(locale, filename, path, sha) do
      load_pinned(locale, filename, path, sha)
    end
  end

  defp load_pinned(locale, filename, path, sha) when locale in ["en", "af"] do
    with true <- @enabled,
         {:ok, delivery} <- json("docs/delivery/CURRENT_DELIVERY_ROUTER.json"),
         true <- routed?(delivery, filename, path, sha),
         {:ok, governance} <- json("docs/governance/CURRENT_GOVERNANCE_ROUTER.json"),
         {:ok, _} <- ProductAuthority.historical_bindings(governance, &read/1),
         {:ok, bytes} <- read(path),
         true <- digest(bytes) == sha,
         {:ok, %{"candidate" => %{"copy_items" => items, "authority_sha256" => bindings}}} <-
           Jason.decode(bytes),
         true <- product_bindings_current?(governance, bindings) do
      # The pinned approval envelope binds all 36 translations and receipts.
      {:ok, Map.new(items, &{&1["key"], &1["locales"][locale]["text"]})}
    else
      _ -> {:error, :content_ineligible}
    end
  rescue
    _ -> {:error, :content_ineligible}
  end

  # The loader calls this only after ProductAuthority validates the current document pair.
  @doc false
  def product_bindings_current?(%{"governing_documents" => documents}, bindings)
      when is_list(documents) and is_map(bindings) do
    Enum.all?(@current_product_authorities, fn document_id ->
      case Enum.filter(documents, &(&1["document_id"] == document_id)) do
        [%{"repository_path" => path, "sha256" => sha256}]
        when is_binary(path) and is_binary(sha256) ->
          Map.get(bindings, path) == sha256

        _ ->
          false
      end
    end)
  end

  def product_bindings_current?(_, _), do: false

  defp routed?(%{"delivery_contracts" => contracts}, filename, path, sha)
       when is_list(contracts) do
    Enum.filter(contracts, &(&1["document_id"] == @document)) == [
      %{
        "document_id" => @document,
        "canonical_filename" => filename,
        "repository_path" => path,
        "sha256" => sha,
        "contract_type" => "content_evidence",
        "status" =>
          "OWNER_APPROVED_BOUNDED_NONPRODUCTION_BROWSER_COPY; NO_IMPLEMENTATION_OR_RELEASE_AUTHORITY"
      }
    ]
  end

  defp routed?(_, _, _, _), do: false

  defp json(path) do
    with {:ok, bytes} <- read(path), do: Jason.decode(bytes)
  end

  # Paths are fixed Content evidence and ProductAuthority module bindings.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(path), do: File.read(Path.join(evidence_root(), path))

  defp evidence_root do
    if Mix.env() == :test, do: Process.get({__MODULE__, :evidence_root}, @root), else: @root
  end

  defp digest(bytes), do: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
end
