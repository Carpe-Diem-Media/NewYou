defmodule NewYou.Content.RecoveryBrowserCopyTest do
  use ExUnit.Case, async: true

  alias NewYou.Content.RecoveryBrowserCopy

  @root Path.expand("../../..", __DIR__)
  @route_id "FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED"
  @delivery "docs/delivery/CURRENT_DELIVERY_ROUTER.json"
  @governance "docs/governance/CURRENT_GOVERNANCE_ROUTER.json"
  @packet "docs/delivery/content-evidence/copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.4.0.json"
  @candidate "docs/delivery/content-evidence/copy/evidence/WELL183_RECOVERY_PHASE9_BROWSER_COPY_CANDIDATE_v0.4.0.json"
  @product_documents [
    "docs/governance/product/00_PLATFORM_v1.19.0.md",
    "docs/governance/product/00_PLATFORM_v1.20.0.md",
    "docs/governance/product/00_PLATFORM_v1.21.0.md",
    "docs/governance/product/00_PLATFORM_v1.22.0.md",
    "docs/governance/product/01_DECISIONS_v1.19.0.md",
    "docs/governance/product/01_DECISIONS_v1.20.0.md",
    "docs/governance/product/01_DECISIONS_v1.21.0.md",
    "docs/governance/product/01_DECISIONS_v1.22.0.md"
  ]

  # Evidence is copied into a temporary root and read through the test-only seam.
  # Repository evidence is never modified.
  setup do
    root =
      Path.join(System.tmp_dir!(), "recovery_browser_copy_#{System.unique_integer([:positive])}")

    for relative <- [@delivery, @governance, @packet | @product_documents] do
      destination = Path.join(root, relative)
      File.mkdir_p!(Path.dirname(destination))
      File.cp!(Path.join(@root, relative), destination)
    end

    Process.put({RecoveryBrowserCopy, :evidence_root}, root)
    on_exit(fn -> File.rm_rf!(root) end)

    %{root: root}
  end

  test "loads the approved EN and AF wording from the routed packet" do
    assert {:ok, en} = RecoveryBrowserCopy.load("en")
    assert map_size(en) == 18
    assert en["identity.recovery.request.title"] == "Recover your account"

    assert {:ok, af} = RecoveryBrowserCopy.load("af")
    assert af["identity.recovery.request.title"] == "Herstel jou rekening"
  end

  test "candidate binding predicate rejects stale current Product digests" do
    governance = Jason.decode!(File.read!(Path.join(@root, @governance)))
    packet = Jason.decode!(File.read!(Path.join(@root, @packet)))
    candidate_bindings = packet["candidate"]["authority_sha256"]

    refute RecoveryBrowserCopy.product_bindings_current?(governance, candidate_bindings)

    current_documents =
      Enum.map(governance["governing_documents"], fn
        %{"document_id" => "PLATFORM_PRODUCT_LAW"} = document ->
          Map.put(document, "sha256", String.duplicate("a", 64))

        %{"document_id" => "PRODUCT_DECISIONS"} = document ->
          Map.put(document, "sha256", String.duplicate("b", 64))

        document ->
          document
      end)

    refute RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", current_documents),
             candidate_bindings
           )

    platform_only =
      Map.put(
        candidate_bindings,
        "docs/governance/product/00_PLATFORM_v1.22.0.md",
        String.duplicate("a", 64)
      )

    decisions_only =
      Map.put(
        candidate_bindings,
        "docs/governance/product/01_DECISIONS_v1.22.0.md",
        String.duplicate("b", 64)
      )

    refute RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", current_documents),
             platform_only
           )

    refute RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", current_documents),
             decisions_only
           )

    exact_bindings = %{
      "docs/governance/product/00_PLATFORM_v1.22.0.md" => String.duplicate("a", 64),
      "docs/governance/product/01_DECISIONS_v1.22.0.md" => String.duplicate("b", 64)
    }

    assert RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", current_documents),
             exact_bindings
           )
  end

  test "requires exactly one current router entry and a binding for each Product document" do
    governance = Jason.decode!(File.read!(Path.join(@root, @governance)))
    documents = governance["governing_documents"]

    bindings = %{
      "docs/governance/product/00_PLATFORM_v1.22.0.md" =>
        Enum.find(documents, &(&1["document_id"] == "PLATFORM_PRODUCT_LAW"))["sha256"],
      "docs/governance/product/01_DECISIONS_v1.22.0.md" =>
        Enum.find(documents, &(&1["document_id"] == "PRODUCT_DECISIONS"))["sha256"]
    }

    assert RecoveryBrowserCopy.product_bindings_current?(governance, bindings)

    refute RecoveryBrowserCopy.product_bindings_current?(
             governance,
             Map.delete(bindings, "docs/governance/product/01_DECISIONS_v1.22.0.md")
           )

    duplicate = Enum.find(documents, &(&1["document_id"] == "PLATFORM_PRODUCT_LAW"))

    refute RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", [duplicate | documents]),
             bindings
           )
  end

  test "denies an unsupported locale instead of falling back" do
    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("fr")
  end

  test "denies when the approved packet is missing", %{root: root} do
    File.rm!(Path.join(root, @packet))

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
  end

  test "denies when the approved packet bytes changed", %{root: root} do
    edit(root, @packet, &(&1 <> "\n"))

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("af")
  end

  test "denies when the delivery route row is missing", %{root: root} do
    edit_json(root, @delivery, fn doc ->
      Map.update!(doc, "delivery_contracts", fn rows ->
        Enum.reject(rows, &(&1["document_id"] == @route_id))
      end)
    end)

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
  end

  test "denies when the delivery route pins a different digest", %{root: root} do
    edit_json(
      root,
      @delivery,
      &update_route(&1, fn row -> Map.put(row, "sha256", String.duplicate("0", 64)) end)
    )

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
  end

  test "denies when a current Product document changed under the packet", %{root: root} do
    edit(root, "docs/governance/product/00_PLATFORM_v1.21.0.md", &(&1 <> "\n"))

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
  end

  test "denies a candidate file at the served path by its unpinned digest", %{root: root} do
    File.cp!(Path.join(@root, @candidate), Path.join(root, @packet))

    assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
  end

  defp edit(root, relative, change) do
    path = Path.join(root, relative)
    File.write!(path, change.(File.read!(path)))
  end

  defp edit_json(root, relative, change) do
    edit(root, relative, &(&1 |> Jason.decode!() |> change.() |> Jason.encode!()))
  end

  defp update_route(doc, change) do
    Map.update!(doc, "delivery_contracts", fn rows ->
      Enum.map(rows, fn
        %{"document_id" => @route_id} = row -> change.(row)
        row -> row
      end)
    end)
  end
end
