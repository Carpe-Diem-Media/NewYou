if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ProtocolImpactTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Fixture, OrderedRace, Protocol, WorkReceiptProof}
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

      assert {:ok, :fixture_match} = probe.(s.subject, s.credentials)
      assert {:ok, :current} = impact.(s.subject, s.credentials)

      extra = %{s.input | operation_id: Ecto.UUID.generate()}
      assert {:ok, _} = FP004Lab.write(s.subject, s.credentials, extra)
      assert {:error, :denied} = probe.(s.subject, s.credentials)
      replay = fn -> impact.(s.subject, s.credentials) end
      assert {:reply_lost, :reply_lost} = OrderedRace.lose_replies(Protocol.Scope, replay, replay)
      assert {:ok, {:stale, id}} = replay.()
      decision_id = d.id

      assert {:ok, [%{id: ^id}]} =
               Protocol.Impact
               |> Ash.Query.filter(decision_id == ^decision_id)
               |> Ash.read(authorize?: false)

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

      assert {:ok, :current} = current.(s.subject, s.credentials)
      assert {:ok, {:stale, ^old_id}} = impact.(s.subject, s.credentials)
      assert :ok = Protocol.advance_clock(scope, owner, expiry)
      assert {:ok, {:stale, new_id}} = current.(s.subject, s.credentials)
      refute old_id == new_id
      assert {:ok, {:stale, ^new_id}} = current.(s.subject, s.credentials)
      assert {:ok, history} = Protocol.history(scope, owner)
      assert MapSet.new(history) == MapSet.new([first, second])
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
  end
end
