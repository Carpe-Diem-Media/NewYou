if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.GiftChoiceProofTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.GiftChoiceProof, as: Choice

    @order {:fixture_order, :plan_component_one, :notice_v1}
    @purchaser :fixture_purchaser
    @window 14 * 24 * 60 * 60

    defp notice(state, at, actor \\ @purchaser, proof \\ :qualified_delivery, available \\ true) do
      Choice.observe(state, @order, actor, {:notice, proof, available}, at)
    end

    defp elect(state, decision, at, actor \\ @purchaser) do
      Choice.observe(state, @order, actor, {:choose, decision}, at)
    end

    test "deletion after either intent preserves the exact uncommitted choice for adjudication" do
      {:ok, open} = notice(Choice.new(), 100)

      for pick <- [:keep, :request_refund] do
        {:ok, intent} = elect(open, pick, 110)

        assert {:ok, {:intent_review, :account_deleted, ^intent} = held} =
                 Choice.observe(intent, @order, @purchaser, :account_deleted, 112)

        assert {:ok, ^held} = Choice.observe(held, @order, @purchaser, :account_deleted, 113)
        assert {:review, :account_deleted} = elect(held, pick, 115)

        assert {:ok, {:intent_review, :access_lost_and_account_deleted, ^intent} = both} =
                 Choice.observe(held, @order, @purchaser, :access_lost, 116)

        assert {:review, :access_lost_and_account_deleted} =
                 Choice.observe(both, @order, @purchaser, :check_no_response, 100 + @window)

        {:ok, lost} = Choice.observe(intent, @order, @purchaser, :access_lost, 111)
        assert {:ok, ^both} = Choice.observe(lost, @order, @purchaser, :account_deleted, 118)
      end
    end

    test "repeated or reordered access-loss and deletion leave both facts for review" do
      {:ok, open} = notice(Choice.new(), 100)

      for {first, second} <- [access_lost: :account_deleted, account_deleted: :access_lost] do
        {:ok, held} = Choice.observe(open, @order, @purchaser, first, 105)
        assert {:ok, ^held} = Choice.observe(held, @order, @purchaser, first, 106)
        assert {:ok, both} = Choice.observe(held, @order, @purchaser, second, 107)
        assert both == {:needs_review, :access_lost_and_account_deleted, 100, 100 + @window}
        assert {:ok, ^both} = Choice.observe(both, @order, @purchaser, first, 108)
        assert {:review, :access_lost_and_account_deleted} = elect(both, :keep, 109)
      end
    end

    test "an exact, usable notice starts one customer window, not the staff timer" do
      for proof <- [:qualified_delivery, :authenticated_acknowledgement] do
        {:ok, open} = notice(Choice.new(), 100, @purchaser, proof)
        assert open == {:open, 100, 100 + @window}
        assert {:ok, ^open} = notice(open, 200)

        for event <- [:reminder, :recipient_used_gift] do
          assert {:ok, ^open} = Choice.observe(open, @order, @purchaser, event, 150)
        end
      end
    end

    test "receipt, actor, order, version and access matter; incomplete evidence cannot start time" do
      s = Choice.new()

      for proof <- [:queued, :provider_accepted, :view, :bounced, :unknown, :reminder] do
        assert {:ok, ^s} = notice(s, 90, @purchaser, proof)
      end

      assert {:ok, ^s} = notice(s, 90, @purchaser, :qualified_delivery, false)
      assert {:error, :unavailable} = notice(s, 90, :fixture_recipient)

      for binding <- [
            {:fixture_order, :plan_component_two, :notice_v1},
            {:fixture_order, :plan_component_one, :old_notice}
          ] do
        assert {:error, :unavailable} =
                 Choice.observe(s, binding, @purchaser, {:notice, :qualified_delivery, true}, 90)
      end

      assert s == :not_started
    end

    test "only the payer's explicit choice records an intent, not a refund or right change" do
      {:ok, open} = notice(Choice.new(), 200)

      for {pick, other} <- [{:keep, :request_refund}, {:request_refund, :keep}] do
        for actor <- [:fixture_recipient, :unrelated_actor] do
          assert {:error, :unavailable} = elect(open, pick, 201, actor)
        end

        assert {:ok, closed} = elect(open, pick, 201)
        assert closed == {:intent_only, pick, 201, 200, 200 + @window}
        assert {:review, :timing_uncertain} = elect(closed, pick, 199)
        assert {:ok, ^closed} = elect(closed, pick, 210)
        assert {:error, :already_decided} = elect(closed, other, 210)
      end
    end

    test "exact expiry, blocked access and deletion require review, not automatic disposition" do
      {:ok, open} = notice(Choice.new(), 300)
      assert {:ok, _} = elect(open, :keep, 300 + @window - 1)

      for t <- [300 + @window, 301 + @window] do
        assert {:review, :deadline_boundary} = elect(open, :keep, t)
      end

      for event <- [:access_lost, :account_deleted] do
        {:ok, held} = Choice.observe(open, @order, @purchaser, event, 301)
        assert held == {:needs_review, event, 300, 300 + @window}
        assert {:review, ^event} = elect(held, :request_refund, 305)
        assert {:ok, ^held} = notice(held, 310)
      end
    end

    test "an ordinary unanswered deadline is not the same as a blocked chooser or settlement" do
      {:ok, open} = notice(Choice.new(), 100)
      assert {:ok, ^open} = Choice.observe(open, @order, @purchaser, :check_no_response, 101)

      assert {:review, :commerce_closeout_evidence_required} =
               Choice.observe(open, @order, @purchaser, :check_no_response, 100 + @window)

      {:ok, unresolved} = Choice.observe(open, @order, @purchaser, :access_lost, 105)

      assert {:review, :access_lost} =
               Choice.observe(unresolved, @order, @purchaser, :check_no_response, 100 + @window)
    end

    test "out-of-order evidence and premature or malformed elections cannot silently resolve" do
      assert {:review, :before_notice} = elect(Choice.new(), :keep, 1)
      {:ok, open} = notice(Choice.new(), 300)
      assert {:review, :timing_uncertain} = elect(open, :keep, 299)
      assert {:review, :timing_uncertain} = notice(open, 299)
      assert {:error, :unavailable} = elect(open, :approve_refund, 301)
      assert {:error, :unavailable} = notice(open, -1)
    end
  end
end
