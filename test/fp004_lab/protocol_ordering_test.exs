if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ProtocolOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, OrderedRace, Protocol}

    require Ash.Query

    @scope :scope_orders
    @owner :owner_orders

    setup_all do
      :ok = FP004Lab.Fixture.migrate()
      Protocol.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      :ok
    end

    # This one committed scope has a terminal lifecycle and is separate from
    # the two rollback-only fixtures. It never stores a subject or an input ID.
    test "one committed fixture orders evaluation, simulated use, replacement and withdrawal" do
      assert :ok = Protocol.setup(@scope, @owner)
      expiry = DateTime.add(DateTime.utc_now(), 1, :day)
      assert {:error, _} = Protocol.activate(@scope, @owner, 1)

      assert {:ok, {:error, _}} =
               race(fn -> Protocol.approve(@scope, @owner, 1, expiry) end, fn ->
                 Protocol.approve(@scope, @owner, 1, expiry)
               end)

      assert :ok = Protocol.activate(@scope, @owner, 1)

      assert {:error, _} =
               Ash.transact(Protocol.Scope, fn ->
                 assert {:ok, _} = evaluate(1)
                 {:error, :fixture_rollback}
               end)

      assert {:ok, []} = Protocol.history(@scope, @owner)

      assert {:reply_lost, :reply_lost} =
               OrderedRace.lose_replies(Protocol.Scope, fn -> evaluate(1) end, fn ->
                 evaluate(1)
               end)

      assert {:ok, [first]} = Protocol.history(@scope, @owner)
      assert {:ok, replay} = evaluate(1)
      assert replay.id == first.id

      check_health_orders(first)
      check_protocol_orders(first, expiry)
      reconcile_after_lost_replies()
    end

    test "replacement first denies the previous probe, and a completed match can precede withdrawal" do
      scope = :scope_reverse
      owner = :owner_reverse
      c = FP004Lab.Fixture.subject()
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert :ok = Protocol.setup(scope, owner)
      expiry = DateTime.add(DateTime.utc_now(), 1, :day)
      for v <- [1, 2], do: assert(:ok = Protocol.approve(scope, owner, v, expiry))
      assert :ok = Protocol.activate(scope, owner, 1)

      prepare = fn version ->
        assert {:ok, d} = Protocol.evaluate(scope, owner, version, :a, :not_requested)

        assert {:ok, check} =
                 Protocol.prepare_fixture(c.subject, c.credentials, scope, owner, version, d.id)

        fn -> check.(c.subject, c.credentials) end
      end

      # Both workers observed no current decision. The waiting case has never
      # been evaluated, so deduplicating previously seen cases is insufficient.
      assert {{:ok, winner}, {:error, _}} =
               race(
                 fn -> Protocol.evaluate(scope, owner, 1, :a, :not_requested) end,
                 fn -> Protocol.evaluate(scope, owner, 1, :b, :not_requested) end
               )

      assert {:ok, [only]} = Protocol.history(scope, owner)
      assert only.id == winner.id

      first = prepare.(1)
      assert {:ok, {:error, _}} = race(fn -> Protocol.activate(scope, owner, 2) end, first)
      second = prepare.(2)

      assert {{:ok, :fixture_match}, :ok} =
               race(second, fn -> Protocol.withdraw(scope, owner, 2) end)

      assert {:error, _} = second.()
      assert {:ok, [_, _]} = Protocol.history(scope, owner)
      restart_pending_materializer()
    end

    defp reconcile_after_lost_replies do
      assert {:ok, %{state: :pending, id: id}} = Protocol.Audit.obligation(@scope, 2)
      reconcile = fn -> Protocol.Audit.reconcile(@scope, 2) end

      assert {:error, _} =
               Ash.transact(Protocol.Obligation, fn ->
                 assert {:ok, _} = reconcile.()
                 {:error, :fixture_rollback}
               end)

      assert {:ok, %{state: :pending, id: ^id}} = Protocol.Audit.obligation(@scope, 2)
      assert [] = evidence(id)

      assert {:reply_lost, :reply_lost} =
               OrderedRace.lose_replies(Protocol.Obligation, reconcile, reconcile)

      assert [%{id: row, event: :withdrawn}] = evidence(id)
      assert {:ok, %{state: :fulfilled, id: ^id}} = Protocol.Audit.obligation(@scope, 2)
      assert {:ok, %{id: ^row}} = reconcile.()
      assert {:error, :denied} = evaluate(2)
    end

    defp restart_pending_materializer do
      assert {:ok, %{state: :pending, id: id}} = Protocol.Audit.obligation(:scope_reverse, 2)
      assert [] = evidence(id)
      # The child knows only the fixed scope. It must discover the committed
      # obligation from PostgreSQL without being passed any worker state.
      {output, status} =
        System.cmd(
          "mise",
          [
            "exec",
            "--",
            "mix",
            "run",
            "--no-compile",
            "-e",
            "NewYou.FP004Lab.Restart.check_protocol()"
          ],
          env: [{"ERL_FLAGS", "+S 2:2"}],
          stderr_to_stdout: true
        )

      assert status == 0
      assert String.contains?(output, "FP004_WITHDRAWAL_RESTART_OK")
      assert {:ok, %{state: :fulfilled, id: ^id}} = Protocol.Audit.obligation(:scope_reverse, 2)
      assert [%{id: row, event: :withdrawn}] = evidence(id)
      assert {:ok, %{id: ^row}} = Protocol.Audit.reconcile(:scope_reverse, 2)
      assert {:ok, [_, _]} = Protocol.history(:scope_reverse, :owner_reverse)
    end

    defp evidence(id) do
      Protocol.Evidence
      |> Ash.Query.filter(obligation_id == ^id)
      |> Ash.read!(authorize?: false)
    end

    defp check_health_orders(first) do
      for change <- [:revision, :withdrawal, :deletion, :disposition],
          change_first <- [true, false] do
        c = FP004Lab.Fixture.subject()
        assert {:ok, event} = FP004Lab.write(c.subject, c.credentials, c.input)
        assert {:ok, use_fixture} = prepare(c, first)
        other = FP004Lab.Fixture.subject()
        assert {:error, _} = use_fixture.(other.subject, other.credentials)
        effect = fn -> use_fixture.(c.subject, c.credentials) end
        update = fn -> change(c, event, change) end

        if change_first do
          assert {:changed, {:error, _}} = OrderedRace.run(Authority, update, effect)
        else
          assert {{:ok, :fixture_match}, :changed} = OrderedRace.run(Authority, effect, update)
        end

        assert {:error, _} = effect.()
      end
    end

    defp change(c, event, :revision) do
      # Same value and same abstract label. A new version still changes the basis.
      edit =
        Map.merge(c.input, %{
          operation_id: Ecto.UUID.generate(),
          kind: :correction,
          parent_id: event.id
        })

      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, edit)
      :changed
    end

    defp change(c, _, :withdrawal) do
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      :changed
    end

    defp change(c, _, :deletion) do
      assert {:ok, _} = FP004Lab.request_deletion(c.subject, c.owner, Ecto.UUID.generate(), true)
      :changed
    end

    defp change(c, event, :disposition) do
      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, event.id, :remove, :fixture_basis, nil, 0)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, event.id, 1)
      :changed
    end

    defp check_protocol_orders(first, expiry) do
      c = FP004Lab.Fixture.subject()
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert {:ok, check} = prepare(c, first)
      use_first = fn -> check.(c.subject, c.credentials) end
      assert :ok = Protocol.approve(@scope, @owner, 2, expiry)

      assert {{:ok, :fixture_match}, :ok} =
               race(use_first, fn -> Protocol.activate(@scope, @owner, 2) end)

      assert {:error, _} = use_first.()
      assert {:error, _} = evaluate(1)
      assert {:ok, second} = evaluate(2)
      assert first.id != second.id
      assert {:ok, check2} = prepare(c, second)

      assert {:ok, {:error, _}} =
               race(fn -> Protocol.withdraw(@scope, @owner, 2) end, fn ->
                 check2.(c.subject, c.credentials)
               end)

      assert {:error, _} = Protocol.activate(@scope, @owner, 2)
      assert {:ok, history} = Protocol.history(@scope, @owner)
      assert Enum.sort(Enum.map(history, &{&1.version, &1.id})) == [{1, first.id}, {2, second.id}]
    end

    defp race(first, second), do: OrderedRace.run(Protocol.Scope, first, second)
    defp evaluate(v), do: Protocol.evaluate(@scope, @owner, v, :a, :not_requested)

    defp prepare(c, d),
      do: Protocol.prepare_fixture(c.subject, c.credentials, @scope, @owner, d.version, d.id)
  end
end
