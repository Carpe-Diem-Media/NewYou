defmodule FP005Lab.EarlyElectionTest do
  use ExUnit.Case, async: true
  alias FP005Lab.EarlyElection, as: Election
  @order :order_a
  @window 336 * 60 * 60
  defp new, do: Election.new(@order, {:plan_allocation, :zar, 7000})
  defp event(state, event, at), do: Election.observe(state, @order, event, at)

  test "early election survives later qualifying notice without invented start" do
    {:ok, elected} = event(new(), {:elect, :retain}, 10)
    assert elected.window == nil
    {:ok, started} = event(elected, {:notice, :authenticated_acknowledgement, true, true}, 20)
    assert started.window == {20, 20 + @window}
    assert started.election == {:retain, 10}
    {:ok, result} = event(started, :prove_expiry, 20 + @window)
    assert result.obligation == nil
    assert result.assessment == :preserved
  end

  test "an early refund request is intent only and a foreign notice cannot start the clock" do
    {:ok, elected} = event(new(), {:elect, :request_refund}, 10)
    assert elected.window == nil
    assert elected.obligation == nil
    assert elected.settlement == :unobserved
    assert {:ok, ^elected} = event(elected, {:elect, :request_refund}, 11)

    assert {:error, :foreign_order} =
             Election.observe(
               elected,
               :order_b,
               {:notice, :authenticated_acknowledgement, true, true},
               12
             )

    assert {:error, :already_decided} = event(elected, {:elect, :retain}, 13)
  end

  test "only complete exercisable qualifying notice starts once" do
    for notice <- [
          {:notice, :presentation, true, true},
          {:notice, :provider_acceptance, true, true},
          {:notice, :unproved_delivery, true, true},
          {:notice, :authenticated_acknowledgement, false, true},
          {:notice, :qualified_successful_approved_delivery, true, false}
        ] do
      assert {:ok, %{window: nil}} = event(new(), notice, 1)
    end

    {:ok, state} =
      event(new(), {:notice, :qualified_successful_approved_delivery, true, true}, 100)

    for event <- [
          :reminder,
          :staff_extension,
          {:notice, :authenticated_acknowledgement, true, true}
        ] do
      assert {:ok, ^state} = event(state, event, 200)
    end

    assert {:error, :foreign_order} =
             Election.observe(state, :order_b, :prove_expiry, 100 + @window)

    assert {:ok, elected} = event(state, {:elect, :retain}, 100 + @window - 1)
    assert {:ok, ^elected} = event(elected, {:elect, :retain}, 100 + @window - 1)

    assert {:error, :already_decided} =
             event(elected, {:elect, :request_refund}, 100 + @window - 1)

    assert {:error, :expired} = event(state, {:elect, :retain}, 100 + @window)
  end

  test "proven expiry creates one original allocation obligation, not settlement" do
    {:ok, state} = event(new(), {:notice, :authenticated_acknowledgement, true, true}, 100)
    assert {:ok, ^state} = event(state, :prove_expiry, 99 + @window)
    {:ok, owed} = event(state, :prove_expiry, 100 + @window)
    obligation = {:refund_original_plan_allocation, @order, {:plan_allocation, :zar, 7000}}
    assert owed.obligation == obligation
    assert owed.settlement == :unobserved
    assert owed.assessment == :preserved
    assert {:ok, ^owed} = event(owed, :prove_expiry, 100 + @window)

    assert {:error, :foreign_or_missing_obligation} =
             event(owed, {:settlement_observed, :other}, 101 + @window)

    {:ok, settled} = event(owed, {:settlement_observed, obligation}, 101 + @window)
    assert settled.settlement == :observed
    assert {:ok, ^settled} = event(settled, {:settlement_observed, obligation}, 101 + @window)
  end

  test "settlement evidence cannot predate the original obligation observation" do
    {:ok, state} = event(new(), {:notice, :authenticated_acknowledgement, true, true}, 100)
    obligation_at = 110 + @window
    {:ok, owed} = event(state, :prove_expiry, obligation_at)
    evidence = {:settlement_observed, owed.obligation}

    # An older open fixture may not have the new observation key.
    assert {:ok, ^owed} =
             event(Map.delete(state, :obligation_observed_at), :prove_expiry, obligation_at)

    assert {:review, :timing_uncertain} = event(owed, evidence, obligation_at - 1)
    assert owed.settlement == :unobserved
    assert owed.assessment == :preserved

    assert owed.obligation_observed_at == obligation_at
    assert {:ok, ^owed} = event(owed, :prove_expiry, obligation_at + 4)

    assert {:review, :timing_uncertain} =
             event(Map.delete(owed, :obligation_observed_at), evidence, obligation_at + 1)

    assert {:ok, settled} = event(owed, evidence, obligation_at + 1)
    assert settled.settlement == :observed
    assert settled.obligation == owed.obligation
    assert settled.assessment == :preserved
    assert {:ok, ^settled} = event(settled, evidence, obligation_at + 1)
    assert {:review, :timing_uncertain} = event(settled, evidence, obligation_at - 1)
  end

  test "disputes and interrupted access require review without resolving expiry" do
    for reason <- [:disputed_evidence, :access_interrupted] do
      {:ok, state} = event(new(), reason, 1)
      assert {:review, ^reason} = event(state, :prove_expiry, @window + 1)
      assert state.obligation == nil
    end
  end
end
