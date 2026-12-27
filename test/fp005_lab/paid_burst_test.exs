if System.get_env("FP005_PAID_BURST") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.PaidBurstTest do
    @moduledoc """
    Bounded synthetic workload on two purchases in a fresh disposable database.
    Run with FP005_PAID_BURST=1 bash tools/disposable_test.sh 55687 -- mix test test/fp005_lab/paid_burst_test.exs
    Six independent workers share a ten-connection pool with the fixture and its observers.
    Percentiles measure elapsed worker time, including sandbox checkout. Queue totals cover
    only Repo events reporting queue time. These observations do not establish release capacity.
    """
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias FP005Lab.{Demo, Receipt, Workspace}
    alias NewYou.FP004Lab.{HeldRight, OrderedRace}

    setup_all do
      :ok = Demo.migrate()
      handler = {__MODULE__, make_ref()}
      :ok = :telemetry.attach(handler, [:new_you, :repo, :query], &__MODULE__.measure/4, nil)
      on_exit(fn -> :telemetry.detach(handler) end)
    end

    @tag timeout: 120_000
    test "contention never transfers a refund, plan or progress across paid subjects" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        a = Demo.start()
        b = Demo.second_purchase()

        assert {:ok, 1} = act(a, 0, "intake", %{"choice" => "a"})
        assert {:ok, 1} = act(b, 0, "intake", %{"choice" => "b"})

        assert {:ok, %{request: request}} = Workspace.view(a, :participant)

        results =
          burst(:purchase, 48, fn
            i when rem(i, 2) == 0 -> {:delivery, act(a, 1, "generate")}
            _ -> {:refund, act(b, 1, "refund")}
          end)

        assert Enum.frequencies(results) == %{
                 {:delivery, {:ok, 2}} => 1,
                 {:refund, {:ok, 2}} => 1,
                 {:delivery, {:error, :stale}} => 23,
                 {:refund, {:error, :stale}} => 23
               }

        assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
        assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
        assert {:ok, original} = Workspace.recover(a, request)
        assert {:error, :denied} = Workspace.recover(b, request)
        assert {:error, :denied} = Workspace.settle(%{b | correction: a.correction}, 2)
        settlement = burst(:settlement, 16, fn _ -> Workspace.settle(b, 2) end)
        assert Enum.frequencies(settlement) == %{{:ok, 4} => 1, {:error, :stale} => 15}
        assert {:ok, :closed} = HeldRight.observe(b.session, b.grant)

        assert {:ok,
                [
                  %{
                    kind: :component_end,
                    component: :plan,
                    source_id: purchase,
                    acknowledged_at: ack
                  }
                ]} = Ash.read(NewYou.Commerce.SyntheticCorrection, authorize?: false)

        assert purchase == b.purchase_id and not is_nil(ack)
        assert {:ok, 3} = act(a, 2, "activate")

        for {period, version} <- [{"daily", 3}, {"weekly", 4}] do
          replies =
            burst(period, 32, fn _ ->
              act(a, version, "progress", %{"period" => period, "rating" => "good"})
            end)

          assert Enum.frequencies(replies) == %{{:ok, version + 1} => 1, {:error, :stale} => 31}
        end

        reads =
          burst(:mixed_reads, 120, fn i ->
            case rem(i, 5) do
              4 ->
                match?({:ok, %{deliveries: 1, actions: 2}}, Workspace.usage(a))

              0 ->
                match?(
                  {:ok, %{days: days, entries: 2}} when length(days) == 7,
                  Workspace.view(a, :participant)
                )

              1 ->
                match?({:ok, %{status: :refunded, days: []}}, Workspace.view(b, :participant))

              2 ->
                match?({:error, _}, Workspace.view(%{a | session: b.session}, :participant))

              3 ->
                match?({:error, _}, Workspace.view(%{b | health: a.health}, :participant))
            end
          end)

        assert Enum.all?(reads)
        assert {:ok, %{deliveries: 1, actions: 2}} = Workspace.usage(a)
        assert {:ok, ^original} = Workspace.recover(a, request)
        withdraw = fn -> Workspace.command(a, :publisher, 5, %{"action" => "withdraw"}) end
        recover = fn -> Workspace.recover(a, request) end

        assert {{:ok, 6}, {:error, :denied}} =
                 OrderedRace.run(FP005Lab.WorkspaceStore, withdraw, recover)

        after_withdrawal =
          burst(:withdrawn, 32, fn _ ->
            match?({:ok, %{days: []}}, Workspace.view(a, :participant))
          end)

        assert Enum.all?(after_withdrawal)
        assert {:error, :denied} = Workspace.recover(a, request)
        assert {:ok, 1} = Ash.count(Receipt, authorize?: false)
      end)
    end

    defp act(ctx, version, action, params \\ %{}),
      do: Workspace.command(ctx, :participant, version, Map.put(params, "action", action))

    # Ecto dispatches telemetry in the querying worker. Keep counts only.
    def measure(_, measurements, _, _) do
      if stats = Process.get(__MODULE__) do
        :counters.add(stats, 1, 1)

        if is_integer(measurements[:queue_time]) do
          :counters.add(stats, 2, 1)
          :counters.add(stats, 3, measurements.queue_time)
        end
      end
    end

    defp sample(stats, fun, i) do
      Process.put(__MODULE__, stats)
      :timer.tc(fn -> Sandbox.unboxed_run(NewYou.Repo, fn -> fun.(i) end) end)
    end

    defp burst(label, count, fun) do
      stats = :counters.new(3, [:atomics])

      samples =
        1..count
        |> Task.async_stream(&sample(stats, fun, &1), max_concurrency: 6, timeout: 15_000)
        |> Enum.map(fn {:ok, sample} -> sample end)

      times = samples |> Enum.map(&elem(&1, 0)) |> Enum.sort()
      p = fn q -> Enum.at(times, ceil(q * count) - 1) end
      queries = :counters.get(stats, 1)
      assert queries > 0
      measured = :counters.get(stats, 2)

      queued =
        if measured > 0,
          do: System.convert_time_unit(:counters.get(stats, 3), :native, :microsecond),
          else: "unavailable"

      IO.puts(
        "BURST #{label} count=#{count} p95_us=#{p.(0.95)} p99_us=#{p.(0.99)} queries=#{queries} queue_samples=#{measured} queue_total_us=#{queued}"
      )

      Enum.map(samples, &elem(&1, 1))
    end
  end
end
