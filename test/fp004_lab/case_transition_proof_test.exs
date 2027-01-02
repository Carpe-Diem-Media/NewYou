if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.CaseTransitionProofTest do
    use ExUnit.Case, async: true
    alias NewYou.FP004Lab.CaseTransitionProof, as: Proof

    test "a fictional receipt closes only bookkeeping, never either independent hold" do
      fixture = Proof.fixture()
      assert fixture.holds == [:fixture_hold_a, :fixture_hold_b]
      command = {:record_receipt, :fixture_case_a, 1, :fixture_op_a}
      scope = {:fixture_scope_a, :fixture_recorder, :current, 1}

      assert {:ok, recorded} = Proof.advance(fixture, scope, command)
      assert recorded.holds == fixture.holds
      assert recorded.status == :receipt_recorded
      assert recorded.revision == 2
      assert fixture.status == :awaiting_receipt
      assert {:ok, ^recorded} = Proof.advance(recorded, scope, command)

      assert {:error, :denied} =
               Proof.advance(
                 recorded,
                 scope,
                 {:record_receipt, :fixture_case_a, 1, :fixture_op_b}
               )

      for hold <- fixture.holds do
        assert {:error, :denied} =
                 Proof.advance(recorded, scope, {:remove_hold, :fixture_case_a, 2, hold})
      end

      assert {:error, :denied} =
               Proof.advance(recorded, scope, {:clear_case, :fixture_case_a, 2, :fixture_op_b})
    end

    test "the closed receipt never forwards unmodelled snapshot fields" do
      fixture = Proof.fixture()
      scope = {:fixture_scope_a, :fixture_recorder, :current, 1}
      command = {:record_receipt, :fixture_case_a, 1, :fixture_op_a}
      assert {:ok, recorded} = Proof.advance(fixture, scope, command)

      for state <- [fixture, recorded] do
        assert {:error, :denied} =
                 state
                 |> Map.put(:future_field, :synthetic_marker)
                 |> Proof.advance(scope, command)
      end
    end

    test "unsupported scope, expired or revoked fixture role, and stale provenance all deny" do
      fixture = Proof.fixture()
      command = {:record_receipt, :fixture_case_a, 1, :fixture_op_a}

      for rejected <- [
            {:fixture_scope_b, :fixture_recorder, :current, 1},
            {:fixture_scope_a, :fixture_observer, :current, 1},
            {:fixture_scope_a, :fixture_recorder, :revoked, 1},
            {:fixture_scope_a, :fixture_recorder, :expired, 1},
            {:fixture_scope_a, :fixture_recorder, :current, 2}
          ] do
        assert {:error, :denied} = Proof.advance(fixture, rejected, command)
      end

      scope = {:fixture_scope_a, :fixture_recorder, :current, 1}

      assert {:error, :denied} =
               Proof.advance(fixture, scope, {:record_receipt, :fixture_case_b, 1, :fixture_op_a})

      assert {:error, :denied} =
               Proof.advance(fixture, scope, {:record_receipt, :fixture_case_a, 2, :fixture_op_a})

      assert {:error, :denied} = Proof.advance(fixture, scope, {:reopen_case, :fixture_case_a})

      assert {:error, :denied} =
               Proof.advance(fixture, scope, {:record_without_receipt, :fixture_case_a})

      assert fixture == Proof.fixture()

      assert {:ok, recorded} = Proof.advance(fixture, scope, command)

      assert {:error, :denied} =
               Proof.advance(
                 recorded,
                 {:fixture_scope_a, :fixture_recorder, :revoked, 1},
                 command
               )
    end
  end
end
