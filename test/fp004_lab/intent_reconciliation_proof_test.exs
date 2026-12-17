if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntentReconciliationProofTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.{AckBinding, IntentReconciliationProof}

    @first {:fixture_origin, :action_one, :fixture_role}
    @later {:fixture_origin, :action_two, :fixture_role}
    @original {:subject_one, :destination_one, :locale_one, :version_one, :purpose_one}
    @replacement {:subject_one, :destination_two, :locale_two, :version_two, :purpose_two}

    test "an exact replay records only one obligation for the source action" do
      assert {:ok, %{@first => @original} = ledger} =
               IntentReconciliationProof.record(%{}, @first, @original)

      assert ledger == %{@first => @original}
      assert {:ok, ^ledger} = IntentReconciliationProof.record(ledger, @first, @original)
    end

    test "a changed binding or unknown source cannot overwrite or establish an obligation" do
      {:ok, ledger} = IntentReconciliationProof.record(%{}, @first, @original)

      for binding <- [
            @replacement,
            {:unlisted_subject, :destination_one, :locale_one, :version_one, :purpose_one},
            nil
          ] do
        assert IntentReconciliationProof.record(ledger, @first, binding) ==
                 {:error, :unavailable}
      end

      unknown = {:unlisted, :action_one, :fixture_role}

      assert IntentReconciliationProof.record(ledger, unknown, @original) ==
               {:error, :unavailable}

      assert IntentReconciliationProof.record(%{}, @first, @replacement) ==
               {:error, :unavailable}

      assert {:ok, ^ledger} = IntentReconciliationProof.record(ledger, @first, @original)
    end

    test "a distinct later source action keeps both obligations bound to their own evidence" do
      {:ok, ledger} = IntentReconciliationProof.record(%{}, @first, @original)

      assert {:ok, %{@first => @original, @later => @replacement} = both} =
               IntentReconciliationProof.record(ledger, @later, @replacement)

      assert both == %{@first => @original, @later => @replacement}
      assert {:ok, ^both} = IntentReconciliationProof.record(both, @first, @original)
      assert {:ok, ^both} = IntentReconciliationProof.record(both, @later, @replacement)

      assert IntentReconciliationProof.observe(both, @later, {:fixture_scope, @first, @original}) ==
               {:unresolved, :fixture_scope_unavailable}
    end

    test "two actions with identical contact and content still require distinct source observations" do
      twin = {:fixture_origin, :action_three, :fixture_role}
      {:ok, first} = IntentReconciliationProof.record(%{}, @first, @original)
      {:ok, both} = IntentReconciliationProof.record(first, twin, @original)

      assert IntentReconciliationProof.observe(both, twin, {:fixture_scope, @first, @original}) ==
               {:unresolved, :fixture_scope_unavailable}

      assert IntentReconciliationProof.observe(both, twin, {:fixture_scope, @original}) ==
               {:unresolved, :fixture_scope_unavailable}

      assert IntentReconciliationProof.observe(both, twin, {:fixture_scope, twin, @original}) ==
               {:unresolved, :fixture_scope_matches}
    end

    test "the same origin requires an exact destination, locale, content version and purpose" do
      {:ok, ledger} = IntentReconciliationProof.record(%{}, @first, @original)

      for {position, changed} <- [
            {1, :destination_two},
            {2, :locale_two},
            {3, :version_two},
            {4, :purpose_two}
          ] do
        one_difference = put_elem(@original, position, changed)
        observation = {:fixture_scope, @first, one_difference}

        assert IntentReconciliationProof.observe(ledger, @first, observation) ==
                 {:unresolved, :fixture_scope_unavailable}
      end

      assert IntentReconciliationProof.observe(
               ledger,
               @first,
               {:fixture_scope, @first, @original}
             ) ==
               {:unresolved, :fixture_scope_matches}
    end

    test "a missing, stale or withdrawn scope keeps the recorded obligation unresolved" do
      {:ok, ledger} = IntentReconciliationProof.record(%{}, @first, @original)

      assert IntentReconciliationProof.observe(
               ledger,
               @first,
               {:fixture_scope, @first, @original}
             ) ==
               {:unresolved, :fixture_scope_matches}

      for observation <- [
            nil,
            :fixture_scope_withdrawn,
            {:stale, :prior_fixture_receipt},
            {:fixture_scope, @later, @replacement}
          ] do
        assert IntentReconciliationProof.observe(ledger, @first, observation) ==
                 {:unresolved, :fixture_scope_unavailable}
      end

      assert IntentReconciliationProof.observe(%{}, @first, {:fixture_scope, @first, @original}) ==
               {:error, :unavailable}

      assert {:ok, ^ledger} = IntentReconciliationProof.record(ledger, @first, @original)
    end

    test "even a recorded inert acknowledgement is not a current scope observation" do
      {:ok, ledger} = IntentReconciliationProof.record(%{}, @first, @original)
      binding = AckBinding.new().current
      {:ok, shown} = AckBinding.record_display(AckBinding.new(), binding)
      {:ok, acknowledged} = AckBinding.acknowledge(shown, binding)

      assert IntentReconciliationProof.observe(ledger, @first, acknowledged) ==
               {:unresolved, :fixture_scope_unavailable}

      assert acknowledged.hold
      assert {:ok, ^ledger} = IntentReconciliationProof.record(ledger, @first, @original)
    end
  end
end
