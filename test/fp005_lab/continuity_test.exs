defmodule FP005Lab.ContinuityTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Continuity

  defp delivery(plan \\ "v1"),
    do: %{
      subject: "subject",
      right: "right",
      plan: plan,
      pin: %{shared: "s", en: "en", af: "af"},
      result: [plan]
    }

  defp qualification,
    do: %{
      included_credit: true,
      digital: true,
      materially_different: true,
      selected: true,
      original_at: 0,
      completed_at: 1,
      requested_at: 90 * 86_400
    }

  test "activation and exact safety pause/resume preserve delivery and reject stale authority" do
    {:ok, state} = Continuity.new(delivery())
    assert {:error, :denied} = Continuity.activate(state, "v1", false)
    {:ok, active} = Continuity.activate(state, "v1", true)
    {:ok, paused} = Continuity.pause(active, "v1")
    assert {:ok, ^paused} = Continuity.pause(paused, "v1")
    assert {:error, :denied} = Continuity.resume(paused, "v1", false, true)
    assert {:error, :denied} = Continuity.resume(paused, "v1", true, false)
    assert {:error, :stale} = Continuity.resume(paused, "other", true, true)
    {:ok, resumed} = Continuity.resume(paused, "v1", true, true)
    assert resumed.current == "v1"
    assert resumed.history["v1"] == delivery()
    assert resumed.right == "right"
  end

  test "correction retains history and advances a single successor without benefit consumption" do
    {:ok, state} = Continuity.new(delivery())
    {:ok, state} = Continuity.activate(state, "v1", true)
    {:ok, state} = Continuity.pause(state, "v1")
    assert {:error, :denied} = Continuity.correct(state, "v1", delivery("v2"), false)
    {:ok, corrected} = Continuity.correct(state, "v1", delivery("v2"), true)
    assert corrected.status == :paused
    assert corrected.history["v1"] == delivery()
    assert corrected.history["v2"] == delivery("v2")
    assert corrected.benefit == :available
    assert {:ok, ^corrected} = Continuity.correct(corrected, "v1", delivery("v2"), true)
    assert {:error, :stale} = Continuity.correct(corrected, "v1", delivery("v3"), true)
    assert {:error, :stale} = Continuity.resume(corrected, "v1", true, true)
    assert {:ok, %{status: :active}} = Continuity.resume(corrected, "v2", true, true)
  end

  test "a pause after reservation still applies to the regenerated plan" do
    {:ok, state} = Continuity.new(delivery())
    {:ok, active} = Continuity.activate(state, "v1", true)
    {:ok, reserved} = Continuity.reserve_benefit(active, "r", qualification())
    {:ok, paused} = Continuity.pause(reserved, "v1")
    {:ok, successor} = Continuity.deliver_benefit(paused, "r", delivery("v2"), true)

    assert successor.status == :paused
    assert successor.benefit == :consumed
    assert {:error, :denied} = Continuity.activate(successor, "v2", true)
    assert {:error, :denied} = Continuity.resume(successor, "v2", false, true)
    assert {:ok, %{status: :active}} = Continuity.resume(successor, "v2", true, true)
  end

  test "a retained-access repair cannot complete a reservation for its old predecessor" do
    {:ok, state} = Continuity.new(delivery())
    {:ok, active} = Continuity.activate(state, "v1", true)
    {:ok, reserved} = Continuity.reserve_benefit(active, "before-repair", qualification())
    {:ok, repaired} = Continuity.correct(reserved, "v1", delivery("v2"), true)

    assert repaired.benefit == :reserved
    assert repaired.reservation == reserved.reservation
    assert repaired.completed == nil
    assert {:ok, ^repaired} = Continuity.correct(repaired, "v1", delivery("v2"), true)

    assert {:error, :stale} =
             Continuity.deliver_benefit(repaired, "before-repair", delivery("v2"), true)

    assert {:error, :stale} =
             Continuity.deliver_benefit(repaired, "before-repair", delivery("v3"), true)

    {:ok, released} = Continuity.fail_benefit(repaired, "before-repair")
    {:ok, fresh} = Continuity.reserve_benefit(released, "after-repair", qualification())
    {:ok, regenerated} = Continuity.deliver_benefit(fresh, "after-repair", delivery("v3"), true)

    assert regenerated.benefit == :consumed

    assert regenerated.completed == %{
             id: "after-repair",
             predecessor: "v2",
             successor: delivery("v3")
           }

    assert regenerated.history == %{
             "v1" => delivery(),
             "v2" => delivery("v2"),
             "v3" => delivery("v3")
           }

    assert {:ok, ^regenerated} =
             Continuity.deliver_benefit(regenerated, "after-repair", delivery("v3"), true)
  end

  test "a regeneration receipt is not a repair receipt" do
    {:ok, state} = Continuity.new(delivery())
    {:ok, reserved} = Continuity.reserve_benefit(state, "regeneration", qualification())

    {:ok, regenerated} =
      Continuity.deliver_benefit(reserved, "regeneration", delivery("v2"), true)

    assert regenerated.status == :delivered
    assert {:error, :stale} = Continuity.correct(regenerated, "v1", delivery("v2"), true)
  end

  test "benefit qualification, failure, replay and one successful exercise" do
    {:ok, state} = Continuity.new(delivery())
    {:ok, state} = Continuity.activate(state, "v1", true)

    assert {:error, :ineligible} =
             Continuity.reserve_benefit(state, "r", %{qualification() | selected: false})

    assert {:error, :ineligible} =
             Continuity.reserve_benefit(state, "r", %{
               qualification()
               | requested_at: 90 * 86_400 + 1
             })

    {:ok, reserved} = Continuity.reserve_benefit(state, "r", qualification())
    assert {:ok, ^reserved} = Continuity.reserve_benefit(reserved, "r", qualification())
    assert {:error, :unavailable} = Continuity.reserve_benefit(reserved, "other", qualification())
    {:ok, failed} = Continuity.fail_benefit(reserved, "r")
    assert failed.benefit == :available
    assert {:error, :stale} = Continuity.reserve_benefit(failed, "r", qualification())
    {:ok, retried} = Continuity.reserve_benefit(failed, "r2", qualification())
    assert {:error, :stale} = Continuity.deliver_benefit(retried, "r", delivery("late"), true)
    assert {:error, :stale} = Continuity.fail_benefit(retried, "r")
    assert {:error, :denied} = Continuity.deliver_benefit(retried, "r2", delivery("v2"), false)
    {:ok, delivered} = Continuity.deliver_benefit(retried, "r2", delivery("v2"), true)
    assert delivered.benefit == :consumed
    assert {:ok, ^delivered} = Continuity.deliver_benefit(delivered, "r2", delivery("v2"), true)
    assert {:error, :unavailable} = Continuity.reserve_benefit(delivered, "r3", qualification())
    assert delivered.right == "right"
  end
end
