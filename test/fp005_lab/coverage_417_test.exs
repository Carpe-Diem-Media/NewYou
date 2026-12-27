defmodule FP005Lab.Coverage417Test do
  use ExUnit.Case, async: true

  alias FP005Lab.Remedy

  @order {:fixture_order, :plan_component_one, :notice_v1}
  @payer :fixture_purchaser
  @window 14 * 86_400
  @plan {:original_purchase_a, :plan_line_a, :zar, 7_000}

  test "no response preserves the open election before expiry and requires closeout evidence at expiry" do
    {:ok, open} =
      Remedy.event(Remedy.new(), @order, @payer, {:notice, :qualified_delivery, true}, 100)

    assert {:ok, ^open} =
             Remedy.event(open, @order, @payer, :check_no_response, 100 + @window - 1)

    assert {:ok, expired} =
             Remedy.event(open, @order, @payer, :check_no_response, 100 + @window)

    assert expired.choice == {:expired, 100, 100 + @window}
    assert expired.outcome == :commerce_closeout_evidence_required
  end

  test "only a usable notice opens the election once" do
    initial = Remedy.new()

    for event <- [{:notice, :queued, true}, {:notice, :qualified_delivery, false}] do
      assert {:ok, ^initial} = Remedy.event(initial, @order, @payer, event, 90)
    end

    assert {:ok, opened} =
             Remedy.event(
               initial,
               @order,
               @payer,
               {:notice, :authenticated_acknowledgement, true},
               100
             )

    assert opened.choice == {:open, 100, 100 + @window}
    assert opened.outcome == :undecided

    assert {:ok, ^opened} =
             Remedy.event(
               opened,
               @order,
               @payer,
               {:notice, :authenticated_acknowledgement, true},
               200
             )
  end

  test "matching obligation with a different component or amount remains owed" do
    qualification = {:fp005_terminal_fixture, :case_a, @plan}
    commitment = {:commerce_commit_fixture, :obligation_a, @plan}

    for plan <- [
          {:original_purchase_a, :other_plan_line, :zar, 7_000},
          {:original_purchase_a, :plan_line_a, :zar, 7_001}
        ] do
      receipt = {:commerce_settled_fixture, :obligation_a, plan}
      assert Remedy.settlement(qualification, commitment, [receipt]) == {:owed, @plan}
    end
  end
end
