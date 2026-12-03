defmodule NewYou.Proof.FixtureDiagnosticsTest do
  use ExUnit.Case, async: false

  alias NewYou.{Identity, Repo}
  alias NewYou.Proof.{P805, P813HoldFixture, Scenario}
  alias Ecto.Adapters.SQL.Sandbox

  @canaries %{
    token: "well238-inert.header.signature",
    password: "well238-inert-password",
    secret: "well238-inert-factor",
    proof: "well238-inert-proof"
  }

  test "a missing finance scope keeps fixture credentials out of failure diagnostics" do
    {output, log} =
      ExUnit.CaptureLog.with_log(fn ->
        diagnostic(fn ->
          P813HoldFixture.with_fixture(fn fixture ->
            assert {:ok, _session} = Identity.authorize_session(fixture.actor.credentials)
            Process.put(:well238_actor, {fixture.actor.id, fixture.actor.credentials.session_id})
            authority = Map.put(fixture.grants, :maker, @canaries)
            Map.fetch!(authority, :finance_close)
          end)
        end)
      end)

    {account_id, session_id} = Process.delete(:well238_actor)
    assert_cleaned(account_id, session_id)
    assert_safe(output, log, ["finance_close", "callback", "fixture_diagnostics_test.exs:"])
  end

  test "callback errors preserve category and source without rendering arbitrary values" do
    for {category, callback} <- [
          {"MatchError", fn -> raise MatchError, term: {:error, @canaries} end},
          {"AssertionError", fn -> assert_ok({:error, @canaries}) end},
          {"RuntimeError", fn -> raise inspect(@canaries) end},
          {"UndefinedFunctionError", fn -> raise_with_frame_arguments(:undef) end},
          {"ArgumentError", &raise_with_frame_arguments/0},
          {"ArgumentError", fn -> raise_with_frame_arguments({:badarg, @canaries}) end}
        ] do
      {output, log} =
        ExUnit.CaptureLog.with_log(fn ->
          diagnostic(fn -> P805.with_credential_fixture(callback) end)
        end)

      assert_safe(output, log, [category, "callback", "fixture_diagnostics_test.exs:"])
    end
  end

  test "an independent fixture worker fails before a crash report can render its arguments" do
    previous = Process.flag(:trap_exit, true)

    try do
      {output, log} =
        ExUnit.CaptureLog.with_log(fn ->
          diagnostic(fn ->
            P805.with_credential_fixture(fn ->
              task = P805.independent_fixture_task(&raise_with_frame_arguments/0)
              pid = task.pid
              assert {:exit, {reason, frames}} = Task.yield(task, 5_000)
              assert_receive {:EXIT, ^pid, _}
              output = Exception.format(:error, reason, frames)

              assert_safe(output, "", ["worker", "ArgumentError", "fixture_diagnostics_test.exs:"])
            end)
          end)
        end)

      assert_safe(output, log, ["fixture cleanup unconfirmed"])
      assert_safe(log, "", ["worker", "ArgumentError", "fixture_diagnostics_test.exs:"])
    after
      Process.flag(:trap_exit, previous)
    end
  end

  test "a guardian crash report retains only safe context and fixture teardown still runs" do
    {output, log} =
      ExUnit.CaptureLog.with_log(fn ->
        diagnostic(fn ->
          P805.with_credential_fixture(fn ->
            guardian = Process.get({P805, :guardian})
            monitor = Process.monitor(guardian)
            send(guardian, {:track, self(), make_ref(), :unsupported, @canaries})

            assert_receive {:DOWN, ^monitor, :process, ^guardian, {reason, frames}}, 5_000
            output = Exception.format(:error, reason, frames)
            assert_safe(output, "", ["guardian", "FunctionClauseError", "p8_05_fixture.ex:"])
          end)
        end)
      end)

    assert_safe(output, log, ["fixture cleanup unconfirmed"])
    assert_safe(log, "", ["guardian", "FunctionClauseError", "p8_05_fixture.ex:"])
    assert P805.fixture_status() == :available
  end

  test "browser failure detail accepts only the protocol's fixed codes and checkpoints" do
    for message <- [
          "proof browser failed with bounded diagnostic: #{@canaries.token}",
          "proof browser failed with bounded diagnostic: browser.evaluation; checkpoint: #{@canaries.token}"
        ] do
      output = diagnostic(fn -> P805.with_credential_fixture(fn -> raise message end) end)
      assert_safe(output, "", ["callback failed (RuntimeError)"])
      refute String.contains?(output, "checkpoint:")
    end
  end

  @recovery_canaries %{
    session: "well240-inert-session",
    bearer: "well240-inert-bearer",
    password: "well240-inert-password",
    factor: "well240-inert-factor",
    proof: "well240-inert-proof"
  }

  test "credential worker renders a bounded failure before monitor and Logger delivery" do
    scenario = Scenario.start()

    {formatter, config} = Logger.default_formatter()

    try do
      ExUnit.CaptureLog.with_log([formatter: {__MODULE__, {self(), formatter, config}}], fn ->
        {worker, monitor} =
          Scenario.spawn_credential(scenario, :recovery_worker, fn ->
            assert_ok({:error, @recovery_canaries})
          end)

        assert_receive {:DOWN, ^monitor, :process, ^worker, {error, frames}}, 5_000
        assert_receive {:formatted_crash, ^worker, log}, 5_000

        assert_recovery_diagnostic(Exception.format(:error, error, frames), [
          "worker",
          "AssertionError"
        ])

        assert_recovery_diagnostic(log, ["worker", "AssertionError"])
      end)
    after
      assert Scenario.stop(scenario) == {:error, [:worker_failed]}
    end
  end

  @doc false
  def format(event, {owner, formatter, config}) do
    rendered = formatter.format(event, config)

    case event do
      %{level: :error, meta: %{pid: pid}} ->
        send(owner, {:formatted_crash, pid, IO.chardata_to_string(rendered)})

      _ ->
        :ok
    end

    rendered
  end

  @injection_marker "WELL240_RECOVERY_OPERAND_INJECTION"
  @early_failure_marker "WELL240_RECOVERY_EARLY_CONTROL"

  if System.get_env("NEWYOU_WELL240_CHILD") in ["inject", "early_failure"] do
    @tag :well240_child
    test "child fails inside the reset versus recovery fixture" do
      NewYou.Proof.P815.reset_vs_recovery_race(fn race ->
        reject_before_recovery_injection()
        assert race.()
        inject_recovery_operand_failure()
      end)
    end

    defp reject_before_recovery_injection do
      if System.get_env("NEWYOU_WELL240_CHILD") == "early_failure" do
        IO.puts(@early_failure_marker)
        flunk("synthetic failure before Recovery operand injection")
      end
    end

    defp inject_recovery_operand_failure do
      IO.puts(@injection_marker)
      assert {:ok, _} = {:error, @recovery_canaries}
    end
  else
    @tag timeout: 120_000
    test "real Recovery failure keeps credential operands out of ExUnit subprocess output" do
      output = recovery_child_output("inject")

      assert recovery_injection_reached?(output),
             "Recovery child failed before the deliberate credential assertion"

      assert_recovery_diagnostic(output, ["P8-05 fixture callback failed (ExUnit.AssertionError)"])
    end

    @tag timeout: 120_000
    test "an earlier Recovery assertion cannot satisfy the credential disclosure proof" do
      output = recovery_child_output("early_failure")

      assert_recovery_diagnostic(output, [
        "P8-05 fixture callback failed (ExUnit.AssertionError)",
        @early_failure_marker
      ])

      refute recovery_injection_reached?(output)
      refute @injection_marker in String.split(output, "\n")
    end

    defp recovery_child_output(mode) do
      {output, status} =
        System.cmd(
          System.find_executable("mix"),
          ["test", __ENV__.file, "--only", "well240_child", "--no-compile", "--no-color"],
          env: [{"NEWYOU_WELL240_CHILD", mode}, {"MIX_ENV", "test"}],
          stderr_to_stdout: true
        )

      assert status != 0, "expected the Recovery child ExUnit test to fail"

      for detail <- ["child fails inside the reset versus recovery fixture", "Failed: 1 test"] do
        assert String.contains?(output, detail),
               "missing Recovery child failure detail: #{detail}"
      end

      output
    end

    defp recovery_injection_reached?(output) do
      @injection_marker in String.split(output, "\n") and
        String.contains?(
          output,
          "NewYou.Proof.FixtureDiagnosticsTest.inject_recovery_operand_failure/0"
        )
    end
  end

  defp assert_recovery_diagnostic(output, details) do
    for canary <- Map.values(@recovery_canaries) do
      refute String.contains?(output, canary), "Recovery diagnostic disclosed an inert marker"
    end

    for detail <- details do
      assert String.contains?(output, detail),
             "missing safe Recovery diagnostic detail: #{detail}"
    end
  end

  if System.get_env("NEWYOU_WELL238_CHILD") == "1" do
    @tag :well238_child
    test "child reports a real failing ExUnit assertion" do
      P805.with_credential_fixture(fn -> assert_ok({:error, @canaries}) end)
    end
  else
    @tag timeout: 120_000
    test "actual ExUnit subprocess output preserves failure without fixture arguments" do
      {output, status} =
        System.cmd(
          System.find_executable("mix"),
          [
            "test",
            __ENV__.file,
            "--only",
            "well238_child",
            "--no-compile",
            "--no-color"
          ],
          env: [{"NEWYOU_WELL238_CHILD", "1"}, {"MIX_ENV", "test"}],
          stderr_to_stdout: true
        )

      assert status != 0, "expected the child ExUnit test to fail"

      assert_safe(output, "", [
        "child reports a real failing ExUnit assertion",
        "Failed: 1 test",
        "AssertionError",
        "callback",
        "fixture_diagnostics_test.exs:"
      ])
    end
  end

  defp assert_ok(result), do: assert({:ok, _} = result)

  defp raise_with_frame_arguments(reason \\ %ArgumentError{}) do
    :erlang.raise(:error, reason, [
      {__MODULE__, :raise_with_frame_arguments, [@canaries],
       file: ~c"fixture_diagnostics_test.exs", line: __ENV__.line}
    ])
  end

  defp diagnostic(fun) do
    fun.()
  catch
    kind, reason -> Exception.format(kind, reason, __STACKTRACE__)
  else
    _ -> flunk("expected fixture failure")
  end

  defp assert_safe(output, log, details) do
    for {_kind, canary} <- @canaries do
      refute String.contains?(output, canary), "fixture exception disclosed an inert marker"
      refute String.contains?(log, canary), "fixture log disclosed an inert marker"
    end

    for detail <- details do
      assert String.contains?(output, detail), "missing safe diagnostic detail: #{detail}"
    end
  end

  defp assert_cleaned(account_id, session_id) do
    account = Ecto.UUID.dump!(account_id)
    session = Ecto.UUID.dump!(session_id)

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar("SELECT count(*) FROM accounts WHERE id = $1", [account]) == 0
      assert P805.scalar("SELECT count(*) FROM sessions WHERE id = $1", [session]) == 0
      assert P805.scalar("SELECT count(*) FROM tokens WHERE account_id = $1", [account]) == 0
    end)
  end
end
