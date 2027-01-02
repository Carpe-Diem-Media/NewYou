if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.StaffReviewClockProofTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.StaffReviewClockProof, as: Clock

    @day 86_400
    @paid {:fixture_commerce_paid, :case_a, 20}
    @intake {:fixture_onboarding_complete, :case_a, 30}

    defp opened do
      {:ok, review} = Clock.open(@paid, @intake)
      review
    end

    test "both matching source receipts are required; the later starts the staff target" do
      assert {:ok, %{started_at: 30, original_due: due, staff_due: due}} =
               Clock.open(@paid, @intake)

      assert due == 30 + 14 * @day

      assert {:ok, %{started_at: 50}} =
               Clock.open(
                 {:fixture_commerce_paid, :case_b, 50},
                 {:fixture_onboarding_complete, :case_b, 40}
               )

      for {paid, intake} <- [
            {nil, @intake},
            {@paid, nil},
            {{:fixture_commerce_pending, :case_a, 20}, @intake},
            {@paid, {:fixture_onboarding_complete, :case_b, 40}},
            {{:fixture_commerce_paid, :case_a, 1000}, @intake}
          ] do
        assert Clock.open(paid, intake) == {:error, :unavailable}
      end
    end

    test "only the designated lead for this case may extend with a recorded reason" do
      old = opened()
      due = old.staff_due + @day

      for {actor, reason} <- [
            {:fixture_admin, :fixture_capacity},
            {:fixture_lead_b, :fixture_capacity},
            {:fixture_dietitian, :fixture_capacity},
            {:fixture_lead_a, nil},
            {:fixture_lead_a, "private note"}
          ] do
        assert Clock.extend(old, actor, old.staff_due, due, reason) == {:error, :unavailable}
      end

      assert Clock.extend(old, :fixture_lead_a, old.staff_due, old.staff_due, :fixture_capacity) ==
               {:error, :unavailable}
    end

    test "later extensions keep the original and both audit entries; stale edit cannot overwrite" do
      original = opened()
      first = original.staff_due + @day
      later = first + 2 * @day

      assert {:ok, one} =
               Clock.extend(
                 original,
                 :fixture_lead_a,
                 original.staff_due,
                 first,
                 :fixture_capacity
               )

      assert Clock.extend(one, :fixture_lead_a, original.staff_due, later, :fixture_capacity) ==
               {:error, :unavailable}

      assert {:ok, two} = Clock.extend(one, :fixture_lead_a, first, later, :fixture_capacity)
      assert two.started_at == original.started_at
      assert two.original_due == original.original_due
      assert two.staff_due == later

      assert two.history == [
               {:fixture_lead_a, original.staff_due, first, :fixture_capacity},
               {:fixture_lead_a, first, later, :fixture_capacity}
             ]
    end

    test "staff review returns only staff data, whether customer choice is pending or active" do
      review = opened()

      for customer <- [:awaiting_actionable_notice, {:actionable_notice, 100, 100 + 14 * @day}] do
        envelope = %{staff: review, customer: customer}

        result =
          update_in(envelope.staff, fn staff ->
            {:ok, changed} =
              Clock.extend(
                staff,
                :fixture_lead_a,
                staff.staff_due,
                staff.staff_due + @day,
                :fixture_capacity
              )

            changed
          end)

        assert result.customer == customer
        assert result.staff.staff_due > envelope.staff.staff_due

        assert Map.keys(result.staff) |> Enum.sort() ==
                 [:case_ref, :history, :original_due, :staff_due, :started_at]
      end
    end
  end
end
