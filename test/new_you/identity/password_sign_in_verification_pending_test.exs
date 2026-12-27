defmodule NewYou.Identity.PasswordSignInVerificationPendingTest do
  @moduledoc "WELL-329: bounded verification-pending outcome for password sign-in."
  use ExUnit.Case, async: false

  alias NewYou.Identity
  alias NewYou.Proof.P805

  defp counts(account_id) do
    {P805.scalar("SELECT count(*) FROM tokens WHERE account_id = $1", [account_id]),
     P805.scalar("SELECT count(*) FROM sessions WHERE account_id = $1", [account_id])}
  end

  defp registered do
    request = P805.request()
    {:ok, registration} = Identity.register(request)
    {request, registration, Ecto.UUID.dump!(registration.account_id)}
  end

  test "correct password on an otherwise eligible unverified Account is verification pending" do
    P805.with_fixture(fn ->
      {request, _registration, account_id} = registered()
      before = counts(account_id)

      assert {:error, :verification_pending} =
               Identity.sign_in_with_password(request.email, request.password)

      assert {:error, :verification_pending} =
               Identity.sign_in_with_password(
                 String.replace(request.email, "@example.test", "@EXAMPLE.TEST"),
                 request.password
               )

      # No Session, Token or verification state change is created by the attempt.
      assert counts(account_id) == before

      assert P805.scalar(~s(SELECT "email_verified?" FROM accounts WHERE id = $1), [account_id]) ==
               false

      # The generic interface used by other callers still collapses every failure.
      assert {:error, :authentication_unavailable} =
               Identity.authenticate_password(request.email, request.password)
    end)
  end

  test "unknown, wrong, malformed and restricted attempts stay non-enumerating" do
    P805.with_fixture(fn ->
      {request, _registration, account_id} = registered()
      unknown = P805.request()

      for {email, password} <- [
            {unknown.email, unknown.password},
            {request.email, request.password <> "x"},
            {"not-an-email", request.password},
            {request.email, nil},
            {request.email, String.duplicate("a", 1025)}
          ] do
        assert {:error, :authentication_unavailable} =
                 Identity.sign_in_with_password(email, password)
      end

      for {column, value} <- [
            {"security_posture", "held"},
            {"account_status", "closed_recoverable"},
            {"credential_status", "revoked"}
          ] do
        original = P805.scalar("SELECT #{column}::text FROM accounts WHERE id = $1", [account_id])
        set_column(account_id, column, value)

        assert {:error, :authentication_unavailable} =
                 Identity.sign_in_with_password(request.email, request.password),
               "#{column}=#{value} must not reveal pending verification"

        set_column(account_id, column, original)
      end

      assert {:error, :verification_pending} =
               Identity.sign_in_with_password(request.email, request.password)
    end)
  end

  test "verified Accounts still sign in normally through the pending-aware interface" do
    P805.with_fixture(fn ->
      {request, registration, _account_id} = registered()
      {:ok, :verified} = Identity.verify_email(registration.verification_proof)

      assert {:ok, credentials} = Identity.sign_in_with_password(request.email, request.password)
      assert {:ok, %{account_id: id}} = Identity.authorize_session(credentials)
      assert id == registration.account_id
    end)
  end

  test "verification committed while sign-in waits for the Account lock issues exactly one Session" do
    P805.with_fixture(fn ->
      {request, registration, account_id} = registered()
      assert {_, 0} = counts(account_id)

      result =
        race(request, account_id, fn ->
          assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
          assert {_, 0} = counts(account_id)
        end)

      assert result == :issued
      assert {_, 1} = counts(account_id)
    end)
  end

  for {name, mutation} <- [
        hold: "UPDATE accounts SET security_posture = 'held' WHERE id = $1",
        credential: "UPDATE accounts SET hashed_password = hashed_password || 'x' WHERE id = $1",
        email: "UPDATE accounts SET email = 'changed-' || email WHERE id = $1"
      ] do
    test "a concurrent #{name} change while waiting for the Account lock fails generic" do
      P805.with_fixture(fn ->
        {request, _registration, account_id} = registered()
        before = counts(account_id)

        assert race(request, account_id, fn ->
                 NewYou.Repo.query!(unquote(mutation), [account_id])
               end) ==
                 {:error, :authentication_unavailable}

        assert counts(account_id) == before
      end)
    end
  end

  defp set_column(account_id, column, value) do
    NewYou.Repo.query!(
      "UPDATE accounts SET #{column} = $2::text::#{type(column)} WHERE id = $1",
      [account_id, value]
    )
  end

  defp type(column) do
    P805.scalar(
      "SELECT format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'accounts'::regclass AND attname = $1",
      [column]
    )
  end

  defp race(request, account_id, mutation) do
    parent = self()
    reference = make_ref()
    scenario = NewYou.Proof.Scenario.start()

    try do
      {:ok, monitor} =
        NewYou.Repo.transaction(fn ->
          NewYou.Repo.query!("SELECT id FROM accounts WHERE id = $1 FOR UPDATE", [account_id])
          holder_backend = P805.scalar("SELECT pg_backend_pid()")

          {_worker, monitor} =
            NewYou.Proof.Scenario.spawn(scenario, :pending_sign_in_race, fn ->
              :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

              try do
                send(parent, {reference, :backend, P805.scalar("SELECT pg_backend_pid()")})
                result = Identity.sign_in_with_password(request.email, request.password)
                # Send only the decision shape, never a bearer, back to the test process.
                send(parent, {reference, :result, sanitize(result)})
              after
                Ecto.Adapters.SQL.Sandbox.checkin(NewYou.Repo)
              end
            end)

          assert_receive {^reference, :backend, login_backend}, 5_000

          assert await_account_lock(
                   holder_backend,
                   login_backend,
                   System.monotonic_time(:millisecond) + 10_000
                 )

          mutation.()
          monitor
        end)

      assert_receive {^reference, :result, result}, 5_000
      assert_receive {:DOWN, ^monitor, :process, _, :normal}, 5_000
      result
    after
      assert :ok = NewYou.Proof.Scenario.stop(scenario)
    end
  end

  defp sanitize({:ok, _credentials}), do: :issued
  defp sanitize(other), do: other

  defp await_account_lock(holder, login, deadline) do
    case NewYou.Repo.query!("SELECT $1 = ANY(pg_blocking_pids($2))", [holder, login]).rows do
      [[true]] ->
        true

      _ ->
        System.monotonic_time(:millisecond) < deadline and
          await_account_lock(holder, login, deadline)
    end
  end
end
