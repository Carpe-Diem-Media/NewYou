if System.get_env("FP005_DELETION") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.PaidDeletionTest do
    @moduledoc """
    Use FP005_DELETION=1 bash tools/disposable_test.sh 55687 -- mix test test/fp005_lab/paid_deletion_test.exs
    Only synthetic owner evidence and disposable removal policies are used.
    """
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Workspace, WorkspaceStore}
    alias NewYou.Commerce.SyntheticCorrection
    alias NewYou.Entitlements.PlanRight
    alias NewYou.FP004Lab
    alias NewYou.FP004Lab.{Authority, HeldRight, OrderedRace}

    setup_all do
      Demo.migrate()
    end

    test "confirmed Health deletion removes the private workspace and keeps outstanding settlement" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        delivered = Demo.start()
        refund = Demo.second_purchase()
        retry = Demo.third_purchase()

        for {ctx, choice, action} <- [
              {delivered, "a", "generate"},
              {refund, "b", "refund"},
              {retry, "b", "refund"}
            ] do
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

        next_id = Ecto.UUID.generate()
        delete = fn -> FP004Lab.request_deletion(delivered.subject, owner, next_id, true) end
        assert {{:ok, %{days: ^days}}, {:ok, _}} = OrderedRace.run(Authority, read, delete)
        assert {:error, :denied} = read.()
        assert :ok = FP004Lab.cancel_deletion(delivered.subject, owner, next_id, true)
        erase(delivered, owner)
        assert {:error, :denied} = read.()
        assert {:error, :denied} = Workspace.recover(delivered, request)
        assert {:error, _} = Workspace.open(delivered)
        assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, :held} = HeldRight.observe(delivered.session, delivered.grant)
        assert {:ok, %{status: :refund_pending}} = Workspace.view(refund, :participant)
        assert {:ok, %{version: 2, status: :refund_pending}} = Workspace.view(refund, :commerce)

        # A valid participant session cannot replace the recorded signed observation.
        wrong_method = %{refund | correction: nil}
        assert {:error, :denied} = Workspace.view(wrong_method, :commerce)
        assert {:error, :denied} = Workspace.settle(wrong_method, 2)
        assert {:ok, %{version: 2, status: :refund_pending}} = Workspace.view(refund, :commerce)

        assert {:error, _} = Workspace.settle(delivered, 3)
        race_refund(refund, retry, :deletion_first)
        race_refund(retry, delivered, :settlement_first)
        assert {:ok, 2} = Ash.count(SyntheticCorrection, authorize?: false)
      end)
    end

    defp race_refund(ctx, other, order) do
      owner = removal_policy(ctx)
      assert :ok = NewYou.Identity.revoke_session(ctx.session)
      assert {:error, _} = HeldRight.observe(ctx.session, ctx.grant)
      assert {:error, _} = Workspace.view(ctx, :participant)
      assert {:error, _} = Workspace.command(ctx, :participant, 2, %{"action" => "switch_locale"})

      assert {:ok, %{status: :refund_pending}} = Workspace.view(ctx, :commerce)

      commerce = %{
        subject: ctx.subject,
        health: %{right: ctx.health.right},
        grant: ctx.grant,
        purchase_id: ctx.purchase_id,
        correction: ctx.correction
      }

      assert {:ok, %{version: 2, status: :refund_pending}} = Workspace.view(commerce, :commerce)
      {id, complete} = prepare_deletion(ctx, owner)
      settle = fn -> Workspace.settle(commerce, 2) end

      case order do
        :deletion_first ->
          assert {{:ok, :completed}, {:error, :stale}} =
                   OrderedRace.run(WorkspaceStore, complete, settle)

          assert %{deleted: true, status: :refund_pending} = snapshot(ctx)

        :settlement_first ->
          # The holder commits preparation. Delivery refuses its enclosing transaction,
          # so deletion must preserve the committed effect for a fresh worker.
          assert {{:error, :delivery_unavailable}, {:ok, :completed}} =
                   OrderedRace.run(WorkspaceStore, settle, complete)

          assert %{deleted: true, status: :settling, refund: %{effect: effect}} = snapshot(ctx)

          assert %{acknowledged_at: nil} =
                   Ash.get!(SyntheticCorrection, effect, authorize?: false)
      end

      assert %{state: :completed} = Ash.get!(FP004Lab.DeletionRequest, id, authorize?: false)
      assert {:ok, :completed} = complete.()
      assert {:error, :stale} = settle.()
      assert {:error, _} = Workspace.view(commerce, :participant)
      assert {:ok, %{version: version} = view} = Workspace.view(commerce, :commerce)
      assert Map.keys(view) -- [:role, :version, :locale, :status, :message] == []

      changed = %{ctx.correction.fields | operation_id: Ecto.UUID.generate()}

      for forged <- [
            %{commerce | correction: NewYou.Proof.PlanPaymentObservation.produce(changed)},
            %{commerce | correction: other.correction},
            %{commerce | correction: %{ctx.correction | signature: <<>>}},
            %{commerce | correction: nil},
            %{commerce | purchase_id: other.purchase_id},
            %{commerce | grant: other.grant},
            %{commerce | subject: other.subject},
            %{commerce | health: other.health}
          ] do
        assert {:error, :denied} = Workspace.view(forged, :commerce)
        assert {:error, :denied} = Workspace.settle(forged, version)
      end

      assert {:error, :denied} = Workspace.settle(commerce, :read)
      assert {:ok, final} = Workspace.settle(commerce, version)
      assert {:error, :stale} = Workspace.settle(commerce, version)
      assert {:error, :denied} = Workspace.settle(commerce, final)
      assert {:ok, %{version: ^final, status: :refunded}} = Workspace.view(commerce, :commerce)
      assert {:error, _} = Workspace.view(ctx, :participant)
      assert %{state: :ended} = Ash.get!(PlanRight, ctx.health.right, authorize?: false)
      assert %{deleted: true, entitlement: :closed, refund: refund} = state = snapshot(ctx)
      assert Map.keys(state) -- [:deleted, :purchase_id, :refund, :entitlement, :status] == []
      assert refund.grant == ctx.grant
      assert refund.amount_minor == ctx.correction.fields.amount_minor
      effect = Ash.get!(SyntheticCorrection, refund.effect, authorize?: false)
      assert effect.source_id == ctx.purchase_id
      assert effect.receipt_id == ctx.correction.fields.receipt_id
      assert effect.kind == :component_end and effect.component == :plan
      assert effect.amount_minor == refund.amount_minor
      refute is_nil(effect.acknowledged_at)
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

    defp prepare_deletion(ctx, owner) do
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
      {id, fn -> WorkspaceStore.complete_deletion(ctx, owner, id, due) end}
    end

    defp erase(ctx, owner) do
      {_, complete} = prepare_deletion(ctx, owner)
      assert {:ok, :completed} = complete.()
      assert {:ok, :completed} = complete.()
      assert %{deleted: true} = state = snapshot(ctx)
      assert Map.keys(state) -- [:deleted, :purchase_id, :refund, :entitlement, :status] == []
    end

    defp snapshot(ctx) do
      row = Ash.get!(WorkspaceStore, ctx.health.right, authorize?: false)
      :erlang.binary_to_term(row.snapshot, [:safe])
    end
  end
end
