if System.get_env("FP005_DELETION") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.PaidDeletionTest do
    @moduledoc """
    Use FP005_DELETION=1 bash tools/disposable_test.sh 55687 -- mix test test/fp005_lab/paid_deletion_test.exs
    Only synthetic owner evidence and disposable removal policies are used.
    """
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Workspace, WorkspaceStore}
    alias NewYou.FP004Lab
    alias NewYou.FP004Lab.{Authority, HeldRight, OrderedRace}

    setup_all do
      Demo.migrate()
    end

    test "confirmed Health deletion removes the private workspace and keeps outstanding settlement" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        delivered = Demo.start()
        refund = Demo.second_purchase()

        for {ctx, choice, action} <- [{delivered, "a", "generate"}, {refund, "b", "refund"}] do
          assert {:ok, 1} =
                   Workspace.command(ctx, :participant, 0, %{
                     "action" => "intake",
                     "choice" => choice
                   })

          assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => action})
        end

        assert {:ok, %{request: request, days: days}} = Workspace.view(delivered, :participant)
        assert length(days) == 7
        owner = removal_policy(delivered)
        id = Ecto.UUID.generate()
        start = fn -> FP004Lab.request_deletion(delivered.subject, owner, id, true) end
        read = fn -> Workspace.view(delivered, :participant) end
        assert {{:ok, _}, {:error, :denied}} = OrderedRace.run(Authority, start, read)
        assert {:error, :denied} = Workspace.recover(delivered, request)

        assert {:error, :denied} =
                 Workspace.command(delivered, :participant, 2, %{"action" => "switch_locale"})

        assert :ok = FP004Lab.cancel_deletion(delivered.subject, owner, id, true)
        assert {:ok, %{days: ^days}} = read.()
        assert {:error, _} = WorkspaceStore.complete_deletion(delivered, owner, id)
        erase(delivered, owner)
        assert {:error, :denied} = read.()
        assert {:error, :denied} = Workspace.recover(delivered, request)
        assert {:error, _} = Workspace.open(delivered)
        assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, :held} = HeldRight.observe(delivered.session, delivered.grant)
        assert {:ok, %{status: :refund_pending}} = Workspace.view(refund, :participant)
        erase(refund, removal_policy(refund))
        assert {:error, :denied} = Workspace.view(refund, :participant)

        assert {:ok, %{version: version, status: :refund_pending}} =
                 Workspace.view(refund, :commerce)

        assert {:ok, _} = Workspace.settle(refund, version)
        assert {:ok, :closed} = HeldRight.observe(refund.session, refund.grant)
        assert {:error, :denied} = Workspace.view(refund, :participant)
        assert {:ok, 1} = Ash.count(NewYou.Commerce.SyntheticCorrection, authorize?: false)
      end)
    end

    defp removal_policy(ctx) do
      {:ok, %{owner_id: owner}} = Ash.get(Authority, [subject_id: ctx.subject], authorize?: false)
      {:ok, events} = FP004Lab.history(ctx.subject, ctx.health)

      for %{kind: :observation, id: id} <- events do
        assert {:ok, 1} =
                 FP004Lab.set_policy(ctx.subject, owner, id, :remove, :fixture_basis, nil, 0)
      end

      owner
    end

    defp erase(ctx, owner) do
      id = Ecto.UUID.generate()
      {:ok, req} = FP004Lab.request_deletion(ctx.subject, owner, id, true)
      due = fn -> DateTime.add(req.requested_at, 15, :day) end
      assert {:error, _} = WorkspaceStore.complete_deletion(ctx, Ecto.UUID.generate(), id, due)
      assert {:error, _} = WorkspaceStore.complete_deletion(ctx, owner, id)
      assert {:ok, :pending} = WorkspaceStore.complete_deletion(ctx, owner, id, due)
      assert Map.has_key?(snapshot(ctx), :menus)
      assert :ok = FP004Lab.confirm_inventory(ctx.subject, owner, id, 1, [])

      assert {:error, :interrupted} =
               Ash.DataLayer.transaction(
                 WorkspaceStore,
                 fn ->
                   assert {:ok, :completed} =
                            WorkspaceStore.complete_deletion(ctx, owner, id, due)

                   assert %{deleted: true} = snapshot(ctx)
                   {:error, :interrupted}
                 end,
                 nil,
                 %{type: :custom, metadata: %{}},
                 rollback_on_error?: true
               )

      assert Map.has_key?(snapshot(ctx), :menus)
      assert %{state: :pending} = Ash.get!(FP004Lab.DeletionRequest, id, authorize?: false)
      assert {:ok, :completed} = WorkspaceStore.complete_deletion(ctx, owner, id, due)
      assert {:ok, :completed} = WorkspaceStore.complete_deletion(ctx, owner, id, due)
      assert %{deleted: true} = state = snapshot(ctx)
      assert Map.keys(state) -- [:deleted, :purchase_id, :refund, :entitlement, :status] == []
    end

    defp snapshot(ctx) do
      row = Ash.get!(WorkspaceStore, ctx.health.right, authorize?: false)
      :erlang.binary_to_term(row.snapshot, [:safe])
    end
  end
end
