defmodule NewYou.Proof.FixtureConnectionTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Identity, Repo}
  alias NewYou.Proof.{FixtureFailure, P805}
  import ExUnit.CaptureLog

  test "fixture teardown survives a borrowed connection being disconnected" do
    capture_log(fn ->
      assert :callback_completed =
               P805.with_credential_fixture(fn ->
                 guardian = Process.get({P805, :guardian})

                 on_exit(fn ->
                   monitor = Process.monitor(guardian)

                   receive do
                     {:DOWN, ^monitor, :process, ^guardian, reason}
                     when reason in [:normal, :noproc] ->
                       :ok
                   after
                     5_000 -> flunk("fixture guardian did not finish recovery")
                   end
                 end)

                 input = P805.request()
                 {:ok, registration} = Identity.register(input)
                 Process.put(:disconnected_fixture_account, registration.account_id)

                 task =
                   Task.Supervisor.async_nolink(
                     NewYou.Identity.MagicLogin.RequestSupervisor,
                     fn -> Repo.query!("SELECT pg_sleep(1)", [], timeout: 25) end
                   )

                 assert {:exit, _reason} = Task.yield(task, 2_000)
                 :callback_completed
               end)
    end)

    account_id = Process.delete(:disconnected_fixture_account)

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar("SELECT count(*) FROM accounts WHERE id = $1", [
               Ecto.UUID.dump!(account_id)
             ]) == 0
    end)
  end

  test "a timed out bounded worker does not disconnect the fixture owner" do
    {{worker_pid, error}, log} =
      with_log(fn ->
        P805.with_credential_fixture(fn ->
          parent = self()
          reference = make_ref()
          {:ok, registration} = Identity.register(P805.request())
          Process.put(:isolated_worker_account, registration.account_id)
          assert %{rows: [[owner_backend]]} = Repo.query!("SELECT pg_backend_pid()")

          callback =
            NewYou.Proof.RegistrationSeam.inherit(fn ->
              assert %{rows: [[worker_backend]]} = Repo.query!("SELECT pg_backend_pid()")
              send(parent, {reference, :worker_ready, worker_backend})
              Repo.query!("SELECT pg_sleep(1)", [], timeout: 25)
            end)

          task =
            Task.Supervisor.async_nolink(NewYou.Identity.MagicLogin.RequestSupervisor, callback)

          assert_receive {^reference, :worker_ready, worker_backend}, 2_000
          refute worker_backend == owner_backend
          assert {:exit, {error, _stacktrace}} = Task.yield(task, 2_000)

          assert %{rows: [[^owner_backend]]} = Repo.query!("SELECT pg_backend_pid()")
          refute Repo.in_transaction?()
          {task.pid, error}
        end)
      end)

    # DBConnection logs the worker deadline before Postgrex cancels the query
    # and closes the socket. The worker can receive either consequence.
    worker = Regex.escape(inspect(worker_pid))

    deadline =
      ~r/client #{worker}(?: \([^\n]*\))? timed out because it queued and checked out the connection for longer than 25ms/

    assert Regex.match?(deadline, log), "DBConnection did not report the bounded worker deadline"

    case error do
      %DBConnection.ConnectionError{message: message} ->
        assert message =~ deadline or
                 String.starts_with?(
                   message,
                   "tcp recv: closed (the connection was closed by the pool,"
                 )

      %Postgrex.Error{postgres: %{code: :query_canceled}} ->
        :ok
    end

    account_id = Process.delete(:isolated_worker_account)

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar("SELECT count(*) FROM accounts WHERE id = $1", [
               Ecto.UUID.dump!(account_id)
             ]) == 0
    end)
  end

  test "an independent fixture's bounded worker owns a distinct timed-out connection" do
    {{primary, foreign, observations}, log} =
      with_log(fn ->
        P805.with_credential_fixture(fn ->
          {:ok, primary} = Identity.register(P805.request())
          primary_backend = P805.scalar("SELECT pg_backend_pid()")
          owner = self()
          cleanup_reference = make_ref()

          independent =
            P805.independent_fixture_task(fn ->
              Process.put({P805, :fixture_cleanup_hook}, fn ->
                marker_absent? = {P805, :fixture_checked_out} not in Process.get_keys()
                send(owner, {cleanup_reference, :marker_restored, marker_absent?})
              end)

              {:ok, foreign} = Identity.register(P805.request())
              foreign_backend = P805.scalar("SELECT pg_backend_pid()")

              observations = bounded_connection_observations(primary_backend, foreign_backend)

              {foreign.account_id, observations}
            end)

          {foreign, observations} = Task.await(independent, 10_000)
          assert_receive {^cleanup_reference, :marker_restored, true}

          {primary.account_id, foreign,
           Map.merge(observations, %{
             primary_survived:
               P805.scalar("SELECT pg_backend_pid()") == primary_backend and
                 not Repo.in_transaction?(),
             independent_drained: not Process.alive?(independent.pid)
           })}
        end)
      end)

    cleanup_confirmed? = P805.fixture_status() == :available

    accounts_removed? =
      Sandbox.unboxed_run(Repo, fn ->
        P805.scalar("SELECT count(*) FROM accounts WHERE id = ANY($1::uuid[])", [
          Enum.map([primary, foreign], &Ecto.UUID.dump!/1)
        ]) == 0
      end)

    assert cleanup_confirmed?, "independent fixture custody was not released"
    assert accounts_removed?, "independent fixture left tracked synthetic accounts"
    assert observations.independent_distinct, "independent fixture borrowed its primary owner"
    assert observations.worker_observed, "bounded worker did not reach its connection probe"
    assert observations.worker_drained, "bounded worker did not terminate"
    assert observations.independent_drained, "independent owner did not terminate"
    assert observations.primary_survived, "primary owner lost its original backend"
    assert observations.independent_survived, "independent owner lost its original backend"
    assert observations.worker_distinct, "bounded worker borrowed a fixture owner connection"
    assert observations.query_timed_out, "distinct bounded worker did not time out as expected"

    worker = Regex.escape(inspect(observations.worker))

    deadline =
      ~r/client #{worker}(?: \([^\n]*\))? timed out because it queued and checked out the connection for longer than 25ms/

    assert Regex.match?(deadline, log),
           "DBConnection did not report the independent worker deadline"
  end

  test "fixture checkout marker scope restores exact prior state through nesting and failure" do
    marker = {P805, :fixture_checked_out}
    absent = make_ref()
    initial = Process.get(marker, absent)

    try do
      for previous <- [absent, true, false, nil, :missing] do
        if previous === absent,
          do: Process.delete(marker),
          else: Process.put(marker, previous)

        assert :completed =
                 P805.with_fixture_checkout_marker(fn ->
                   assert Process.get(marker) == true

                   assert :nested =
                            P805.with_fixture_checkout_marker(fn ->
                              assert Process.get(marker) == true
                              :nested
                            end)

                   assert Process.get(marker) == true

                   assert_raise RuntimeError, "synthetic checkout marker failure", fn ->
                     P805.with_fixture_checkout_marker(fn ->
                       assert Process.get(marker) == true
                       raise "synthetic checkout marker failure"
                     end)
                   end

                   assert Process.get(marker) == true
                   :completed
                 end)

        assert Process.get(marker, absent) === previous

        assert_raise RuntimeError, "synthetic checkout marker failure", fn ->
          P805.with_fixture_checkout_marker(fn ->
            assert Process.get(marker) == true
            raise "synthetic checkout marker failure"
          end)
        end

        assert Process.get(marker, absent) === previous
      end
    after
      if initial === absent,
        do: Process.delete(marker),
        else: Process.put(marker, initial)
    end
  end

  defp bounded_connection_observations(primary_backend, independent_backend) do
    parent = self()
    reference = make_ref()

    # Exercise the actual request worker wrapper at the password-reset work
    # budget/response floor, retaining the existing 25ms connection deadline.
    :ok =
      NewYou.Identity.BoundedRequest.run(
        System.monotonic_time(:millisecond),
        NewYou.Identity.PasswordReset.RequestSupervisor,
        fn ->
          backend = P805.scalar("SELECT pg_backend_pid()")
          distinct? = backend != primary_backend and backend != independent_backend
          send(parent, {reference, :connected, self(), distinct?})

          # A borrowed lease is already a defect. Do not deliberately disconnect
          # either owner on the failing path.
          if distinct? do
            try do
              Repo.query!("SELECT pg_sleep(1)", [], timeout: 25)
            rescue
              error in [DBConnection.ConnectionError, Postgrex.Error] ->
                send(parent, {reference, :timeout, connection_timeout?(error)})
            end
          end
        end,
        250,
        500
      )

    {worker, distinct?} =
      receive do
        {^reference, :connected, pid, distinct?} -> {pid, distinct?}
      after
        0 -> {nil, false}
      end

    timeout? =
      receive do
        {^reference, :timeout, expected?} -> expected?
      after
        0 -> false
      end

    %{
      independent_distinct: independent_backend != primary_backend,
      worker_observed: is_pid(worker),
      worker_distinct: distinct?,
      query_timed_out: timeout?,
      worker_drained: is_pid(worker) and not Process.alive?(worker),
      independent_survived:
        P805.scalar("SELECT pg_backend_pid()") == independent_backend and
          not Repo.in_transaction?(),
      worker: worker
    }
  end

  defp connection_timeout?(%DBConnection.ConnectionError{message: message}) do
    String.contains?(message, "for longer than 25ms") or
      String.starts_with?(message, "tcp recv: closed (the connection was closed by the pool,")
  end

  defp connection_timeout?(%Postgrex.Error{postgres: %{code: :query_canceled}}), do: true
  defp connection_timeout?(_), do: false

  test "fixture guardian retries a transient teardown failure" do
    attempts = :atomics.new(1, [])
    parent = self()

    hook = fn ->
      attempt = :atomics.add_get(attempts, 1, 1)
      send(parent, {:fixture_cleanup_attempt, attempt})
      if attempt == 1, do: raise("synthetic teardown failure")
      :ok
    end

    Process.put({P805, :fixture_cleanup_hook}, hook)
    on_exit(fn -> Process.delete({P805, :fixture_cleanup_hook}) end)

    assert_raise FixtureFailure, "P8-05 fixture callback failed (RuntimeError)", fn ->
      P805.with_credential_fixture(fn ->
        projection_key = P805.analytics_projection_key()
        assert :ok = NewYou.Analytics.rebuild_p817_privacy_projection()

        assert P805.scalar(
                 "SELECT count(*) FROM p817_privacy_projections WHERE projection_key = $1",
                 [projection_key]
               ) == 1

        send(parent, {:fixture_projection_key, projection_key})
        raise "original fixture failure"
      end)
    end

    assert_receive {:fixture_cleanup_attempt, 1}, 5_000
    assert_receive {:fixture_cleanup_attempt, 2}, 5_000
    assert_receive {:fixture_projection_key, projection_key}
    assert :atomics.get(attempts, 1) == 2

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar(
               "SELECT count(*) FROM p817_privacy_projections WHERE projection_key = $1",
               [projection_key]
             ) == 0
    end)
  end

  test "persistent fixture teardown failure remains unconfirmed" do
    attempts = :atomics.new(1, [])
    parent = self()
    recoverable = :atomics.new(1, [])

    Process.put({P805, :fixture_cleanup_hook}, fn ->
      attempt = :atomics.add_get(attempts, 1, 1)
      send(parent, {:fixture_cleanup_attempt, attempt})
      if :atomics.get(recoverable, 1) == 0, do: raise("synthetic persistent teardown failure")
      :ok
    end)

    on_exit(fn -> Process.delete({P805, :fixture_cleanup_hook}) end)

    assert_raise RuntimeError, "P8-05 fixture cleanup unconfirmed", fn ->
      P805.with_credential_fixture(fn -> :callback_completed end)
    end

    assert_receive {:fixture_cleanup_attempt, 1}, 5_000
    assert_receive {:fixture_cleanup_attempt, 2}, 5_000
    assert :atomics.get(attempts, 1) == 2
    fixture = P805.fixture_status()
    assert fixture.phase == :quarantined

    assert_raise RuntimeError, "P8-05 fixture already active or quarantined", fn ->
      P805.with_credential_fixture(fn -> :unexpected end)
    end

    :atomics.put(recoverable, 1, 1)
    assert :ok = P805.reconcile_fixture(fixture.reference)
    assert P805.fixture_status() == :available
  end

  for stage <- [:configured, :sandbox_checked_out] do
    test "setup failure at #{stage} restores fixture process and environment state" do
      previous_key = Process.get({NewYou.Analytics, :p817_test_projection_key}, :missing)
      previous_secret = Application.fetch_env(:new_you, :identity_token_signing_secret)
      Process.put({NewYou.Analytics, :p817_test_projection_key}, "preexisting-test-key")
      stage = unquote(stage)

      Process.put({P805, :setup_checkpoint}, fn
        ^stage -> raise "synthetic setup failure"
        _ -> :ok
      end)

      try do
        assert_raise FixtureFailure, "P8-05 fixture setup failed (RuntimeError)", fn ->
          P805.with_credential_fixture(fn ->
            flunk("fixture callback ran after setup failure")
          end)
        end

        assert_signing_config_restored(
          Application.fetch_env(:new_you, :identity_token_signing_secret),
          previous_secret
        )

        assert Process.get({NewYou.Analytics, :p817_test_projection_key}) ==
                 "preexisting-test-key"

        assert P805.fixture_status() == :available
        refute Process.get({P805, :guardian})
        refute Process.get({P805, :fixture_checked_out})
      after
        Process.delete({P805, :setup_checkpoint})

        if previous_key == :missing do
          Process.delete({NewYou.Analytics, :p817_test_projection_key})
        else
          Process.put({NewYou.Analytics, :p817_test_projection_key}, previous_key)
        end
      end
    end
  end

  test "signing configuration mismatch renders neither operand" do
    current_canary = "inert-current-signing-configuration"
    previous_canary = "inert-previous-signing-configuration"

    failure =
      assert_raise ExUnit.AssertionError, fn ->
        assert_signing_config_restored({:ok, current_canary}, {:ok, previous_canary})
      end

    rendered = Exception.format(:error, failure, [])
    contains_operand? = String.contains?(rendered, [current_canary, previous_canary])

    refute contains_operand?, "signing configuration failure rendered a canary operand"
    assert failure.message == "fixture did not restore identity token signing configuration"
  end

  defp assert_signing_config_restored(current, previous) do
    restored? = current == previous
    assert restored?, "fixture did not restore identity token signing configuration"
  end

  test "P8-18 reports persistent fixture cleanup failure" do
    case_id = "p818.analytics_projection"

    registration =
      Enum.find(NewYou.Proof.P818Catalog.registrations(), &(&1.case_id == case_id))

    attempts = :atomics.new(1, [])
    parent = self()
    recoverable = :atomics.new(1, [])

    {case_result, cleanup} =
      NewYou.Proof.SelfTest.execute_registered_case(
        Map.put(registration.manifest, :version, "p8-18.hardening"),
        fn ->
          Process.put({P805, :fixture_cleanup_hook}, fn ->
            if :atomics.add_get(attempts, 1, 1) == 1 do
              send(parent, {
                :fixture_scope,
                P805.analytics_projection_key(),
                Process.get({P805, :operations}, [])
              })
            end

            if :atomics.get(recoverable, 1) == 0,
              do: raise("synthetic persistent teardown failure")

            :ok
          end)

          registration.callback.()
        end
      )

    assert case_result["verdict"] == "FAIL"
    assert cleanup.connections_released == false
    assert cleanup.locks_released == false

    assert_receive {:fixture_scope, projection_key, operation_ids}

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar(
               "SELECT count(*) FROM p817_privacy_projections WHERE projection_key = $1",
               [projection_key]
             ) == 1
    end)

    fixture = P805.fixture_status()
    assert fixture.phase == :quarantined
    assert fixture.projection_key == projection_key
    assert Enum.sort(fixture.operations) == Enum.sort(operation_ids)
    :atomics.put(recoverable, 1, 1)
    assert :ok = P805.reconcile_fixture(fixture.reference)
    assert P805.fixture_status() == :available

    Sandbox.unboxed_run(Repo, fn ->
      assert P805.scalar(
               "SELECT count(*) FROM p817_privacy_projections WHERE projection_key = $1",
               [projection_key]
             ) == 0

      assert P805.scalar(
               "SELECT count(*) FROM privacy_purpose_authorities WHERE source_operation_id = ANY($1::uuid[])",
               [Enum.map(operation_ids, &Ecto.UUID.dump!/1)]
             ) == 0

      assert P805.scalar(
               "SELECT count(*) FROM privacy_purpose_events WHERE source_operation_id = ANY($1::uuid[])",
               [Enum.map(operation_ids, &Ecto.UUID.dump!/1)]
             ) == 0
    end)
  end
end
