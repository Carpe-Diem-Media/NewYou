defmodule FP005Lab.RemedyTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Remedy
  alias NewYou.FP004Lab.StaffReviewClockProof, as: Staff

  @order {:fixture_order, :plan_component_one, :notice_v1}
  @payer :fixture_purchaser
  @plan_a {:original_purchase_a, :plan_line_a, :zar, 7_000}
  @plan_b {:original_purchase_b, :plan_line_b, :zar, 8_500}
  @qualified_a {:fp005_terminal_fixture, :case_a, @plan_a}
  @qualified_b {:fp005_terminal_fixture, :case_b, @plan_b}
  @commit_a {:commerce_commit_fixture, :obligation_a, @plan_a}
  @commit_b {:commerce_commit_fixture, :obligation_b, @plan_b}
  @receipt_a {:commerce_settled_fixture, :obligation_a, @plan_a}
  @window 14 * 86_400

  defp notice(state),
    do: Remedy.event(state, @order, @payer, {:notice, :qualified_delivery, true}, 100)

  defp staff(ref, paid, intake, lead) do
    {:ok, initial} =
      Staff.open({:fixture_commerce_paid, ref, paid}, {:fixture_onboarding_complete, ref, intake})

    {:ok, extended} =
      Staff.extend(initial, lead, initial.staff_due, 100 + @window + 100, :fixture_capacity)

    extended
  end

  test "original window survives reminders, matching extension and replay; one choice only" do
    {:ok, state} = notice(Remedy.new())
    assert state.choice == {:open, 100, 100 + @window}
    {:ok, state} = Remedy.event(state, @order, @payer, :reminder, 150)

    {:ok, state} =
      Remedy.event(
        state,
        @order,
        @payer,
        {:staff_extension, staff(:case_a, 20, 30, :fixture_lead_a)},
        200
      )

    {:ok, state} = notice(state)
    assert state.choice == {:open, 100, 100 + @window}

    {:ok, chosen} = Remedy.event(state, @order, @payer, {:choose, :keep}, 100 + @window - 1)
    assert chosen.outcome == :retain_intent_pending_owner
    refute chosen.plan_fulfilled

    assert {:ok, ^chosen} =
             Remedy.event(chosen, @order, @payer, {:choose, :keep}, 100 + @window - 1)

    assert {:error, :already_decided} =
             Remedy.event(chosen, @order, @payer, {:choose, :request_refund}, 100 + @window - 1)
  end

  test "expiry seals the original window without establishing a Commerce obligation" do
    {:ok, open} = notice(Remedy.new())
    deadline = 100 + @window

    assert {:ok, ^open} = Remedy.event(open, @order, @payer, :check_no_response, deadline - 1)
    election = start_supervised!({Agent, fn -> open end})
    assert {:ok, expired} = Remedy.record(election, @order, @payer, :check_no_response, deadline)
    assert expired.choice == {:expired, 100, deadline}
    assert expired.outcome == :commerce_closeout_evidence_required
    refute expired.plan_fulfilled
    assert Remedy.settlement(expired.outcome, nil, []) == :no_established_obligation

    for pick <- [:keep, :request_refund] do
      assert {:ok, ^expired} = Remedy.event(open, @order, @payer, {:choose, pick}, deadline)

      assert {:error, :unavailable} =
               Remedy.record(election, @order, @payer, {:choose, pick}, deadline - 1)
    end

    assert {:ok, ^expired} =
             Remedy.record(election, @order, @payer, :check_no_response, deadline + 1)

    assert {:ok, ^expired} = notice(expired)
  end

  test "an on-time decision survives expiry and replay of the winning choice" do
    {:ok, open} = notice(Remedy.new())

    for pick <- [:keep, :request_refund] do
      event = {:choose, pick}
      {:ok, chosen} = Remedy.event(open, @order, @payer, event, 100 + @window - 1)

      assert {:ok, ^chosen} =
               Remedy.event(chosen, @order, @payer, :check_no_response, 100 + @window)

      assert {:ok, ^chosen} = Remedy.event(chosen, @order, @payer, event, 100 + @window + 1)
    end
  end

  test "foreign evidence and interrupted access cannot establish expiry" do
    {:ok, open} = notice(Remedy.new())
    election = start_supervised!({Agent, fn -> open end})
    deadline = 100 + @window

    assert {:error, :unavailable} =
             Remedy.record(election, :other_order, @payer, :check_no_response, deadline)

    assert {:error, :unavailable} =
             Remedy.record(election, @order, :fixture_recipient, {:choose, :keep}, deadline)

    {:ok, held} = Remedy.record(election, @order, @payer, :access_lost, 150)
    assert held.outcome == :review_required

    assert {:review, :access_lost} =
             Remedy.record(election, @order, @payer, :check_no_response, deadline)

    assert Agent.get(election, & &1) == held
  end

  test "concurrent choice and expiry observe one recorded outcome" do
    {:ok, open} = notice(Remedy.new())
    election = start_supervised!({Agent, fn -> open end})
    deadline = 100 + @window

    tasks =
      for {event, at} <- [{{:choose, :keep}, deadline - 1}, {:check_no_response, deadline}] do
        Task.async(fn ->
          receive do
            :record -> Remedy.record(election, @order, @payer, event, at)
          end
        end)
      end

    Enum.each(tasks, &send(&1.pid, :record))
    [choice_result, {:ok, final}] = Task.await_many(tasks)
    assert Agent.get(election, & &1) == final

    case final.choice do
      {:intent_only, :keep, _, 100, ^deadline} ->
        assert choice_result == {:ok, final}
        assert final.outcome == :retain_intent_pending_owner

      {:expired, 100, ^deadline} ->
        assert choice_result == {:error, :unavailable}
        assert final.outcome == :commerce_closeout_evidence_required
    end
  end

  test "other case extension and non-purchasers cannot alter the election" do
    {:ok, state} = notice(Remedy.new())

    assert {:error, :unavailable} =
             Remedy.event(
               state,
               @order,
               @payer,
               {:staff_extension, staff(:case_b, 50, 40, :fixture_lead_b)},
               200
             )

    for actor <- [:fixture_recipient, :fixture_lead_a] do
      assert {:error, :unavailable} = Remedy.event(state, @order, actor, {:choose, :keep}, 200)
    end

    assert {:ok, chosen} = Remedy.event(state, @order, @payer, {:choose, :request_refund}, 200)
    assert chosen.outcome == :refund_intent_pending_commerce
    refute chosen.plan_fulfilled
  end

  test "refund intent alone establishes no obligation" do
    {:ok, state} = notice(Remedy.new())
    {:ok, state} = Remedy.event(state, @order, @payer, {:choose, :request_refund}, 200)
    assert state.outcome == :refund_intent_pending_commerce
    assert Remedy.settlement(state.outcome, nil, []) == :no_established_obligation
  end

  test "even a matching receipt requires independent qualification and commitment" do
    for {qualification, commitment} <- [
          {nil, @commit_a},
          {@qualified_a, nil},
          {:case_a, @commit_a},
          {@qualified_a, @commit_b},
          {@qualified_a, {:commerce_commit_fixture, :obligation_b, @plan_a}}
        ] do
      assert Remedy.settlement(qualification, commitment, [@receipt_a]) ==
               :no_established_obligation
    end
  end

  test "only the exact receipt settles a committed original allocation, including on replay" do
    assert Remedy.settlement(@qualified_a, @commit_a, []) == {:owed, @plan_a}
    assert Remedy.settlement(@qualified_b, @commit_b, []) == {:owed, @plan_b}

    receipt_b = {:commerce_settled_fixture, :obligation_b, @plan_b}
    assert Remedy.settlement(@qualified_a, @commit_a, [receipt_b]) == {:owed, @plan_a}
    assert Remedy.settlement(@qualified_b, @commit_b, [@receipt_a]) == {:owed, @plan_b}

    assert Remedy.settlement(@qualified_a, @commit_a, [@receipt_a, @receipt_a]) ==
             {:settled, @plan_a}
  end
end
