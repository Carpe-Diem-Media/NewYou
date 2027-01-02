defmodule NewYou.Content.RecoveryBrowserCopyTest do
  use ExUnit.Case, async: true

  alias NewYou.Content.RecoveryBrowserCopy
  alias NewYou.Content.ProductAuthority

  @root Path.expand("../../..", __DIR__)
  @route_id "FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED"
  @delivery "docs/delivery/CURRENT_DELIVERY_ROUTER.json"
  @governance "docs/governance/CURRENT_GOVERNANCE_ROUTER.json"
  @packet "docs/delivery/content-evidence/copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.6.0.json"
  @predecessor_packet "docs/delivery/content-evidence/copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.5.0.json"
  @predecessor_packet_sha "9404a53c6027b399636861a44e156c953db47eafb49a177773b8f7529cdbc3ec"
  @historical_packet "docs/delivery/content-evidence/copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.4.0.json"
  @historical_packet_sha "6e253758d72e3c3139fe01e806b1e0058988227abde663c59c616cbae8dd599b"
  @candidate "docs/delivery/content-evidence/copy/evidence/WELL183_RECOVERY_PHASE9_BROWSER_COPY_CANDIDATE_v0.6.0.json"
  @product_documents [
    "docs/governance/product/00_PLATFORM_v1.19.0.md",
    "docs/governance/product/00_PLATFORM_v1.20.0.md",
    "docs/governance/product/00_PLATFORM_v1.21.0.md",
    "docs/governance/product/00_PLATFORM_v1.22.0.md",
    "docs/governance/product/00_PLATFORM_v1.23.0.md",
    "docs/governance/product/01_DECISIONS_v1.19.0.md",
    "docs/governance/product/01_DECISIONS_v1.20.0.md",
    "docs/governance/product/01_DECISIONS_v1.21.0.md",
    "docs/governance/product/01_DECISIONS_v1.22.0.md",
    "docs/governance/product/01_DECISIONS_v1.23.0.md"
  ]

  # Evidence is copied into a temporary root and read through the test-only seam.
  # Repository evidence is never modified.
  setup do
    root =
      Path.join(System.tmp_dir!(), "recovery_browser_copy_#{System.unique_integer([:positive])}")

    for relative <- [
          @delivery,
          @governance,
          @packet,
          @predecessor_packet,
          @historical_packet | @product_documents
        ] do
      destination = Path.join(root, relative)
      File.mkdir_p!(Path.dirname(destination))
      File.cp!(Path.join(@root, relative), destination)
    end

    Process.put({RecoveryBrowserCopy, :evidence_root}, root)
    on_exit(fn -> File.rm_rf!(root) end)

    %{root: root}
  end

  test "the current approved Recovery wording loads all 18 keys in both required locales", %{
    root: root
  } do
    governance = Jason.decode!(File.read!(Path.join(root, @governance)))

    assert {:ok, _v1_19_bindings} =
             ProductAuthority.historical_bindings(governance, reader(root))

    packet = Jason.decode!(File.read!(Path.join(root, @packet)))
    items = packet["candidate"]["copy_items"]
    expected_keys = MapSet.new(Enum.map(items, & &1["key"]))
    bindings = packet["candidate"]["authority_sha256"]

    assert length(items) == 18
    assert MapSet.size(expected_keys) == 18
    assert RecoveryBrowserCopy.product_bindings_current?(governance, bindings)

    assert {:ok, en} = RecoveryBrowserCopy.load("en")
    assert map_size(en) == 18
    assert MapSet.new(Map.keys(en)) == expected_keys
    assert en["identity.recovery.request.title"] == "Recover your account"

    assert {:ok, af} = RecoveryBrowserCopy.load("af")
    assert map_size(af) == 18
    assert MapSet.new(Map.keys(af)) == expected_keys
    assert af["identity.recovery.request.title"] == "Herstel jou rekening"
  end

  test "the loader rejects stale authority bindings after validating current ProductAuthority", %{
    root: root
  } do
    governance = Jason.decode!(File.read!(Path.join(root, @governance)))
    current_packet = Jason.decode!(File.read!(Path.join(root, @packet)))
    historical_bytes = File.read!(Path.join(root, @historical_packet))
    historical_packet = Jason.decode!(historical_bytes)
    historical_sha = Base.encode16(:crypto.hash(:sha256, historical_bytes), case: :lower)
    historical_filename = Path.basename(@historical_packet)

    assert {:ok, _v1_19_bindings} =
             ProductAuthority.historical_bindings(governance, reader(root))

    assert RecoveryBrowserCopy.product_bindings_current?(
             governance,
             current_packet["candidate"]["authority_sha256"]
           )

    refute RecoveryBrowserCopy.product_bindings_current?(
             governance,
             historical_packet["candidate"]["authority_sha256"]
           )

    assert {:ok, _current_copy} = RecoveryBrowserCopy.load("en")
    assert historical_sha == @historical_packet_sha

    edit_json(root, @delivery, fn delivery ->
      update_route(delivery, fn route ->
        route
        |> Map.put("canonical_filename", historical_filename)
        |> Map.put("repository_path", @historical_packet)
        |> Map.put("sha256", historical_sha)
      end)
    end)

    for locale <- ["en", "af"] do
      assert {:error, :content_ineligible} =
               RecoveryBrowserCopy.load_with_pins_for_test(
                 locale,
                 historical_filename,
                 @historical_packet,
                 historical_sha
               )
    end
  end

  test "unchanged 0.5.0 copy cannot authorize use under the current 1.23 pair", %{root: root} do
    governance = Jason.decode!(File.read!(Path.join(root, @governance)))
    predecessor_bytes = File.read!(Path.join(root, @predecessor_packet))
    predecessor = Jason.decode!(predecessor_bytes)
    current = Jason.decode!(File.read!(Path.join(root, @packet)))

    assert Base.encode16(:crypto.hash(:sha256, predecessor_bytes), case: :lower) ==
             @predecessor_packet_sha

    assert current["candidate"]["copy_items"] == predecessor["candidate"]["copy_items"]
    assert {:ok, _} = ProductAuthority.historical_bindings(governance, reader(root))

    refute RecoveryBrowserCopy.product_bindings_current?(
             governance,
             predecessor["candidate"]["authority_sha256"]
           )

    for locale <- ["en", "af"] do
      assert {:ok, loaded} = RecoveryBrowserCopy.load(locale)

      assert loaded ==
               Map.new(predecessor["candidate"]["copy_items"], fn item ->
                 {item["key"], item["locales"][locale]["text"]}
               end)
    end

    filename = Path.basename(@predecessor_packet)

    edit_json(root, @delivery, fn delivery ->
      update_route(delivery, fn route ->
        route
        |> Map.put("canonical_filename", filename)
        |> Map.put("repository_path", @predecessor_packet)
        |> Map.put("sha256", @predecessor_packet_sha)
      end)
    end)

    for locale <- ["en", "af"] do
      assert {:error, :content_ineligible} =
               RecoveryBrowserCopy.load_with_pins_for_test(
                 locale,
                 filename,
                 @predecessor_packet,
                 @predecessor_packet_sha
               )
    end
  end

  test "rejects explicit historical Recovery bindings after ProductAuthority validates the current pair",
       %{
         root: root
       } do
    governance = Jason.decode!(File.read!(Path.join(@root, @governance)))
    historical_packet = Jason.decode!(File.read!(Path.join(root, @historical_packet)))
    historical_bindings = historical_packet["candidate"]["authority_sha256"]

    # ProductAuthority verifies the current document pair and predecessor chain before this
    # test proves that the immutable v0.4.0 Recovery approval still has stale authority bindings.
    assert {:ok, _v1_19_bindings} =
             ProductAuthority.historical_bindings(governance, reader(root))

    refute RecoveryBrowserCopy.product_bindings_current?(governance, historical_bindings)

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
             historical_bindings
           )

    platform_only =
      Map.put(
        historical_bindings,
        "docs/governance/product/00_PLATFORM_v1.23.0.md",
        String.duplicate("a", 64)
      )

    decisions_only =
      Map.put(
        historical_bindings,
        "docs/governance/product/01_DECISIONS_v1.23.0.md",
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
      "docs/governance/product/00_PLATFORM_v1.23.0.md" => String.duplicate("a", 64),
      "docs/governance/product/01_DECISIONS_v1.23.0.md" => String.duplicate("b", 64)
    }

    assert RecoveryBrowserCopy.product_bindings_current?(
             Map.put(governance, "governing_documents", current_documents),
             exact_bindings
           )
  end

  defp reader(root) do
    fn path -> File.read(Path.join(root, path)) end
  end

  test "requires exactly one current router entry and a binding for each Product document" do
    governance = Jason.decode!(File.read!(Path.join(@root, @governance)))
    documents = governance["governing_documents"]

    bindings = %{
      "docs/governance/product/00_PLATFORM_v1.23.0.md" =>
        Enum.find(documents, &(&1["document_id"] == "PLATFORM_PRODUCT_LAW"))["sha256"],
      "docs/governance/product/01_DECISIONS_v1.23.0.md" =>
        Enum.find(documents, &(&1["document_id"] == "PRODUCT_DECISIONS"))["sha256"]
    }

    assert RecoveryBrowserCopy.product_bindings_current?(governance, bindings)

    refute RecoveryBrowserCopy.product_bindings_current?(
             governance,
             Map.delete(bindings, "docs/governance/product/01_DECISIONS_v1.23.0.md")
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
    for version <- ["1.21.0", "1.22.0", "1.23.0"] do
      path = "docs/governance/product/00_PLATFORM_v#{version}.md"
      original = File.read!(Path.join(root, path))
      edit(root, path, &(&1 <> "\n"))
      assert {:error, :content_ineligible} = RecoveryBrowserCopy.load("en")
      File.write!(Path.join(root, path), original)
      assert {:ok, _} = RecoveryBrowserCopy.load("en")
    end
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
