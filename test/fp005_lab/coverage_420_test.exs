defmodule FP005Lab.Coverage420Test do
  use ExUnit.Case, async: true

  alias FP005Lab.Continuity

  defp delivery(plan) do
    %{
      subject: "subject",
      right: "right",
      plan: plan,
      pin: %{shared: "s", en: "en", af: "af"},
      result: [plan]
    }
  end

  defp qualification do
    %{
      included_credit: true,
      digital: true,
      materially_different: true,
      selected: true,
      original_at: 0,
      completed_at: 1,
      requested_at: 90 * 86_400
    }
  end

  test "each qualification guard rejects a false value" do
    {:ok, state} = Continuity.new(delivery("v1"))

    for guard <- [:materially_different, :included_credit, :digital] do
      assert {:error, :ineligible} =
               Continuity.reserve_benefit(
                 state,
                 "reservation",
                 Map.put(qualification(), guard, false)
               )
    end
  end

  test "a correction makes the reserved predecessor stale until release and re-reservation" do
    {:ok, state} = Continuity.new(delivery("v1"))
    {:ok, reserved} = Continuity.reserve_benefit(state, "r1", qualification())
    assert reserved.reservation.predecessor == "v1"

    {:ok, corrected} = Continuity.correct(reserved, "v1", delivery("v2"), true)
    assert {:error, :stale} = Continuity.deliver_benefit(corrected, "r1", delivery("v3"), true)
    assert {:error, :stale} = Continuity.deliver_benefit(corrected, "r1", delivery("v2"), true)
    assert corrected.benefit == :reserved
    assert corrected.history == %{"v1" => delivery("v1"), "v2" => delivery("v2")}

    {:ok, released} = Continuity.fail_benefit(corrected, "r1")
    assert released.benefit == :available
    assert released.reservation == nil
    {:ok, retried} = Continuity.reserve_benefit(released, "r2", qualification())
    assert retried.reservation.predecessor == "v2"
    assert retried.history == corrected.history
  end
end
