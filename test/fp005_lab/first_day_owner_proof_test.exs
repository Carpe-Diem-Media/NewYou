if System.get_env("FP005_FIRST_DAY_PROOF") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.FirstDayOwnerProofTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Workspace, WorkspaceStore}

    setup_all do
      Demo.migrate()
    end

    @tag timeout: :infinity
    test "the explicit first-day gesture observes a committed delivery, rolls back and replays once" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        assert {:ok, 1} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
        assert {:ok, %{receipt_id: id, plan: plan}} = Workspace.recover(ctx, request)
        assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})

        assert {:ok,
                %{
                  shown: %{request: ^request, delivery: ^id, edition: ^plan, day: 1} = shown,
                  occurrence: :unknown,
                  revision: 3
                }} = Workspace.proof_first_day(ctx)

        rollback =
          Ash.DataLayer.transaction(
            WorkspaceStore,
            fn ->
              assert {:ok, %{workspace_revision: 4}} =
                       Workspace.proof_confirm_first_day(ctx, shown)

              {:error, :discarded_confirmation}
            end,
            nil,
            %{type: :custom, metadata: %{}},
            rollback_on_error?: true
          )

        assert {:error, :discarded_confirmation} = rollback
        assert {:ok, %{revision: 3, occurrence: :unknown}} = Workspace.proof_first_day(ctx)

        assert {:ok, %{target: ^shown, workspace_revision: 4} = occurrence} =
                 Workspace.proof_confirm_first_day(ctx, shown)

        assert {:ok, ^occurrence} =
                 Task.async(fn -> Workspace.proof_confirm_first_day(ctx, shown) end)
                 |> Task.await()

        assert {:ok, %{revision: 4, occurrence: ^occurrence}} = Workspace.proof_first_day(ctx)
        assert {:ok, 5} = Workspace.command(ctx, :publisher, 4, %{"action" => "withdraw"})
        assert {:error, _} = Workspace.proof_first_day(ctx)
        assert {:error, _} = Workspace.proof_confirm_first_day(ctx, shown)
      end)
    end
  end
end
