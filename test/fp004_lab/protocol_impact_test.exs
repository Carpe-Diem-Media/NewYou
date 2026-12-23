if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ProtocolImpactTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    alias NewYou.FP004Lab.{
      CaseTransitionProof,
      ContinuingHandoffProof,
      Fixture,
      OrderedRace,
      Protocol,
      WorkReceiptProof
    }

    alias NewYou.FP004Lab.PlanRequestWitness, as: Request
    require Ash.Query

    setup_all do
      :ok = Fixture.migrate()
      Protocol.Fixture.migrate()
    end

    setup %{test: name} do
      :ok = Sandbox.checkout(Repo, sandbox: false)

      {scope, owner} =
        if name ==
             :"test material fixture change fences the old observation and produces one local intent",
           do: {:scope_impact, :owner_impact},
           else: {:scope_impact_protocol, :owner_impact_protocol}

      :ok = Protocol.setup(scope, owner)
      expiry = DateTime.add(DateTime.utc_now(), 3_600)
      :ok = Protocol.approve(scope, owner, 1, expiry)
      :ok = Protocol.activate(scope, owner, 1)
      {:ok, decision} = Protocol.evaluate(scope, owner, 1, :a, :not_requested)
      sample = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(sample.subject, sample.credentials, sample.input)
      %{sample: sample, decision: decision, expiry: expiry, scope: scope, owner: owner}
    end

    test "material fixture change fences the old observation and produces one local intent", %{
      sample: s,
      decision: d,
      scope: scope,
      owner: owner
    } do
      assert {:ok, probe} =
               Protocol.prepare_fixture(s.subject, s.credentials, scope, owner, 1, d.id)

      assert {:ok, impact} =
               Protocol.prepare_impact_fixture(s.subject, s.credentials, scope, owner, 1, d.id)

      assert {:ok, witness} =
               ContinuingHandoffProof.prepare(s.subject, s.credentials, scope, owner, 1, d.id)

      assert {:ok, :fixture_match} = witness.(s.subject, s.credentials)
      assert {:ok, :fixture_match} = probe.(s.subject, s.credentials)
      assert {:ok, :current} = impact.(s.subject, s.credentials)

      extra = %{s.input | operation_id: Ecto.UUID.generate()}
      assert {:ok, added} = FP004Lab.write(s.subject, s.credentials, extra)
      assert {:error, :denied} = probe.(s.subject, s.credentials)
      replay = fn -> impact.(s.subject, s.credentials) end
      assert {:reply_lost, :reply_lost} = OrderedRace.lose_replies(Protocol.Scope, replay, replay)
      assert {:ok, {:stale, id}} = replay.()
      # Erasing the extra fixture restores the previous visible IDs but does not
      # undo the observed change, even for a probe not called in the interim.
      assert {:ok, 1} =
               FP004Lab.set_policy(s.subject, s.owner, added.id, :remove, :fixture_basis, nil, 0)

      assert :ok = FP004Lab.dispose(s.subject, s.owner, added.id, 1)
      assert {:error, :denied} = probe.(s.subject, s.credentials)
      assert {:ok, {:stale, ^id}} = replay.()

      assert {:ok, fresh} =
               Protocol.prepare_impact_fixture(s.subject, s.credentials, scope, owner, 1, d.id)

      assert {:ok, :current} = fresh.(s.subject, s.credentials)
      decision_id = d.id

      assert {:ok, [%{id: ^id}]} =
               Protocol.Impact
               |> Ash.Query.filter(decision_id == ^decision_id)
               |> Ash.read(authorize?: false)

      assert {:error, :denied} = witness.(s.subject, s.credentials)

      # A lost or unavailable observer cannot complete work or consume the source.
      pin = {decision_id, id}
      assert WorkReceiptProof.observe(pin, {:error, :fixture_offline}) == {:error, :unavailable}

      for _restart <- 1..2 do
        result =
          Task.async(fn ->
            :ok = Sandbox.checkout(Repo, sandbox: false)

            # Independent test oracle, not a new staff read interface.
            source =
              Protocol.Impact
              |> Ash.Query.filter(id == ^id and decision_id == ^decision_id)
              |> Ash.Query.select([:id, :decision_id])
              |> Ash.read_one(authorize?: false)

            WorkReceiptProof.observe(pin, source)
          end)
          |> Task.await()

        assert result == {:ok, :fixture_receipt_present}
      end

      observe_in_fresh_beam(decision_id, id)

      assert {:ok, [%{id: ^id}]} =
               Protocol.Impact
               |> Ash.Query.filter(decision_id == ^decision_id)
               |> Ash.read(authorize?: false)

      assert {:ok, {:stale, ^id}} = replay.()

      assert {:ok, []} = Ash.read(Protocol.Impact, authorize?: true)

      refute Enum.any?(
               Ash.Resource.Info.actions(Protocol.Impact),
               &(&1.type in [:update, :destroy])
             )

      assert {:ok, [^d]} = Protocol.history(scope, owner)

      other = Fixture.subject()
      assert {:error, :denied} = impact.(other.subject, other.credentials)

      assert {:error, :denied} =
               impact.(s.subject, %{s.credentials | session: other.credentials.session})

      assert_continuing_handoff(scope, owner, d.id, other)
    end

    # A separate synthetic subject and revocation wave leave the predecessor's
    # two-worker first-write test intact. Neither a case receipt nor history is a grant.
    defp assert_continuing_handoff(scope, owner, id, s) do
      assert {:ok, _} = FP004Lab.write(s.subject, s.credentials, s.input)

      assert {:error, :denied} =
               ContinuingHandoffProof.prepare(
                 s.subject,
                 s.credentials,
                 scope,
                 :wrong_owner,
                 1,
                 id
               )

      assert {:error, :denied} =
               ContinuingHandoffProof.prepare(
                 s.subject,
                 s.credentials,
                 scope,
                 owner,
                 1,
                 Ecto.UUID.generate()
               )

      assert {:ok, witness} =
               ContinuingHandoffProof.prepare(s.subject, s.credentials, scope, owner, 1, id)

      assert {:ok, :fixture_match} = witness.(s.subject, s.credentials)
      bookkeeping = CaseTransitionProof.fixture()

      assert {:ok, receipt} =
               CaseTransitionProof.advance(
                 bookkeeping,
                 {:fixture_scope_a, :fixture_recorder, :current, 1},
                 {:record_receipt, :fixture_case_a, 1, :fixture_op_a}
               )

      assert receipt.holds == bookkeeping.holds
      assert {:error, :denied} = witness.(s.subject, receipt)

      withdrawn = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(withdrawn.subject, withdrawn.credentials, withdrawn.input)
      assert {:error, :denied} = witness.(withdrawn.subject, withdrawn.credentials)
      assert {:error, :denied} = witness.(s.subject, withdrawn.credentials)

      assert {:ok, source_witness} =
               ContinuingHandoffProof.prepare(
                 withdrawn.subject,
                 withdrawn.credentials,
                 scope,
                 owner,
                 1,
                 id
               )

      assert {:ok, :fixture_match} = source_witness.(withdrawn.subject, withdrawn.credentials)

      assert :ok =
               FP004Lab.withdraw(
                 withdrawn.subject,
                 withdrawn.owner,
                 withdrawn.credentials.purpose
               )

      assert {:error, :denied} = source_witness.(withdrawn.subject, withdrawn.credentials)

      row_ids = fn ->
        {:ok, rows} =
          Protocol.Impact |> Ash.Query.filter(decision_id == ^id) |> Ash.read(authorize?: false)

        MapSet.new(rows, & &1.id)
      end

      # Only the first subject's old wave is present; denied actors generate nothing.
      before_ids = row_ids.()
      assert MapSet.size(before_ids) == 1
      assert {:ok, :fixture_match} = witness.(s.subject, s.credentials)
      assert :ok = Protocol.withdraw(scope, owner, 1)
      assert {:error, :denied} = witness.(s.subject, s.credentials)
      after_ids = row_ids.()
      assert MapSet.subset?(before_ids, after_ids)
      assert MapSet.size(after_ids) == 2
      assert {:error, :denied} = witness.(s.subject, s.credentials)
      assert after_ids == row_ids.()

      assert {:error, :denied} =
               ContinuingHandoffProof.prepare(s.subject, s.credentials, scope, owner, 1, id)
    end

    test "replacement protocol leaves history unchanged and old handoff stays exact", %{
      sample: s,
      decision: first,
      expiry: expiry,
      scope: scope,
      owner: owner
    } do
      assert {:ok, impact} =
               Protocol.prepare_impact_fixture(
                 s.subject,
                 s.credentials,
                 scope,
                 owner,
                 1,
                 first.id
               )

      assert {:ok, original_handoff} =
               ContinuingHandoffProof.prepare(s.subject, s.credentials, scope, owner, 1, first.id)

      assert {:ok, :fixture_match} = original_handoff.(s.subject, s.credentials)
      assert_last_family_loss(scope, owner, first.id)
      terminal = close_original_request(s, original_handoff)
      assert :ok = Protocol.approve(scope, owner, 2, expiry)
      assert :ok = Protocol.activate(scope, owner, 2)
      assert {:ok, second} = Protocol.evaluate(scope, owner, 2, :a, :not_requested)

      assert {:error, :denied} =
               Protocol.prepare_impact_fixture(
                 s.subject,
                 s.credentials,
                 scope,
                 owner,
                 1,
                 first.id
               )

      assert {:ok, {:stale, old_id}} = impact.(s.subject, s.credentials)

      assert {:ok, current} =
               Protocol.prepare_impact_fixture(
                 s.subject,
                 s.credentials,
                 scope,
                 owner,
                 2,
                 second.id
               )

      assert {:ok, replacement_handoff} =
               ContinuingHandoffProof.prepare(
                 s.subject,
                 s.credentials,
                 scope,
                 owner,
                 2,
                 second.id
               )

      assert {:ok, :fixture_match} = replacement_handoff.(s.subject, s.credentials)
      assert_terminal_and_fresh_request(s, terminal, original_handoff, replacement_handoff)
      assert {:error, :denied} = original_handoff.(s.subject, s.credentials)
      assert {:ok, :current} = current.(s.subject, s.credentials)
      assert {:ok, {:stale, ^old_id}} = impact.(s.subject, s.credentials)
      assert :ok = Protocol.advance_clock(scope, owner, expiry)
      assert {:ok, {:stale, new_id}} = current.(s.subject, s.credentials)
      refute old_id == new_id
      assert {:ok, {:stale, ^new_id}} = current.(s.subject, s.credentials)
      assert {:error, :denied} = replacement_handoff.(s.subject, s.credentials)
      assert {:error, :denied} = original_handoff.(s.subject, s.credentials)
      assert {:ok, history} = Protocol.history(scope, owner)
      assert MapSet.new(history) == MapSet.new([first, second])
    end

    defp assert_last_family_loss(scope, owner, decision_id) do
      impacts = Protocol.Impact |> Ash.Query.filter(decision_id == ^decision_id)

      for control <- [:revoked, :authorized] do
        s = Fixture.subject()
        assert {:ok, root} = FP004Lab.write(s.subject, s.credentials, s.input)

        prepare = fn ->
          Protocol.prepare_impact_fixture(s.subject, s.credentials, scope, owner, 1, decision_id)
        end

        assert {:ok, observe} = prepare.()
        assert {:ok, :current} = observe.(s.subject, s.credentials)

        assert {:ok, 1} =
                 FP004Lab.set_policy(s.subject, s.owner, root.id, :remove, :fixture_basis, nil, 0)

        assert :ok = FP004Lab.dispose(s.subject, s.owner, root.id, 1)
        assert {:ok, []} = FP004Lab.history(s.subject, s.credentials)
        assert {:error, :denied} = prepare.()

        case control do
          :revoked ->
            assert :ok = FP004Lab.withdraw(s.subject, s.owner, s.credentials.purpose)
            assert {:error, :denied} = observe.(s.subject, s.credentials)
            assert {:ok, []} = Ash.read(impacts, authorize?: false)

          :authorized ->
            assert {:ok, {:stale, id}} = observe.(s.subject, s.credentials)
            assert {:ok, {:stale, ^id}} = observe.(s.subject, s.credentials)
            assert {:ok, [%{id: ^id}]} = Ash.read(impacts, authorize?: false)
        end
      end
    end

    defp observe_in_fresh_beam(decision_id, id) do
      port =
        Port.open({:spawn_executable, System.find_executable("mise")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [
            "exec",
            "--",
            "mix",
            "run",
            "--no-compile",
            "-e",
            "NewYou.FP004Lab.Restart.observe_work_receipt()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      # Only opaque IDs from the owned disposable fixture cross the private pipe.
      true = Port.command(port, Jason.encode!([decision_id, id]) <> "\n")
      assert_receive {^port, {:exit_status, 0}}, 30_000
    end

    defp close_original_request(s, current) do
      ref = {:fixture_plans_reference, s.subject, :fixture_original_request}
      {:ok, pending} = Request.admit(Request.new(s.subject), ref)
      assert {:ok, seen} = Request.observe(pending, ref, :handoff, current, s.credentials)
      assert {:ok, terminal} = Request.close(seen, ref)
      terminal
    end

    defp assert_terminal_and_fresh_request(s, terminal, prior, renewed) do
      original = :fixture_original_request
      fresh = :fixture_separate_request
      original_ref = {:fixture_plans_reference, s.subject, original}
      fresh_ref = {:fixture_plans_reference, s.subject, fresh}

      for event <- [:handoff, :late_completion] do
        assert {:blocked, :terminal, ^terminal} =
                 Request.observe(terminal, original_ref, event, renewed, s.credentials)
      end

      assert {:error, :unavailable} = Request.admit(terminal, original_ref)

      assert {:error, :unavailable} =
               Request.observe(terminal, fresh_ref, :handoff, renewed, s.credentials)

      assert {:error, :unavailable} =
               Request.admit(terminal, {:fixture_plans_reference, :unrelated, fresh})

      assert {:ok, admitted} = Request.admit(terminal, fresh_ref)

      assert {:error, :unavailable} =
               Request.observe(admitted, fresh_ref, :handoff, prior, s.credentials)

      assert {:ok, observed} =
               Request.observe(admitted, fresh_ref, :handoff, renewed, s.credentials)

      assert observed.refs == %{original => :terminal, fresh => :handoff_observed}

      assert {:blocked, :terminal, ^observed} =
               Request.observe(observed, original_ref, :late_completion, renewed, s.credentials)
    end
  end
end
