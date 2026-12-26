if System.get_env("FP005_GENERATION") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.GenerationRecoveryTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Receipt, Workspace, WorkspaceStore}
    alias NewYou.FP004Lab.HeldRight
    alias NewYou.Repo

    setup_all do
      Demo.migrate()
    end

    @tag generation: :worker
    test "worker loss, bounded retries and an infeasible catalogue cannot spend a held right" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        a = Demo.start()
        b = Demo.second_purchase()
        assert {:ok, 1} = submit(a, 0, "")
        assert {:ok, %{request: request}} = Workspace.view(a, :participant)

        first = Ecto.UUID.generate()

        {worker, ref} =
          spawn_monitor(fn ->
            Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
              {:ok, 2} = Workspace.claim(a, 1, first)
            end)

            exit(:worker_lost)
          end)

        assert_receive {:DOWN, ^ref, :process, ^worker, :worker_lost}, 5000
        assert {:ok, %{status: :generating, days: []}} = Workspace.view(a, :participant)
        assert {:error, _} = Workspace.claim(a, 2, Ecto.UUID.generate())
        assert {:error, _} = Workspace.finish_attempt(a, 2, Ecto.UUID.generate(), :compose)
        # Publishing an approved successor is normal editorial work. It cannot silently
        # change the bilingual content a previous worker was asked to deliver.
        assert {:ok, 3} =
                 Workspace.command(a, :editor, 2, %{
                   "action" => "save",
                   "en" => "Next week",
                   "af" => "Volgende week"
                 })

        assert {:ok, 4} = Workspace.command(a, :reviewer, 3, %{"action" => "approve_en"})
        assert {:ok, 5} = Workspace.command(a, :reviewer, 4, %{"action" => "approve_af"})
        assert {:ok, 6} = Workspace.command(a, :publisher, 5, %{"action" => "publish"})
        assert {:error, :denied} = Workspace.finish_attempt(a, 6, first, :compose)

        assert %{
                 attempts: [
                   %{
                     id: ^first,
                     outcome: :running,
                     publication: %{shared: "shared-1", en: "en-1", af: "af-1"}
                   }
                 ],
                 failures: 0,
                 alerts: []
               } = generation(a)

        assert {:ok, %{status: :generating, days: []}} = Workspace.view(a, :participant)
        assert {:ok, :held} = HeldRight.observe(a.session, a.grant)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, 7} = Workspace.finish_attempt(a, 6, first, :interrupted)
        assert {:error, _} = Workspace.claim(a, 7, first)
        second = Ecto.UUID.generate()
        assert {:ok, 8} = Workspace.claim(a, 7, second)
        assert {:error, _} = Workspace.finish_attempt(a, 8, first, :compose)
        assert {:ok, 9} = Workspace.finish_attempt(a, 8, second, :unavailable)

        assert {:ok, %{status: :delayed, days: [], request: ^request}} =
                 Workspace.view(a, :participant)

        assert {:error, _} = Workspace.claim(a, 9, Ecto.UUID.generate())
        assert {:error, _} = act(a, 9, "generate")
        assert {:ok, :held} = HeldRight.observe(a.session, a.grant)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)

        assert %{
                 alerts: [%{reason: :retry_exhausted, request: ^request}],
                 attempts: [
                   %{id: ^second, outcome: :unavailable},
                   %{id: ^first, outcome: :interrupted}
                 ]
               } = generation(a)

        assert {:ok, 10} = Workspace.resume_generation(a, 9, request)
        assert {:error, _} = Workspace.resume_generation(a, 10, request)
        assert_write_exhaustion(a, request)
        assert {:ok, 15} = Workspace.resume_generation(a, 14, request)
        final_attempt = Ecto.UUID.generate()
        assert {:ok, 16} = Workspace.claim(a, 15, final_attempt)

        assert {:ok, 17} = Workspace.command(a, :reviewer, 16, %{"action" => "revoke_en"})
        assert {:error, :stale} = Workspace.finish_attempt(a, 16, final_attempt, :compose)
        assert {:error, :denied} = Workspace.finish_attempt(a, 17, final_attempt, :compose)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 18} = Workspace.command(a, :reviewer, 17, %{"action" => "approve_en"})

        assert_lost_ack_recovery(a, request, final_attempt)

        assert {:ok, 1} = submit(b, 0, "both")
        assert {:ok, 2} = act(b, 1, "generate")

        assert {:ok, %{status: :unfulfillable, request: old, days: []}} =
                 Workspace.view(b, :participant)

        assert {:error, _} = act(b, 2, "generate")
        assert {:error, _} = Workspace.resume_generation(b, 2, old)
        assert {:ok, :held} = HeldRight.observe(b.session, b.grant)
        assert {:ok, 3} = act(b, 2, "revise")
        assert {:ok, 4} = submit(b, 3, "")
        assert {:ok, %{request: revised}} = Workspace.view(b, :participant)
        refute revised == old
        id = Ecto.UUID.generate()
        assert {:ok, 5} = Workspace.claim(b, 4, id)
        assert {:ok, 6} = Workspace.finish_attempt(b, 5, id, :invalid_fixture)

        assert %{
                 alerts: [%{reason: :invariant, request: ^revised}],
                 attempts: [
                   %{outcome: :invariant},
                   %{request: ^old, outcome: :unfulfillable}
                 ]
               } = generation(b)

        assert {:error, _} = Workspace.resume_generation(b, 6, revised)
        assert {:ok, 7} = act(b, 6, "refund")
        assert {:ok, 9} = Workspace.settle(b, 7)
        assert {:ok, :closed} = HeldRight.observe(b.session, b.grant)
        assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
      end)
    end

    @tag generation: :browser
    test "browser delivery failures retain attempts and permit operator recovery" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()
        assert {:ok, 1} = submit(ctx, 0, "")
        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)

        fail_browser_write(ctx, 1, "LOCK TABLE fp005_initial_receipts IN SHARE MODE")

        assert {:ok, %{status: :ready, version: 2, request: ^request}} =
                 Workspace.view(ctx, :participant)

        fail_browser_write(ctx, 2, "LOCK TABLE fp005_fulfilments IN SHARE MODE")

        assert {:ok, %{status: :delayed, version: 3, request: ^request, days: []}} =
                 Workspace.view(ctx, :participant)

        assert %{
                 failures: 2,
                 attempts: [%{outcome: :unavailable}, %{outcome: :unavailable}],
                 alerts: [%{reason: :retry_exhausted, request: ^request}]
               } = generation(ctx)

        assert {:ok, :held} = HeldRight.observe(ctx.session, ctx.grant)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, 4} = Workspace.resume_generation(ctx, 3, request)
        assert {:ok, 5} = act(ctx, 4, "generate")
        assert {:ok, %{status: :delivered, version: 5}} = Workspace.view(ctx, :participant)

        assert {:ok, %{facts: facts}} =
                 WorkspaceStore.run(ctx, :read, fn state, _ -> {:ok, state} end)

        assert [%{version: 5, request: ^request}] = Enum.filter(facts, &(&1.kind == :delivery))
      end)
    end

    @tag generation: :first_failure
    test "identical choices cannot erase the first unavailable attempt" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()
        assert {:ok, 1} = submit(ctx, 0, "")
        id = Ecto.UUID.generate()
        assert {:ok, 2} = Workspace.claim(ctx, 1, id)
        assert {:ok, 3} = Workspace.finish_attempt(ctx, 2, id, :unavailable)
        assert {:ok, 4} = act(ctx, 3, "revise")
        assert {:error, :denied} = submit(ctx, 4, "")
        assert %{failures: 1} = generation(ctx)
        assert {:ok, 5} = submit(ctx, 4, "oats")
      end)
    end

    @tag generation: :revision
    test "revising delayed or unfulfillable inputs cannot evade their outcomes" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        delayed = Demo.start()
        assert {:ok, 1} = submit(delayed, 0, "")
        first = Ecto.UUID.generate()
        second = Ecto.UUID.generate()
        assert {:ok, 2} = Workspace.claim(delayed, 1, first)
        assert {:ok, 3} = Workspace.finish_attempt(delayed, 2, first, :unavailable)
        assert {:ok, 4} = Workspace.claim(delayed, 3, second)
        assert {:ok, 5} = Workspace.finish_attempt(delayed, 4, second, :unavailable)
        assert {:ok, 6} = act(delayed, 5, "revise")
        assert {:error, :denied} = submit(delayed, 6, "")
        assert {:ok, 7} = submit(delayed, 6, "oats")

        infeasible = Demo.second_purchase()
        assert {:ok, 1} = submit(infeasible, 0, "both")
        assert {:ok, 2} = act(infeasible, 1, "generate")
        assert {:ok, 3} = act(infeasible, 2, "revise")
        assert {:error, :denied} = submit(infeasible, 3, "both")
        assert {:ok, 4} = submit(infeasible, 3, "")
        assert {:ok, 5} = act(infeasible, 4, "generate")
      end)
    end

    defp fail_browser_write(ctx, version, lock) do
      assert {:ok, :blocked} =
               Repo.transact(fn ->
                 Repo.query!(lock)

                 worker =
                   Task.async(fn ->
                     Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
                       Repo.query!("SET lock_timeout = '120ms'")

                       try do
                         act(ctx, version, "generate")
                       after
                         Repo.query!("RESET lock_timeout")
                       end
                     end)
                   end)

                 assert {:error, :unavailable} = Task.await(worker)
                 {:ok, :blocked}
               end)
    end

    defp assert_write_exhaustion(ctx, request) do
      first = Ecto.UUID.generate()
      second = Ecto.UUID.generate()
      assert {:ok, 11} = Workspace.claim(ctx, 10, first)
      fail_write(ctx, 11, first, "LOCK TABLE fp005_initial_receipts IN SHARE MODE")
      assert {:ok, %{status: :ready, version: 12}} = Workspace.view(ctx, :participant)
      assert {:error, :denied} = Workspace.finish_attempt(ctx, 12, first, :compose)
      assert {:ok, 13} = Workspace.claim(ctx, 12, second)
      fail_write(ctx, 13, second, "LOCK TABLE fp005_fulfilments IN SHARE MODE")

      assert {:ok, %{status: :delayed, version: 14, request: ^request, days: []}} =
               Workspace.view(ctx, :participant)

      assert %{
               attempts: [
                 %{id: ^second, outcome: :unavailable},
                 %{id: ^first, outcome: :unavailable} | _
               ],
               failures: 2,
               alerts: [%{reason: :retry_exhausted, request: ^request}]
             } = generation(ctx)

      assert {:error, :denied} = Workspace.claim(ctx, 14, Ecto.UUID.generate())
      assert {:ok, :held} = HeldRight.observe(ctx.session, ctx.grant)
      assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
      assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
    end

    # A separate transaction permits reads but blocks the actual delivery insert.
    defp fail_write(ctx, version, id, lock) do
      assert {:ok, :blocked} =
               Repo.transact(fn ->
                 Repo.query!(lock)

                 worker = Task.async(fn -> finish_with_timeout(ctx, version, id) end)
                 assert {:error, :unavailable} = Task.await(worker)
                 {:ok, :blocked}
               end)
    end

    defp finish_with_timeout(ctx, version, id) do
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        Repo.query!("SET lock_timeout = '120ms'")

        try do
          Workspace.finish_attempt(ctx, version, id, :compose)
        after
          Repo.query!("RESET lock_timeout")
        end
      end)
    end

    defp assert_lost_ack_recovery(ctx, request, attempt) do
      {worker, ref} =
        spawn_monitor(fn ->
          Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
            {:ok, 19} = Workspace.finish_attempt(ctx, 18, attempt, :compose)
          end)

          # The ordinary completion returned in the worker, but no reply was sent to its caller.
          exit(:completion_reply_lost)
        end)

      assert_receive {:DOWN, ^ref, :process, ^worker, :completion_reply_lost}, 5000

      assert {:ok, %{status: :delivered, version: 19, request: ^request}} =
               Workspace.view(ctx, :participant)

      assert {:ok, %{request_id: ^request, receipt_id: receipt_id, plan: plan} = recovered} =
               Workspace.recover(ctx, request)

      assert {:ok, %{id: ^receipt_id, right_id: right}} =
               Ash.get(Receipt, receipt_id, authorize?: false)

      assert right == ctx.health.right

      assert {:ok, %{request_id: ^request, receipt_id: ^receipt_id, plan: ^plan}} =
               WorkspaceStore.run(ctx, :read, fn _, _ ->
                 NewYou.Entitlements.LabFulfilment.resolve(ctx)
               end)

      assert {:error, :denied} = Workspace.finish_attempt(ctx, 19, attempt, :unavailable)
      assert {:error, :denied} = Workspace.claim(ctx, 19, Ecto.UUID.generate())
      assert {:error, :denied} = Workspace.resume_generation(ctx, 19, request)
      assert {:error, :denied} = act(ctx, 19, "generate")
      assert {:ok, ^recovered} = Workspace.recover(ctx, request)
      assert {:ok, %{attempts: 5, deliveries: 1, denominator: 1}} = Workspace.usage(ctx)
      assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
      assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
    end

    defp generation(ctx) do
      {:ok, log} = WorkspaceStore.run(ctx, :read, fn state, _ -> {:ok, state.generation} end)
      log
    end

    defp submit(ctx, version, excluded),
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
