if System.get_env("FP005_GENERATION") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.GenerationRecoveryTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Receipt, Workspace, WorkspaceStore}
    alias NewYou.FP004Lab.HeldRight

    setup_all do
      Demo.migrate()
    end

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
        assert {:ok, 3} = Workspace.finish_attempt(a, 2, first, :interrupted)
        assert {:error, _} = Workspace.claim(a, 3, first)
        second = Ecto.UUID.generate()
        assert {:ok, 4} = Workspace.claim(a, 3, second)
        assert {:error, _} = Workspace.finish_attempt(a, 4, first, :compose)
        assert {:ok, 5} = Workspace.finish_attempt(a, 4, second, :unavailable)

        assert {:ok, %{status: :delayed, days: [], request: ^request}} =
                 Workspace.view(a, :participant)

        assert {:error, _} = Workspace.claim(a, 5, Ecto.UUID.generate())
        assert {:error, _} = act(a, 5, "generate")
        assert {:ok, :held} = HeldRight.observe(a.session, a.grant)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)

        assert %{
                 alerts: [%{reason: :retry_exhausted, request: ^request}],
                 attempts: [
                   %{id: ^second, outcome: :unavailable},
                   %{id: ^first, outcome: :interrupted}
                 ]
               } = generation(a)

        assert {:ok, 6} = Workspace.resume_generation(a, 5, request)
        assert {:error, _} = Workspace.resume_generation(a, 6, request)
        third = Ecto.UUID.generate()
        assert {:ok, 7} = Workspace.claim(a, 6, third)

        assert {:ok, 8} = Workspace.command(a, :reviewer, 7, %{"action" => "revoke_en"})
        assert {:error, :stale} = Workspace.finish_attempt(a, 7, third, :compose)
        assert {:error, :denied} = Workspace.finish_attempt(a, 8, third, :compose)
        assert {:ok, 0} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 9} = Workspace.command(a, :reviewer, 8, %{"action" => "approve_en"})

        assert {:ok, 10} =
                 Task.async(fn -> Workspace.finish_attempt(a, 9, third, :compose) end)
                 |> Task.await()

        assert {:error, _} = Workspace.finish_attempt(a, 10, third, :compose)
        assert {:ok, %{request_id: ^request}} = Workspace.recover(a, request)
        assert {:ok, %{attempts: 3, deliveries: 1, denominator: 1}} = Workspace.usage(a)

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
