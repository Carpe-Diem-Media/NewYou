defmodule FP005Lab.FirstDayEvidenceTest do
  use ExUnit.Case, async: true
  alias FP005Lab.FirstDayEvidence, as: Evidence

  defp delivered do
    edition = %{
      plan: "version-a",
      receipt_id: "receipt",
      pin: %{shared: "v1", en: "e1", af: "a1"}
    }

    %{
      status: :active,
      request: "request",
      entitlement: {:consumed, "receipt"},
      lifecycle: %{continuity: %{current: "version-a"}, library: %{delivery: edition}},
      history: ["version-a"],
      menus: %{"version-a" => %{kj: [%{day: 1}]}},
      unit: :kj
    }
  end

  test "activation, opening the plan, and any ordinary entry are not first-day confirmation" do
    s = put_in(delivered(), [:lifecycle, :library, :entries], %{"daily" => %{value: :good}})
    assert {:ok, target, :unknown} = Evidence.inspect_source(s)

    assert target == %{
             request: "request",
             delivery: "receipt",
             edition: "version-a",
             pin: %{shared: "v1", en: "e1", af: "a1"},
             day: 1
           }
  end

  test "only an explicit confirmation bound to the viewed first edition yields one occurrence" do
    s = delivered()
    {:ok, shown, :unknown} = Evidence.inspect_source(s)
    assert {:error, :unknown} = Evidence.confirm(s, %{shown | edition: "version-b"}, 7)
    assert {:ok, updated} = Evidence.confirm(s, shown, 7)

    assert {:ok, ^shown,
            %{kind: :first_day_confirmed, target: ^shown, workspace_revision: 7} = occurrence} =
             Evidence.inspect_source(updated)

    assert {:already, ^occurrence} = Evidence.confirm(updated, shown, 9)
    assert updated.lifecycle.library.delivery == s.lifecycle.library.delivery
  end

  test "a successor, different receipt, paused version or absent day is not inherited evidence" do
    s = delivered()
    {:ok, target, _} = Evidence.inspect_source(s)
    {:ok, confirmed} = Evidence.confirm(s, target, 4)

    for changed <- [
          put_in(confirmed, [:history], ["successor", "version-a"]),
          put_in(confirmed, [:entitlement], {:consumed, "other"}),
          %{confirmed | status: :paused},
          %{confirmed | menus: %{}}
        ] do
      assert {:error, :unknown} = Evidence.inspect_source(changed)
      assert {:error, :unknown} = Evidence.confirm(changed, target, 5)
    end
  end

  test "a conflicting stored observation stays unknown and is not silently replaced" do
    s = delivered()
    {:ok, shown, _} = Evidence.inspect_source(s)
    conflicting = put_in(s, [:lifecycle, :library, :first_day_confirmation], %{kind: :other})
    assert {:error, :unknown} = Evidence.inspect_source(conflicting)
    assert {:error, :unknown} = Evidence.confirm(conflicting, shown, 4)
  end
end
