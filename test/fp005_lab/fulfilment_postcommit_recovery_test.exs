if System.get_env("FP005_WORKSPACE") == "1" and System.get_env("FP005_CASE") == "fulfilment" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.FulfilmentPostcommitRecoveryTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias FP005Lab.{Demo, Workspace, WorkspaceStore}
    alias NewYou.Entitlements.LabFulfilment

    setup_all do
      Demo.migrate()
    end

    @tag timeout: :infinity
    test "lost generation reply recovers the original committed result without another consequence" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        assert {:ok, 1} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        # The expected request, decision and basis come from the ready workspace, not the reader.
        assert {:ok, origin} =
                 WorkspaceStore.run(ctx, :read, fn %{status: :ready} = ready, _ ->
                   {:ok, Map.take(ready, [:request, :decision, :basis, :purchase_id])}
                 end)

        assert origin.purchase_id == ctx.purchase_id

        assert is_binary(origin.request) and is_binary(origin.decision) and
                 is_binary(origin.basis)

        # Discard the command result only AFTER the worker returns from the DB transaction.
        # The caller gets no version, plan or receipt from that worker.
        assert :reply_dropped =
                 in_fresh_process(fn ->
                   {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
                   :reply_dropped
                 end)

        assert {:ok, before_read} = read_committed(ctx)
        assert before_read.request_id == origin.request
        assert before_read.decision_id == origin.decision
        assert before_read.basis == origin.basis
        assert before_read.right_id == ctx.health.right
        assert before_read.grant_id == ctx.grant
        assert is_binary(before_read.receipt_id) and is_binary(before_read.plan)
        assert not is_nil(before_read.consumed_at)

        # Participant recovery is a separate read, not an owner-data projection.
        expected = Map.take(before_read, [:request_id, :receipt_id, :plan])

        assert {:ok, ^expected} =
                 in_fresh_process(fn -> Workspace.recover(ctx, origin.request) end)

        assert {:ok, ^expected} =
                 in_fresh_process(fn -> Workspace.recover(ctx, origin.request) end)

        # Same existing row after both reads. right_id is the table primary key;
        # request_id, receipt_id and grant_id also have unique indexes.
        assert {:ok, ^before_read} = read_committed(ctx)
      end)
    end

    defp read_committed(ctx) do
      WorkspaceStore.run(ctx, :read, fn state, _ ->
        with {:ok, %LabFulfilment{} = row} <- LabFulfilment.resolve(ctx) do
          assert state.entitlement == {:consumed, row.receipt_id}
          assert state.history == [row.plan]

          {:ok,
           Map.take(row, [
             :right_id,
             :grant_id,
             :request_id,
             :decision_id,
             :basis,
             :receipt_id,
             :plan,
             :consumed_at
           ])}
        end
      end)
    end

    defp in_fresh_process(fun) do
      Task.async(fn -> Sandbox.unboxed_run(NewYou.Repo, fun) end) |> Task.await(60_000)
    end
  end
end
