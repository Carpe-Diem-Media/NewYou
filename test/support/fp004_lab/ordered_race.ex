defmodule NewYou.FP004Lab.OrderedRace do
  @moduledoc """
  Keep the first effect uncommitted until PostgreSQL confirms the second
  transaction is waiting on it. The caller owns a third observer connection.
  """
  import ExUnit.Assertions
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  def run(resource, first, second, before_commit \\ &Function.identity/1),
    do: race(resource, first, second, &Function.identity/1, fn -> :ok end, before_commit)

  def lose_replies(resource, first, second) do
    # Drop each success inside its own worker, only after its transaction commits.
    race(resource, first, second, fn
      {:ok, _} -> :reply_lost
      {:error, _} = error -> error
    end)
  end

  def observe(resource, first, second, observe) do
    race(resource, first, second, &Function.identity/1, observe)
  end

  defp race(
         resource,
         first,
         second,
         deliver,
         observe \\ fn -> :ok end,
         before_commit \\ &Function.identity/1
       ) do
    parent = self()
    ref = make_ref()

    holder =
      transaction(resource, deliver, fn ->
        result = first.()
        send(parent, {ref, :holding, backend_pid()})

        receive do
          {^ref, :commit} -> before_commit.(result)
        after
          10_000 -> raise "experiment did not release the holder"
        end
      end)

    observe(holder, ref, parent, second, deliver, observe)
  end

  def handoff_first(first, second) do
    parent = self()
    ref = make_ref()

    holder =
      Task.async(fn ->
        first.(fn _attempt ->
          send(parent, {ref, :holding, backend_pid()})

          receive do
            {^ref, :commit} -> :ok
          after
            10_000 -> raise "experiment did not release the observer"
          end
        end)
      end)

    observe(holder, ref, parent, second, &Function.identity/1, fn -> :ok end)
  end

  # Release refuses an enclosing transaction. Pause only the releasing
  # process, just after its own successful update and before commit.
  def release_first(release, second) do
    parent = self()
    ref = make_ref()

    holder =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          handler = {__MODULE__, ref}
          config = {self(), parent, ref, backend_pid()}

          :ok =
            :telemetry.attach(
              handler,
              [:new_you, :repo, :query],
              &__MODULE__.hold_release/4,
              config
            )

          try do
            release.()
          after
            :telemetry.detach(handler)
          end
        end)
      end)

    observe(holder, ref, parent, second, &Function.identity/1, fn -> :ok end)
  end

  def hold_release(
        _,
        _,
        %{query: query, result: {:ok, %{num_rows: 1}}},
        {worker, parent, ref, backend}
      )
      when worker == self() do
    if String.starts_with?(query, ~s(UPDATE "fp004_lab_exports")) do
      send(parent, {ref, :holding, backend})

      receive do
        {^ref, :commit} -> :ok
      after
        10_000 -> :timeout
      end
    end
  end

  def hold_release(_, _, _, _), do: :ok

  defp observe(holder, ref, parent, second, deliver, observe) do
    assert_receive {^ref, :holding, blocking_pid}, 5_000

    waiter =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          send(parent, {ref, :waiting, backend_pid()})
          deliver.(second.())
        end)
      end)

    try do
      assert_receive {^ref, :waiting, waiting_pid}, 5_000
      refute waiting_pid == blocking_pid
      deadline = System.monotonic_time(:millisecond) + 5_000

      assert_blocked(blocking_pid, waiting_pid, deadline)

      refute backend_pid() in [blocking_pid, waiting_pid]
      observe.()
      send(holder.pid, {ref, :commit})
      {Task.await(holder), Task.await(waiter)}
    after
      Task.shutdown(holder, :brutal_kill)
      Task.shutdown(waiter, :brutal_kill)
    end
  end

  defp transaction(resource, deliver, effect) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        {:ok, {result}} = Ash.transact(resource, fn -> {effect.()} end)
        deliver.(result)
      end)
    end)
  end

  defp backend_pid do
    %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
    pid
  end

  # A waiting SELECT FOR UPDATE can still have a virtual transaction ID only.
  defp assert_blocked(holder, waiter, deadline) do
    %{rows: [[blocked]]} =
      Repo.query!("SELECT $1::int = ANY(pg_blocking_pids($2))", [holder, waiter])

    unless blocked do
      assert System.monotonic_time(:millisecond) < deadline, "no PostgreSQL blocking edge"
      Process.sleep(10)
      assert_blocked(holder, waiter, deadline)
    end
  end
end
