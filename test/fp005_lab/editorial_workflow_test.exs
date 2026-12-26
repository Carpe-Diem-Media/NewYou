defmodule FP005Lab.EditorialWorkflowTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{EditorialWorkflow, Media}
  @scope "purchase"
  @draft %{"en" => "Next week", "af" => "Volgende week"}
  @editor %{id: Ecto.UUID.generate(), role: :editor, scope: @scope}
  @reviewer %{id: Ecto.UUID.generate(), role: :reviewer, scope: @scope}
  @publisher %{id: Ecto.UUID.generate(), role: :publisher, scope: @scope}

  defp run(s, actor, action, params \\ %{}, now \\ 10) do
    assert {:ok, updated} = EditorialWorkflow.command(s, actor, action, params, now)
    updated
  end

  defp ready do
    EditorialWorkflow.new(@scope)
    |> run(@editor, "save", @draft)
    |> run(@reviewer, "approve_en")
    |> run(@reviewer, "approve_af", %{"expires_at" => "30"})
  end

  test "scope, actor identity, exact title and locale approvals bind a cut" do
    s = EditorialWorkflow.new(@scope)
    assert EditorialWorkflow.available?(s, "shared-1", 10)

    for actor <- [@publisher, %{@editor | scope: "foreign"}, %{@editor | id: nil}] do
      assert {:error, :denied} = EditorialWorkflow.command(s, actor, "save", @draft, 10)
    end

    s = run(s, @editor, "save", @draft)
    refute EditorialWorkflow.available?(s, "shared-2", 10)

    assert {:error, :denied} =
             EditorialWorkflow.command(s, %{@editor | role: :reviewer}, "approve_en", %{}, 10)

    assert {:error, :stale} =
             EditorialWorkflow.command(s, @reviewer, "approve_en", %{"target" => "unknown"}, 10)

    s = run(s, @reviewer, "approve_en")
    assert {:error, :ineligible} = EditorialWorkflow.command(s, @publisher, "publish", %{}, 10)
    s = run(s, @reviewer, "approve_af")
    edited = put_in(s.titles["shared-2"].af, "Other")

    assert {:error, :ineligible} =
             EditorialWorkflow.command(edited, @publisher, "publish", %{}, 10)

    assert EditorialWorkflow.view(s, :participant, 10) == %{}
  end

  test "stale saves and a different identity cannot overwrite a bound draft" do
    s = ready()

    assert {:error, :stale} =
             EditorialWorkflow.command(s, @editor, "save", Map.put(@draft, "revision", "1"), 11)

    assert {:error, :denied} =
             EditorialWorkflow.command(
               s,
               %{@reviewer | id: Ecto.UUID.generate()},
               "revoke_af",
               %{},
               11
             )

    assert %{target: "shared-2", approved_en: true, approved_af: true, media_allowed: true} =
             EditorialWorkflow.view(s, :publisher, 11)
  end

  test "a scheduled release rechecks media rights and the exact execution target" do
    s = ready() |> run(@publisher, "schedule", %{"due" => 15}) |> run(@publisher, "revoke_media")
    assert {:error, :ineligible} = EditorialWorkflow.command(s, @publisher, "execute", %{}, 15)
    s = run(s, @publisher, "restore_media", %{}, 16)

    assert {:error, :stale} =
             EditorialWorkflow.command(s, @publisher, "execute", %{"target" => "shared-1"}, 16)

    s = run(s, @publisher, "execute", %{}, 16)
    assert EditorialWorkflow.available?(s, "shared-2", 16)
  end

  test "execution pins the reviewed pair despite a later draft and retries after expiry" do
    s = ready() |> run(@publisher, "schedule", %{"due" => "30"}) |> run(@editor, "save", @draft)
    assert {:error, :not_due} = EditorialWorkflow.command(s, @publisher, "execute", %{}, 29)
    assert {:error, :ineligible} = EditorialWorkflow.command(s, @publisher, "execute", %{}, 30)
    assert s.editorial.current.shared == "shared-1"
    s = run(s, @reviewer, "approve_af", %{"target" => "shared-2"}, 31)
    s = run(s, @publisher, "execute", %{}, 31)
    assert s.editorial.current.shared == "shared-2"
    assert s == run(s, @publisher, "execute", %{}, 32)
    assert EditorialWorkflow.available?(s, "shared-1", 32)
    refute EditorialWorkflow.available?(s, "shared-3", 32)
    assert {:error, :ineligible} = EditorialWorkflow.command(s, @publisher, "publish", %{}, 32)
  end

  test "withdrawal of a retained edition leaves the successor available and audits the target" do
    s = ready() |> run(@publisher, "publish")
    target = %{"target" => "shared-1"}
    assert EditorialWorkflow.available?(s, "shared-1", 10)
    retired = run(s, @publisher, "withdraw", target)
    refute EditorialWorkflow.available?(retired, "shared-1", 10)
    assert EditorialWorkflow.available?(retired, "shared-2", 10)
    assert retired.editorial.current == s.editorial.current
    assert retired.editorial.history == s.editorial.history
    assert [%{action: "withdraw", target: "shared-1"} | _] = retired.editorial.audit
    assert ^retired = run(retired, @publisher, "withdraw", target)
  end

  test "withdrawal fences the scheduled predecessor and cannot resurrect a pin" do
    s = ready() |> run(@publisher, "schedule", %{"due" => 20}) |> run(@publisher, "withdraw")
    refute EditorialWorkflow.available?(s, "shared-1", 20)
    assert {:error, :stale} = EditorialWorkflow.command(s, @publisher, "execute", %{}, 20)

    assert {:error, :stale} =
             EditorialWorkflow.command(s, @publisher, "publish", %{"target" => "shared-1"}, 20)
  end

  test "material correction replaces exact predecessor and revocation blocks access" do
    s = ready()

    assert {:error, :stale} =
             EditorialWorkflow.command(s, @publisher, "correct", %{"predecessor" => "old"}, 10)

    s = run(s, @publisher, "correct", %{"predecessor" => "shared-1"})
    refute EditorialWorkflow.available?(s, "shared-1", 10)
    assert s.titles["shared-1"].af == "Jou week"
    assert EditorialWorkflow.available?(s, "shared-2", 29)
    refute EditorialWorkflow.available?(s, "shared-2", 30)
    s = run(s, @reviewer, "revoke_en")
    refute EditorialWorkflow.available?(s, "shared-2", 11)
    s = run(s, @reviewer, "approve_en")
    assert EditorialWorkflow.available?(s, "shared-2", 12)
  end

  test "repair follows only correction links and rechecks the final edition" do
    s =
      ready()
      |> run(@publisher, "correct")
      |> run(@editor, "save", @draft)
      |> run(@reviewer, "approve_en")
      |> run(@reviewer, "approve_af", %{"expires_at" => 20})
      |> run(@publisher, "correct")

    assert Enum.map(s.editorial.history, & &1.shared) == ["shared-2", "shared-1"]
    assert {:ok, %{shared: "shared-3"}} = EditorialWorkflow.repair_cut(s, "shared-1", 19)
    assert EditorialWorkflow.repairable?(s, "shared-1", 19)
    refute EditorialWorkflow.repairable?(s, "shared-1", 20)
    refute EditorialWorkflow.repairable?(s, "shared-3", 19)

    for {actor, action} <- [
          {@publisher, "withdraw"},
          {@publisher, "revoke_media"},
          {@reviewer, "revoke_en"}
        ] do
      refute EditorialWorkflow.repairable?(run(s, actor, action), "shared-1", 19)
    end

    refute EditorialWorkflow.repairable?(run(ready(), @publisher, "publish"), "shared-1", 19)
  end

  test "ordinary publication leaves the linked correction available for repair" do
    corrected = run(ready(), @publisher, "correct")

    s =
      corrected
      |> run(@editor, "save", %{"en" => "Unrelated", "af" => "Onverwant"})
      |> run(@reviewer, "approve_en")
      |> run(@reviewer, "approve_af")
      |> run(@publisher, "publish")

    assert s.editorial.current.shared == "shared-3"
    assert EditorialWorkflow.available?(s, "shared-2", 19)
    assert EditorialWorkflow.repairable?(s, "shared-1", 19)
    assert EditorialWorkflow.repair_cut(s, "shared-1", 19) == {:ok, corrected.editorial.current}
    refute EditorialWorkflow.repairable?(s, "shared-2", 19)
    refute EditorialWorkflow.repairable?(s, "shared-1", 30)
  end

  test "media rights are scoped, checked at activation and read, and recoverable" do
    s = ready()
    s = run(s, @publisher, "revoke_media")
    refute EditorialWorkflow.available?(s, "shared-1", 10)
    assert {:error, :ineligible} = EditorialWorkflow.command(s, @publisher, "publish", %{}, 10)
    s = run(s, @publisher, "restore_media")
    assert EditorialWorkflow.available?(s, "shared-1", 10)
    media = s.editorial.media
    refute Media.allowed?(media, "foreign", media.id, 10)
    refute Media.allowed?(%{media | bytes: "changed"}, @scope, media.id, 10)
    refute Media.allowed?(%{media | scan: :pending}, @scope, media.id, 10)
    refute Media.allowed?(%{media | expires_at: 10}, @scope, media.id, 10)
  end
end
