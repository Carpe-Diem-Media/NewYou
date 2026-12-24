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

    test "only a new request can use material reapproval; technical failure can retry" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()
        assert {:ok, 1} = intake(ctx, 0)
        assert {:ok, %{request: original}} = Workspace.view(ctx, :participant)

        first = Ecto.UUID.generate()
        assert {:ok, 2} = Workspace.claim(ctx, 1, first)
        assert {:ok, 3} = Workspace.finish_attempt(ctx, 2, first, :unavailable)

        assert {:ok, %{status: :ready, request: ^original, days: []}} =
                 Workspace.view(ctx, :participant)

        second = Ecto.UUID.generate()
        assert {:ok, 4} = Workspace.claim(ctx, 3, second)
        oats = FoodSource.menu()["oats"]
        key = FoodSource.key(oats)
        assert {:ok, %{revision: withdrawn}} = FoodSource.review(@reviewer, key, 1, :withdraw)
        assert {:error, :stale} = FoodSource.review(@reviewer, key, 1, :approve)
        assert :ok = FoodSource.ingest([oats])

        assert {:ok, %{revision: reapproved}} =
                 FoodSource.review(@reviewer, key, withdrawn, :approve)

        assert {:ok, 5} = Workspace.finish_attempt(ctx, 4, second, :compose)

        assert {:ok, %{status: :invalidated, request: ^original, days: []}} =
                 Workspace.view(ctx, :participant)

        assert {:ok,
                %{
                  failures: 1,
                  attempts: [
                    %{id: ^second, outcome: :invalidated},
                    %{id: ^first, outcome: :unavailable}
                  ]
                }} =
                 WorkspaceStore.run(ctx, :read, fn state, _ -> {:ok, state.generation} end)

        assert {:error, :denied} = Workspace.finish_attempt(ctx, 5, second, :compose)
        assert {:error, :denied} = Workspace.claim(ctx, 5, Ecto.UUID.generate())
        assert {:error, :denied} = Workspace.resume_generation(ctx, 5, original)
        assert {:error, :denied} = act(ctx, 5, "generate")
        assert {:error, :denied} = Workspace.recover(ctx, original)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, :held} = HeldRight.observe(ctx.session, ctx.grant)

        assert {:ok, 6} = act(ctx, 5, "revise")
        assert {:ok, 7} = intake(ctx, 6, "yogurt")
        assert {:ok, %{request: next}} = Workspace.view(ctx, :participant)
        assert next != original

        assert {:ok,
                %{
                  food_pins: %{"oats" => ^key},
                  food_approvals: %{"oats" => ^reapproved},
                  entitlement: :held,
                  superseded: [
                    %{
                      request: ^original,
                      status: :invalidated,
                      food_pins: %{"oats" => ^key},
                      food_approvals: %{"oats" => 1}
                    }
                  ]
                }} = WorkspaceStore.run(ctx, :read, fn state, _ -> {:ok, state} end)

        yogurt = FoodSource.key(FoodSource.menu()["yogurt"])

        assert {:ok, %{revision: yogurt_gone}} =
                 FoodSource.review(@reviewer, yogurt, 1, :withdraw)

        assert {:ok, 8} = act(ctx, 7, "generate")
        assert {:ok, %{days: [first_day | _]}} = Workspace.view(ctx, :participant)
        assert {:ok, receipt} = Workspace.recover(ctx, next)
        assert {:error, :denied} = Workspace.recover(ctx, original)

        assert {:ok, edition} =
                 WorkspaceStore.run(ctx, :read, fn s, _ -> {:ok, s.menus[receipt.plan]} end)

        assert edition.provenance.foods["oats"] == oats
        refute Map.has_key?(edition.provenance.foods, "yogurt")
        assert {:ok, _} = FoodSource.review(@reviewer, yogurt, yogurt_gone, :approve)
        assert first_day.energy == hd(edition.kj).energy.value
        assert {:ok, %{revision: gone}} = FoodSource.review(@reviewer, key, reapproved, :withdraw)
        assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
        assert {:error, :denied} = Workspace.recover(ctx, next)
        assert {:ok, _} = FoodSource.review(@reviewer, key, gone, :approve)
        assert {:ok, ^receipt} = Workspace.recover(ctx, next)
        assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
      end)
    end

    defp intake(ctx, version, excluded \\ ""),
      do:
        Workspace.command(ctx, :participant, version, %{
          "action" => "intake",
          "choice" => "a",
          "exclude" => excluded
        })

    defp act(ctx, version, action),
      do: Workspace.command(ctx, :participant, version, %{"action" => action})
  end
end
