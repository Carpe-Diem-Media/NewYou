defmodule NewYou.Commerce.FixtureReconciliationRecoveryTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Commerce.{FixtureReconciliation, ReconciliationObservation, ReconciliationWindow}
  alias NewYou.Proof.{FreshMix, P815Port}
  alias NewYou.Repo

  require Ash.Query

  @checkpoint [:new_you, :commerce, :fixture_reconciliation, :checkpoint]

  test "page reader requires the exact independently committed claim" do
    with_window(fn id, now ->
      owner = self()
      initial = Ash.get!(ReconciliationWindow, id, authorize?: false)
      denied_reader = fn _, _, _, _ -> send(owner, :unexpected_read) end

      sandboxed =
        Task.async(fn ->
          assert :ok = Sandbox.checkout(Repo)

          try do
            refute Ash.DataLayer.in_transaction?(ReconciliationWindow)
            result = FixtureReconciliation.read_page(id, now, denied_reader)
            {result, Ash.get!(ReconciliationWindow, id, authorize?: false)}
          after
            Sandbox.checkin(Repo)
          end
        end)

      {result, rolled_back} = Task.await(sandboxed)
      refute_received :unexpected_read
      assert {:error, :unavailable} = result
      assert rolled_back.fence == initial.fence + 1
      assert rolled_back.position == initial.position
      assert rolled_back.due_at == DateTime.add(now, 30)
      assert initial == Ash.get!(ReconciliationWindow, id, authorize?: false)

      assert {:error, :rollback} =
               Repo.transaction(fn ->
                 assert Ash.DataLayer.in_transaction?(ReconciliationWindow)

                 assert {:error, :unavailable} =
                          FixtureReconciliation.read_page(id, now, denied_reader)

                 Repo.rollback(:rollback)
               end)

      refute_received :unexpected_read
      assert initial == Ash.get!(ReconciliationWindow, id, authorize?: false)

      assert :ok =
               FixtureReconciliation.read_page(id, now, fn :payment, _, _, position ->
                 claim =
                   Sandbox.unboxed_run(Repo, fn ->
                     Ash.get!(ReconciliationWindow, id, authorize?: false)
                   end)

                 send(owner, {:visible_claim, position, claim})
                 page(1, :terminal)
               end)

      assert_receive {:visible_claim, position, claim}
      assert claim.position == position and position == initial.position
      assert claim.fence == initial.fence + 1
      assert claim.due_at == DateTime.add(now, 30)
      assert %{position: 1, unresolved: 1, terminal?: true} = status(id)
    end)
  end

  test "fresh schedulers recover each checkpoint cut from independently committed progress" do
    with_window(fn id, now ->
      worker = blocked_worker(id, now, :before_checkpoint, page(1, 1))

      assert %{position: 0, unresolved: 0, terminal?: false} = status(id)
      kill(worker)
      assert %{position: 0, unresolved: 0} = status(id)

      # Advance only the synthetic claim clock by opening this pass in the past.
      # The real scheduler can discover the due row without a prior page job.
      recover(id, 0)
      assert %{position: 1, unresolved: 1, terminal?: false} = status(id)
    end)

    with_window(fn id, now ->
      worker = blocked_worker(id, now, :progress_committed, page(1, 1))

      assert %{position: 1, unresolved: 1, terminal?: false} = status(id)
      kill(worker)

      worker = NewYou.Commerce.Workers.ReadReconciliationPage
      job = worker.new(%{"primary_key" => %{"id" => id}}, max_attempts: 1) |> Oban.insert!()
      Repo.update!(Ecto.Changeset.change(job, state: "discarded", attempt: 1))

      recover(id, 1)
      assert %{position: 2, unresolved: 2, terminal?: true, complete?: false} = status(id)
    end)
  end

  test "stale PostgreSQL claimant cannot write after an independent lease takeover" do
    with_window(fn id, now ->
      observer = self()

      {stale, stale_ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            assert :ok =
                     FixtureReconciliation.read_page(id, now, fn :payment, _, _, 0 ->
                       send(observer, {:reading, self()})

                       receive do
                         :finish -> page(1, :terminal)
                       end
                     end)
          end)
        end)

      assert_receive {:reading, reader}, 2_000
      parent_db = Repo.query!("SELECT pg_backend_pid()").rows

      {winner, winner_ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            refute parent_db == Repo.query!("SELECT pg_backend_pid()").rows

            assert :ok =
                     FixtureReconciliation.read_page(id, DateTime.add(now, 31), fn :payment,
                                                                                   _,
                                                                                   _,
                                                                                   0 ->
                       page(2, :terminal)
                     end)
          end)
        end)

      assert_receive {:DOWN, ^winner_ref, :process, ^winner, :normal}, 2_000
      send(reader, :finish)
      assert_receive {:DOWN, ^stale_ref, :process, ^stale, :normal}, 2_000

      assert [%{digest: digest}] =
               Ash.read!(
                 Ash.Query.filter(ReconciliationObservation, window_id == ^id),
                 authorize?: false
               )

      assert digest == digest(2)
      assert %{position: 1, unresolved: 1, terminal?: true} = status(id)
    end)
  end

  test "page SQL grows linearly at twenty and forty observations after throttling" do
    measured =
      for size <- [20, 40] do
        with_window(fn id, now ->
          assert :ok =
                   FixtureReconciliation.read_page(id, now, fn _, _, _, 0 ->
                     {:rate_limited, 120}
                   end)

          assert %{position: 0, retry_at: retry_at, reason: :rate_limited} = status(id)
          read_size = :counters.new(1, [])

          reader = fn :payment, _, _, position ->
            :counters.add(read_size, 1, 1)
            first = position * 20 + 1
            last = first + 19
            next = if last == size, do: :terminal, else: position + 1
            {:ok, Enum.map(first..last, &%{"fixture_slot" => &1}), next}
          end

          {elapsed, statements} =
            count_queries(fn ->
              for offset <- 0..(div(size, 20) - 1) do
                assert :ok =
                         FixtureReconciliation.read_page(
                           id,
                           DateTime.add(retry_at, 6 * offset),
                           reader
                         )
              end
            end)

          assert :counters.get(read_size, 1) == div(size, 20)

          assert %{
                   position: position,
                   terminal?: true,
                   unresolved: ^size,
                   oldest_unresolved_at: %DateTime{}
                 } =
                   status(id)

          assert position == div(size, 20)

          IO.puts(
            "WELL235 intake workload rows=#{size} reads=#{position} SQL=#{statements} elapsed_us=#{elapsed}"
          )

          statements
        end)
      end

    assert [single, double] = measured
    assert single in 20..32
    assert double in 40..64
    assert double <= 2 * single + 2
  end

  defp count_queries(operation) do
    owner = self()
    tracer = spawn(fn -> collect_calls(owner, 0) end)
    targets = for function <- [:execute, :prepare_execute], do: {DBConnection, function, 4}

    try do
      for target <- targets, do: :erlang.trace_pattern(target, true, [:local])
      :erlang.trace(owner, true, [:call, :arity, {:tracer, tracer}])
      {elapsed, _} = :timer.tc(operation)
      message = :erlang.trace_delivered(owner)
      assert_receive {:trace_delivered, ^owner, ^message}, 2_000
      send(tracer, :report)
      assert_receive {:query_count, count}, 2_000
      {elapsed, count}
    after
      :erlang.trace(owner, false, [:call])
      for target <- targets, do: :erlang.trace_pattern(target, false, [:local])
      Process.exit(tracer, :kill)
    end
  end

  defp collect_calls(owner, count) do
    receive do
      {:trace, ^owner, :call, {DBConnection, _, 4}} -> collect_calls(owner, count + 1)
      :report -> send(owner, {:query_count, count})
    end
  end

  defp with_window(callback) do
    Sandbox.unboxed_run(Repo, fn ->
      now = DateTime.add(DateTime.utc_now(), -120)
      {:ok, window} = FixtureReconciliation.open(:payment, DateTime.add(now, -60), now, now)

      try do
        callback.(window.id, now)
      after
        Repo.query!(
          "DELETE FROM oban_jobs WHERE args -> $1 ->> $2 = $3",
          ["primary_key", "id", window.id]
        )

        uuid = Ecto.UUID.dump!(window.id)

        Repo.query!("DELETE FROM commerce_reconciliation_observations WHERE window_id = $1", [
          uuid
        ])

        Repo.query!("DELETE FROM commerce_reconciliation_windows WHERE id = $1", [uuid])
      end
    end)
  end

  defp blocked_worker(id, now, stage, result) do
    owner = self()
    handler = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(handler, @checkpoint, &__MODULE__.pause/4, {owner, stage})
    on_exit(fn -> :telemetry.detach(handler) end)

    {pid, ref} = spawn_monitor(fn -> read_at_checkpoint(id, now, result) end)

    assert_receive {:checkpoint, ^pid, ^stage}, 2_000
    {pid, ref, handler}
  end

  defp read_at_checkpoint(id, now, result) do
    Sandbox.unboxed_run(Repo, fn ->
      Process.put({__MODULE__, :pause}, true)
      FixtureReconciliation.read_page(id, now, fn _, _, _, 0 -> result end)
    end)
  end

  def pause(_name, _measurements, %{stage: stage}, {owner, stage}) do
    if Process.get({__MODULE__, :pause}) do
      send(owner, {:checkpoint, self(), stage})

      receive do
        :continue -> :ok
      end
    end
  end

  def pause(_, _, _, _), do: :ok

  defp kill({pid, ref, handler}) do
    :ok = :telemetry.detach(handler)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}, 2_000
  end

  defp recover(id, position) do
    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well235_reconciliation_restart.exs"])

    input = Jason.encode!(%{window_id: id, position: position})

    assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
             P815Port.run(program, args, input, 60_000)
  end

  defp status(id) do
    assert {:ok, status} = FixtureReconciliation.status(id)
    status
  end

  defp page(slot, next), do: {:ok, [%{"fixture_slot" => slot}], next}

  defp digest(slot),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(%{"fixture_slot" => slot}, [:deterministic]))
end
