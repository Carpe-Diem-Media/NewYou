defmodule NewYou.PersistenceTest do
  # Restarting the application's only Repo must not overlap tests that hold sandbox connections.
  use ExUnit.Case, async: false

  test "Oban is restarted with its Repo instead of outliving it" do
    repo = Process.whereis(NewYou.Repo)
    oban = Oban.whereis(Oban)
    assert is_pid(repo)
    assert is_pid(oban)

    repo_ref = Process.monitor(repo)
    oban_ref = Process.monitor(oban)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(NewYou.Repo, :manual) end)

    Process.exit(repo, :kill)

    assert_receive {:DOWN, ^repo_ref, :process, ^repo, :killed}, 5_000
    assert_receive {:DOWN, ^oban_ref, :process, ^oban, :shutdown}, 5_000

    assert await_restarted(fn -> Process.whereis(NewYou.Repo) end, repo) != repo
    assert is_pid(await_restarted(fn -> supervised_pid(NewYou.Persistence, Oban) end, oban))
    assert is_pid(Process.whereis(NewYou.Supervisor))
  end

  test "an Oban child exit preserves the Repo" do
    repo = Process.whereis(NewYou.Repo)
    oban = Oban.whereis(Oban)
    assert is_pid(repo)
    assert is_pid(oban)

    :ok = Supervisor.stop(oban, :shutdown)

    assert is_pid(await_restarted(fn -> supervised_pid(NewYou.Persistence, Oban) end, oban))
    assert Process.whereis(NewYou.Repo) == repo
  end

  test "repeated Repo failures exhaust the group budget and escalate without stopping the application" do
    root = Process.whereis(NewYou.Supervisor)
    telemetry = Process.whereis(NewYouWeb.Telemetry)
    persistence = Process.whereis(NewYou.Persistence)
    assert is_pid(persistence)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(NewYou.Repo, :manual) end)

    # Let restart accounting from the other tests expire before injecting four faults.
    # OTP timestamps restarts in whole seconds and includes the boundary second.
    Process.sleep(6_000)

    # Repeated failures exceed the group's restart budget of three restarts in five seconds.
    group_ref = Process.monitor(persistence)
    kill_repo_repeatedly(4, nil)
    assert_receive {:DOWN, ^group_ref, :process, ^persistence, :shutdown}, 5_000

    escalated = await_restarted(fn -> supervised_pid(root, NewYou.Persistence) end, persistence)

    children = Supervisor.which_children(escalated)
    assert {NewYou.Repo, repo, :supervisor, _} = List.keyfind(children, NewYou.Repo, 0)
    assert {Oban, oban, :supervisor, _} = List.keyfind(children, Oban, 0)
    assert is_pid(repo)
    assert is_pid(oban)

    [group_ref, repo_ref, oban_ref] =
      monitors =
      Enum.map([escalated, repo, oban], &Process.monitor/1)

    # Observe a full restart-intensity window after escalation.
    receive do
      {:DOWN, monitor, :process, pid, reason}
      when monitor in [group_ref, repo_ref, oban_ref] ->
        flunk("persistence process #{inspect(pid)} exited after recovery: #{inspect(reason)}")
    after
      5_000 -> :ok
    end

    Enum.each(monitors, &Process.demonitor(&1, [:flush]))

    assert Process.whereis(NewYou.Supervisor) == root
    assert Process.whereis(NewYouWeb.Telemetry) == telemetry
    assert Process.whereis(NewYou.Persistence) == escalated
    assert %{rows: [[1]]} = NewYou.Repo.query!("SELECT 1", [], log: false)
  end

  defp kill_repo_repeatedly(0, _previous), do: :ok

  defp kill_repo_repeatedly(count, previous) do
    repo = await_restarted(fn -> supervised_pid(NewYou.Persistence, NewYou.Repo) end, previous)
    Process.exit(repo, :kill)
    kill_repo_repeatedly(count - 1, repo)
  end

  defp supervised_pid(supervisor, child) do
    case List.keyfind(Supervisor.which_children(supervisor), child, 0) do
      {^child, pid, _, _} when is_pid(pid) -> pid
      _ -> nil
    end
  end

  defp await_restarted(lookup, previous, attempts \\ 500) do
    case lookup.() do
      pid when is_pid(pid) and pid != previous ->
        pid

      _other when attempts > 0 ->
        Process.sleep(10)
        await_restarted(lookup, previous, attempts - 1)

      other ->
        flunk(
          "expected a live process other than #{inspect(previous)}, last lookup returned #{inspect(other)}"
        )
    end
  end
end
