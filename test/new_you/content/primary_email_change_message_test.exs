defmodule NewYou.Content.PrimaryEmailChangeMessageTest do
  use ExUnit.Case, async: true

  alias NewYou.Content.PrimaryEmailChangeMessage

  test "WELL-156 binds both exact locale versions for each approved purpose" do
    for role <- [:email_change_confirmation, :email_change_old_address_notice],
        locale <- ["en", "af"] do
      assert {:ok, original} = PrimaryEmailChangeMessage.binding(role, locale)
      assert {:ok, ^original} = PrimaryEmailChangeMessage.binding(role, locale, :well156)
    end
  end

  test "WELL-156 rejects unsupported locales, purposes and contexts" do
    for {role, locale, context} <- [
          {:email_change_confirmation, "fr", :well156},
          {:password_reset, "en", :well156},
          {:email_change_confirmation, "en", :release}
        ] do
      assert {:error, :content_ineligible} =
               PrimaryEmailChangeMessage.binding(role, locale, context)
    end
  end

  @tag :tmp_dir
  test "changed applicability denies every new Phase-9 use", %{tmp_dir: root} do
    approved = "docs/delivery/content-evidence/content_media/email_change_messages"

    for path <- [
          "docs/delivery/CURRENT_DELIVERY_ROUTER.json",
          "docs/governance/CURRENT_GOVERNANCE_ROUTER.json",
          "docs/governance/product/00_PLATFORM_v1.23.0.md",
          "docs/governance/product/00_PLATFORM_v1.22.0.md",
          "docs/governance/product/00_PLATFORM_v1.21.0.md",
          "docs/governance/product/01_DECISIONS_v1.23.0.md",
          "docs/governance/product/01_DECISIONS_v1.22.0.md",
          "docs/governance/product/01_DECISIONS_v1.21.0.md",
          "docs/governance/product/00_PLATFORM_v1.20.0.md",
          "docs/governance/product/01_DECISIONS_v1.20.0.md",
          "docs/governance/product/00_PLATFORM_v1.19.0.md",
          "docs/governance/product/01_DECISIONS_v1.19.0.md"
        ] do
      destination = Path.join(root, path)
      File.mkdir_p!(Path.dirname(destination))
      File.cp!(path, destination)
    end

    destination = Path.join(root, approved)
    File.mkdir_p!(Path.dirname(destination))
    File.cp_r!(approved, destination)
    Process.put({PrimaryEmailChangeMessage, :evidence_root}, root)
    packet = Path.join(destination, "WELL157_PHASE9_APPLICABILITY_EVIDENCE_v0.1.0.json")

    assert {:ok, _} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    law = Path.join(root, "docs/governance/product/00_PLATFORM_v1.23.0.md")
    bytes = File.read!(law)
    File.write!(law, bytes <> "\n")

    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    File.write!(law, bytes)

    assert {:ok, _} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    law = Path.join(root, "docs/governance/product/00_PLATFORM_v1.22.0.md")
    bytes = File.read!(law)
    File.write!(law, bytes <> "\n")

    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    File.write!(law, bytes)

    assert {:ok, _} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    withdrawn =
      packet |> File.read!() |> Jason.decode!() |> put_in(["lifecycle", "state"], "withdrawn")

    File.write!(packet, Jason.encode!(withdrawn))

    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)

    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_old_address_notice, "en", :well156)

    assert {:ok, _} = PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af")
  end

  @approved "docs/delivery/content-evidence/content_media/email_change_messages"
  @confirmation_af "#{@approved}/confirmation-af-v1.txt"

  # Each filesystem case starts from a copy of the genuine approved evidence in a
  # test-owned tmp_dir. The evidence root override lives in this test process only.
  @tag :tmp_dir
  test "a symlinked evidence root is ineligible in both contexts", %{tmp_dir: tmp} do
    real = evidence_fixture!(Path.join(tmp, "real"))
    link = Path.join(tmp, "link")
    File.ln_s!(real, link)

    use_root(real)
    assert_eligible()

    use_root(link)
    assert_ineligible()
  end

  @tag :tmp_dir
  test "a symlinked intermediate directory is ineligible in both contexts", %{tmp_dir: tmp} do
    root = evidence_fixture!(Path.join(tmp, "root"))
    use_root(root)
    assert_eligible()

    directory = Path.join(root, @approved)
    moved = Path.join(tmp, "moved_messages")
    File.rename!(directory, moved)
    File.ln_s!(moved, directory)

    assert_ineligible()
  end

  @tag :tmp_dir
  test "a symlinked final file is ineligible in both contexts", %{tmp_dir: tmp} do
    root = evidence_fixture!(Path.join(tmp, "root"))
    use_root(root)
    assert_eligible()

    file = Path.join(root, @confirmation_af)
    moved = Path.join(tmp, "confirmation-af-v1.txt")
    File.rename!(file, moved)
    File.ln_s!(moved, file)

    assert_ineligible()
  end

  @tag :tmp_dir
  test "a missing final file is ineligible in both contexts", %{tmp_dir: tmp} do
    root = evidence_fixture!(Path.join(tmp, "root"))
    use_root(root)
    assert_eligible()

    File.rm!(Path.join(root, @confirmation_af))

    assert_ineligible()
  end

  @tag :tmp_dir
  test "a directory in place of the final file is ineligible in both contexts", %{tmp_dir: tmp} do
    root = evidence_fixture!(Path.join(tmp, "root"))
    use_root(root)
    assert_eligible()

    file = Path.join(root, @confirmation_af)
    File.rm!(file)
    File.mkdir!(file)

    assert_ineligible()
  end

  @tag :tmp_dir
  test "unchanged copied evidence stays eligible in both contexts", %{tmp_dir: tmp} do
    use_root(evidence_fixture!(Path.join(tmp, "root")))

    for role <- [:email_change_confirmation, :email_change_old_address_notice],
        locale <- ["en", "af"] do
      assert {:ok, original} = PrimaryEmailChangeMessage.binding(role, locale)
      assert {:ok, ^original} = PrimaryEmailChangeMessage.binding(role, locale, :well156)
    end
  end

  defp evidence_fixture!(root) do
    for path <- [
          "docs/delivery/CURRENT_DELIVERY_ROUTER.json",
          "docs/governance/CURRENT_GOVERNANCE_ROUTER.json",
          "docs/governance/product/00_PLATFORM_v1.23.0.md",
          "docs/governance/product/00_PLATFORM_v1.22.0.md",
          "docs/governance/product/01_DECISIONS_v1.23.0.md",
          "docs/governance/product/01_DECISIONS_v1.22.0.md",
          "docs/governance/product/00_PLATFORM_v1.21.0.md",
          "docs/governance/product/01_DECISIONS_v1.21.0.md",
          "docs/governance/product/00_PLATFORM_v1.20.0.md",
          "docs/governance/product/01_DECISIONS_v1.20.0.md",
          "docs/governance/product/00_PLATFORM_v1.19.0.md",
          "docs/governance/product/01_DECISIONS_v1.19.0.md"
        ] do
      destination = Path.join(root, path)
      File.mkdir_p!(Path.dirname(destination))
      File.cp!(path, destination)
    end

    destination = Path.join(root, @approved)
    File.mkdir_p!(Path.dirname(destination))
    File.cp_r!(@approved, destination)
    root
  end

  defp use_root(root), do: Process.put({PrimaryEmailChangeMessage, :evidence_root}, root)

  defp assert_eligible do
    assert {:ok, %{locale: "af"}} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af")

    assert {:ok, %{locale: "af"}} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)
  end

  defp assert_ineligible do
    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af")

    assert {:error, :content_ineligible} =
             PrimaryEmailChangeMessage.binding(:email_change_confirmation, "af", :well156)
  end
end
