if System.get_env("FP005_FOOD") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.FoodSourceTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, FoodSource, Receipt, Workspace, WorkspaceStore}
    alias NewYou.FP004Lab.HeldRight
    @reviewer %{role: :nutrition_reviewer, id: "lab-nutrition"}

    setup_all do
      Demo.migrate()
    end

    test "discovery never edits a reviewed source or resolves an ambiguous barcode automatically" do
      Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
        milk = %{
          "source" => "off",
          "native_id" => "1",
          "release" => String.duplicate("b", 64),
          "name" => "Plain yogurt",
          "brand" => "Example",
          "barcode" => "000052",
          "za" => true
        }

        other = %{milk | "native_id" => "2", "za" => false}
        for _ <- 1..2, do: assert(:ok = FoodSource.ingest([milk, other]))
        assert {:error, _} = FoodSource.ingest([%{milk | "name" => "Changed"}])
        assert {:ok, [local]} = FoodSource.search("PLAIN yogurt")
        assert {:ok, [_, _]} = FoodSource.search("yogurt plain", :global)
        assert {:ok, matches} = FoodSource.barcode("000052")
        assert length(matches) == 2
        assert Enum.all?(matches, &is_nil(&1.match_id))
        assert {:ok, []} = FoodSource.barcode("52")
        yogurt = FoodSource.menu()["yogurt"]
        target = FoodSource.key(yogurt)

        assert {:error, _} =
                 FoodSource.match(%{role: :participant, id: "lab-nutrition"}, local.id, target)

        assert {:error, _} = FoodSource.match(@reviewer, local.id, local.id)
        candidate = %{yogurt | "release" => String.duplicate("d", 64)}
        assert :ok = FoodSource.ingest([candidate])
        assert {:error, _} = FoodSource.review(@reviewer, FoodSource.key(candidate), 0, :approve)
        assert {:error, _} = FoodSource.match(@reviewer, local.id, FoodSource.key(candidate))

        assert {:ok, %{revision: approval_revision, approved: true}} =
                 Ash.get(FoodSource, target, authorize?: false)

        assert {:ok, %{match_id: ^target, match_revision: ^approval_revision}} =
                 FoodSource.match(@reviewer, local.id, target)

        # Exercise review turnover without changing the shared menu fixture for other scenarios.
        assert {:error, :discard_review_cycle} =
                 NewYou.Repo.transact(fn ->
                   assert {:ok, %{revision: withdrawn}} =
                            FoodSource.review(@reviewer, target, approval_revision, :withdraw)

                   assert {:ok, %{revision: reapproved}} =
                            FoodSource.review(@reviewer, target, withdrawn, :approve)

                   assert reapproved > approval_revision

                   assert {:ok,
                           %{
                             match_id: ^target,
                             match_revision: ^approval_revision,
                             approved: false
                           }} =
                            Ash.get(FoodSource, local.id, authorize?: false)

                   {:error, :discard_review_cycle}
                 end)

        assert {:error, _} =
                 FoodSource.match(@reviewer, local.id, FoodSource.key(FoodSource.menu()["apple"]))

        assert {:ok, %{evidence: ^yogurt}} = Ash.get(FoodSource, target, authorize?: false)
        assert {:error, _} = Ash.get(FoodSource, target)
      end)
    end

    test "withdrawing a food fences a running paid delivery, retry and current use" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        assert {:ok, 1} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
        attempt = Ecto.UUID.generate()
        assert {:ok, 2} = Workspace.claim(ctx, 1, attempt)
        oats = FoodSource.menu()["oats"]
        id = FoodSource.key(oats)

        assert {:error, _} =
                 FoodSource.review(%{role: :editor, id: "lab-nutrition"}, id, 1, :withdraw)

        assert {:ok, _} = FoodSource.review(@reviewer, id, 1, :withdraw)
        assert {:error, :stale} = FoodSource.review(@reviewer, id, 1, :approve)
        assert :ok = FoodSource.ingest([oats])
        assert {:ok, 3} = Workspace.finish_attempt(ctx, 2, attempt, :compose)
        assert {:ok, %{status: :ready, days: []}} = Workspace.view(ctx, :participant)

        assert {:ok, %{failures: 1, attempts: [%{id: ^attempt, outcome: :unavailable}]}} =
                 WorkspaceStore.run(ctx, :read, fn state, _ -> {:ok, state.generation} end)

        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, :held} = HeldRight.observe(ctx.session, ctx.grant)
        assert {:ok, _} = FoodSource.review(@reviewer, id, 2, :approve)
        assert {:ok, 4} = Workspace.command(ctx, :participant, 3, %{"action" => "generate"})
        assert {:ok, %{days: [first | _]}} = Workspace.view(ctx, :participant)
        assert {:ok, receipt} = Workspace.recover(ctx, request)

        assert {:ok, edition} =
                 WorkspaceStore.run(ctx, :read, fn s, _ -> {:ok, s.menus[receipt.plan]} end)

        assert edition.provenance.foods["oats"] == oats
        assert first.energy == hd(edition.kj).energy.value
        assert {:ok, _} = FoodSource.review(@reviewer, id, 3, :withdraw)
        assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
        assert {:error, :denied} = Workspace.recover(ctx, request)
        assert {:ok, _} = FoodSource.review(@reviewer, id, 4, :approve)
        assert {:ok, ^receipt} = Workspace.recover(ctx, request)
        assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
      end)
    end
  end
end
