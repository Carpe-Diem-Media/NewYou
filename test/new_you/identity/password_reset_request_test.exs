defmodule NewYou.Identity.PasswordResetRequestTest do
  use ExUnit.Case, async: false
  require Ash.Query
  alias NewYou.Identity
  alias NewYou.Identity.{Account, Token}
  alias NewYou.Repo
  alias NewYou.Proof.FixtureObservation
  alias NewYou.Proof.{P805, RegistrationSeam, Scenario}
  alias Ecto.Adapters.SQL.Sandbox

  test "eligible unknown and restricted requests return one neutral padded response" do
    P805.with_fixture(fn ->
      request = P805.request()
      {:ok, result} = Identity.register(request)
      {:ok, :verified} = Identity.verify_email(result.verification_proof)

      samples =
        for email <- [request.email, "unknown@example.test", nil, "invalid"] do
          started = System.monotonic_time(:millisecond)
          assert Identity.request_password_reset(email, "af", operation()) == :ok
          System.monotonic_time(:millisecond) - started
        end

      assert Enum.min(samples) >= 490
      assert Enum.max(samples) - Enum.min(samples) < 200

      NewYou.Repo.query!("UPDATE accounts SET security_posture='held' WHERE id=$1", [
        Ecto.UUID.dump!(result.account_id)
      ])

      started = System.monotonic_time(:millisecond)
      assert Identity.request_password_reset(request.email, "af", operation()) == :ok
      assert System.monotonic_time(:millisecond) - started >= 490

      assert length(
               Token
               |> Ash.Query.filter(
                 account_id == ^result.account_id and purpose == "password_reset"
               )
               |> Ash.read!(authorize?: false)
             ) == 1
    end)
  end

  test "request cancellation rolls back proof and delivery together and the same request can retry" do
    P805.with_fixture(fn ->
      request = P805.request()
      {:ok, result} = Identity.register(request)
      {:ok, :verified} = Identity.verify_email(result.verification_proof)
      operation = operation()
      parent = self()
      reference = make_ref()
      scenario = Scenario.start()

      try do
        {requester, monitor} =
          Scenario.spawn(scenario, :reset_request, fn ->
            :ok = Sandbox.checkout(NewYou.Repo, sandbox: false)
            Process.put(RegistrationSeam, {:pause, parent, reference})

            try do
              send(
                parent,
                {reference, :result,
                 Identity.request_password_reset(request.email, "af", operation)}
              )
            after
              Sandbox.checkin(NewYou.Repo)
            end
          end)

        assert_receive {^reference, :before_commit, worker, _, _}, 1500
        worker_monitor = Process.monitor(worker)
        assert_receive {^reference, :result, :ok}, 1500
        assert_receive {:DOWN, ^worker_monitor, :process, ^worker, :killed}, 1500
        assert_receive {:DOWN, ^monitor, :process, ^requester, :normal}, 1500
        assert proof_count(operation) == 0
        assert intent_count(operation) == 0
        assert Identity.request_password_reset(request.email, "af", operation) == :ok
        assert proof_count(operation) == 1
        assert intent_count(operation) == 1
      after
        Scenario.stop(scenario)
      end
    end)
  end

  test "a held Account lock exhausts the work budget without extending the public response" do
    P805.with_fixture(fn ->
      account = account(true)
      operation = operation()
      parent = self()
      reference = make_ref()

      {locker, locker_monitor} =
        database_worker(fn ->
          Ash.transact(Account, fn ->
            Account
            |> Ash.Query.filter(id == ^account.account_id)
            |> Ash.Query.lock(:for_update)
            |> Ash.read_one!(authorize?: false)

            send(parent, {reference, :locked, P805.scalar("SELECT pg_backend_pid()")})

            receive do
              {^reference, :release} -> :ok
            after
              5_000 -> raise "Account lock proof deadline"
            end
          end)
        end)

      assert_receive {^reference, :locked, locker_backend}, 2_000

      {requester, requester_monitor} =
        database_worker(fn ->
          send(parent, {reference, :request_backend, P805.scalar("SELECT pg_backend_pid()")})
          outcome = request(account.email, operation)
          send(parent, {reference, :result, outcome})
        end)

      try do
        assert_receive {^reference, :request_backend, requester_backend}, 2_000
        assert locker_backend != requester_backend
        assert_contention(locker_backend, requester_backend)
        assert_receive {^reference, :result, {result, elapsed}}, 1_500
        assert result == :ok
        assert_response_window(elapsed)
        assert proof_count(operation) == 0
        assert intent_count_all() == 0
      after
        send(locker, {reference, :release})
        finish_worker(locker, locker_monitor)
        finish_worker(requester, requester_monitor)
      end

      {result, elapsed} = request(account.email, operation)
      assert result == :ok
      assert_response_window(elapsed)
      assert proof_count(operation) == 1
      assert intent_count_all() == 1
    end)
  end

  test "the work deadline survives death of the requesting process" do
    P805.with_fixture(fn ->
      account = account(true)
      operation = operation()
      parent = self()
      reference = make_ref()

      {requester, requester_monitor} =
        database_worker(fn ->
          Process.put(RegistrationSeam, {:pause, parent, reference})
          request(account.email, operation)
        end)

      assert_receive {^reference, :before_commit, worker, _backend, _transaction}, 1_000
      worker_monitor = Process.monitor(worker)
      Process.exit(requester, :kill)
      assert_receive {:DOWN, ^requester_monitor, :process, ^requester, :killed}, 1_000
      assert_receive {:DOWN, ^worker_monitor, :process, ^worker, :killed}, 1_000
      send(worker, {reference, :release})
      assert proof_count(operation) == 0
      assert intent_count_all() == 0

      {result, elapsed} = request(account.email, operation)
      assert result == :ok
      assert_response_window(elapsed)
      assert proof_count(operation) == 1
      assert intent_count_all() == 1
    end)
  end

  test "worker admission exhaustion remains neutral for every Account class" do
    P805.with_fixture(fn ->
      eligible = account(true)
      ineligible = account(false)

      blockers =
        for _ <- 1..32 do
          {:ok, pid} =
            Task.Supervisor.start_child(NewYou.Identity.PasswordReset.RequestSupervisor, fn ->
              receive do
                :release -> :ok
              end
            end)

          {pid, Process.monitor(pid)}
        end

      try do
        for email <- [eligible.email, ineligible.email, "unknown@example.test"] do
          {result, elapsed} = request(email, operation())
          assert result == :ok
          assert_response_window(elapsed)
        end

        assert proof_count_for_account(eligible.account_id) == 0
        assert intent_count_all() == 0
      after
        for {pid, monitor} <- blockers do
          send(pid, :release)
          finish_worker(pid, monitor)
        end
      end
    end)
  end

  test "committed request is idempotent for an unchanged operation" do
    P805.with_fixture(fn ->
      account = account(true)
      operation = operation()

      for _ <- 1..2 do
        assert {:ok, elapsed} = request(account.email, operation)
        assert_response_window(elapsed)
        assert proof_count(operation) == 1
        assert intent_count(operation) == 1
      end
    end)
  end

  defp account(verified?) do
    input = P805.request()
    {:ok, registration} = Identity.register(input)
    if verified?, do: Identity.verify_email(registration.verification_proof)
    %{email: input.email, account_id: registration.account_id}
  end

  defp request(email, operation) do
    started = System.monotonic_time(:millisecond)
    result = Identity.request_password_reset(email, "af", operation)
    {result, System.monotonic_time(:millisecond) - started}
  end

  defp assert_response_window(elapsed) do
    assert elapsed >= 500
    assert elapsed < 1_000
  end

  defp proof_count_for_account(id) do
    Token
    |> Ash.Query.filter(account_id == ^id and purpose == "password_reset")
    |> Ash.count!(authorize?: false)
  end

  defp intent_count_all do
    P805.scalar(
      "SELECT count(*) FROM message_intents WHERE role = 'password_reset' AND id = ANY($1::uuid[])",
      [FixtureObservation.ids(:intents)]
    )
  end

  defp operation do
    id = Ecto.UUID.generate()
    P805.track_operation(id)
    id
  end

  defp proof_count(id),
    do:
      P805.scalar("SELECT count(*) FROM tokens WHERE reset_request_id=$1", [Ecto.UUID.dump!(id)])

  defp intent_count(id),
    do:
      P805.scalar("SELECT count(*) FROM message_intents WHERE source_operation_id=$1", [
        Ecto.UUID.dump!(id)
      ])

  defp database_worker(callback) do
    observation = FixtureObservation.context()

    spawn_monitor(fn ->
      FixtureObservation.with_context(observation, fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        try do
          callback.()
        after
          Sandbox.checkin(Repo)
        end
      end)
    end)
  end

  defp finish_worker(pid, monitor) do
    receive do
      {:DOWN, ^monitor, :process, ^pid, :normal} ->
        :ok

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        flunk("database worker failed: #{inspect(reason)}")
    after
      3_000 ->
        Process.exit(pid, :kill)
        flunk("database worker cleanup deadline")
    end
  end

  defp assert_contention(locker, requester) do
    deadline = System.monotonic_time(:millisecond) + 1_000
    wait_for_contention(locker, requester, deadline)
  end

  defp wait_for_contention(locker, requester, deadline) do
    if P805.scalar("SELECT $1::integer = ANY(pg_blocking_pids($2))", [locker, requester]) do
      :ok
    else
      if System.monotonic_time(:millisecond) < deadline,
        do: wait_for_contention(locker, requester, deadline),
        else: flunk("request did not contend on the independently held Account lock")
    end
  end
end
