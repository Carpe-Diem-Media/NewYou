if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.StaffCustomerClockCompositionTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.GiftChoiceProof, as: Gift
    alias NewYou.FP004Lab.StaffReviewClockProof, as: Staff

    @order {:fixture_order, :plan_component_one, :notice_v1}
    @payer :fixture_purchaser

    test "a lead's extension after actionable notice buys no extra time or authority over the gift" do
      {:ok, staff} =
        Staff.open(
          {:fixture_commerce_paid, :case_a, 20},
          {:fixture_onboarding_complete, :case_a, 30}
        )

      {:ok, {:open, 100, customer_due} = open} =
        Gift.observe(Gift.new(), @order, @payer, {:notice, :qualified_delivery, true}, 100)

      assert staff.original_due < customer_due
      new_staff_due = customer_due + 86_400

      assert {:ok, extended} =
               Staff.extend(
                 staff,
                 :fixture_lead_a,
                 staff.staff_due,
                 new_staff_due,
                 :fixture_capacity
               )

      assert extended.staff_due == new_staff_due
      assert [{:fixture_lead_a, old_due, ^new_staff_due, :fixture_capacity}] = extended.history
      assert old_due == staff.original_due
      assert {:ok, ^open} = Gift.observe(open, @order, @payer, {:staff_extension, extended}, 200)

      for actor <- [:fixture_lead_a, :fixture_recipient] do
        assert {:error, :unavailable} =
                 Gift.observe(open, @order, actor, {:choose, :request_refund}, customer_due - 1)
      end

      assert {:ok, {:intent_only, :request_refund, _, 100, ^customer_due}} =
               Gift.observe(open, @order, @payer, {:choose, :request_refund}, customer_due - 1)

      assert {:review, :deadline_boundary} =
               Gift.observe(open, @order, @payer, {:choose, :request_refund}, customer_due)

      assert extended.staff_due > customer_due
    end

    test "a real extension from the other fixture case cannot be joined to this order" do
      order_b = {:fixture_order_b, :plan_component_two, :notice_v1}

      {:ok, staff_b} =
        Staff.open(
          {:fixture_commerce_paid, :case_b, 50},
          {:fixture_onboarding_complete, :case_b, 40}
        )

      {:ok, extended_b} =
        Staff.extend(
          staff_b,
          :fixture_lead_b,
          staff_b.staff_due,
          staff_b.staff_due + 1,
          :fixture_capacity
        )

      assert {:ok, {^order_b, :case_b, _entry}} = Staff.extension_for(extended_b, order_b)
      assert {:error, :unavailable} = Staff.extension_for(extended_b, @order)

      {:ok, open} =
        Gift.observe(Gift.new(), @order, @payer, {:notice, :qualified_delivery, true}, 100)

      assert {:error, :unavailable} =
               Gift.observe(open, @order, @payer, {:staff_extension, extended_b}, 150)

      assert {:error, :unavailable} =
               Gift.observe(open, @order, @payer, :staff_deadline_extended, 150)
    end
  end
end
