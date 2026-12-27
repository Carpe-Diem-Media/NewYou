if System.get_env("FP005_FIRST_DAY_POSITIVE") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.FirstDayConfirmationPositiveTest do
    use ExUnit.Case, async: false

    alias FP005Lab.{Demo, Workspace}

    setup_all do
      Demo.migrate()
    end

    test "the participant explicitly confirms the first delivered day and replays the same receipt" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        assert {:ok, 1} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)

        assert {:ok, %{receipt_id: delivery, plan: edition}} = Workspace.recover(ctx, request)
        assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})

        assert {:ok,
                %{
                  shown:
                    %{request: ^request, delivery: ^delivery, edition: ^edition, day: 1} = shown,
                  occurrence: :unknown,
                  revision: 3
                }} =
                 Workspace.proof_first_day(ctx)

        assert {:ok,
                %{kind: :first_day_confirmed, target: ^shown, workspace_revision: 4} = receipt} =
                 Workspace.proof_confirm_first_day(ctx, shown)

        assert {:ok, ^receipt} = Workspace.proof_confirm_first_day(ctx, shown)

        assert {:ok, %{shown: ^shown, occurrence: ^receipt, revision: 4}} =
                 Workspace.proof_first_day(ctx)

        # Withdrawing a successor does not withdraw the purchased edition.
        assert {:ok, 5} =
                 Workspace.command(ctx, :editor, 4, %{
                   "action" => "save",
                   "en" => "Later edition",
                   "af" => "Latere uitgawe"
                 })

        assert {:ok, 6} = Workspace.command(ctx, :reviewer, 5, %{"action" => "approve_en"})
        assert {:ok, 7} = Workspace.command(ctx, :reviewer, 6, %{"action" => "approve_af"})
        assert {:ok, 8} = Workspace.command(ctx, :publisher, 7, %{"action" => "publish"})
        assert {:ok, 9} = Workspace.command(ctx, :publisher, 8, %{"action" => "withdraw"})
        assert {:ok, ^receipt} = Workspace.proof_confirm_first_day(ctx, shown)
        assert {:ok, %{occurrence: ^receipt, revision: 9}} = Workspace.proof_first_day(ctx)
      end)
    end
  end
end
