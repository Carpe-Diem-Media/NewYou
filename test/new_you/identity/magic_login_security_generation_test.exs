defmodule NewYou.Identity.MagicLoginSecurityGenerationTest do
  use ExUnit.Case, async: false

  import NewYou.Proof.MagicCases
  require Ash.Query
  alias NewYou.Identity
  alias NewYou.Proof.{P805, P813HoldFixture, RecoverySeam, RecoveryScenarios}

  test "grant revocation invalidates the subject's outstanding proof" do
    P813HoldFixture.with_fixture(fn f ->
      account = P805.account!(f.actor.id)
      proof = request_current_proof(account.email, account.id, operation())
      bearer = delivery!(proof, account.email, "af")
      sessions = session_count(account.id)

      assert {:ok, _} =
               Ash.update(
                 f.grants.place,
                 %{actor_id: f.approver.id, reason_code: :security_review},
                 action: :revoke,
                 authorize?: false
               )

      assert P805.account!(account.id).security_version > account.security_version
      assert delivery_rejected?(proof.jti, account.email, "af")
      assert consume(bearer) == :denied
      assert session_count(account.id) == sessions
    end)
  end

  test "generation invalidation permanently closes the queued magic-login intent" do
    P813HoldFixture.with_fixture(fn f ->
      account = P805.account!(f.actor.id)
      op = operation()
      _proof = request_current_proof(account.email, account.id, op)
      [intent] = Enum.filter(P805.intents(op), &(&1.role == :magic_login))
      assert intent.dispatch_disposition != :closed
      provider_calls = :counters.new(1, [])

      Process.put(:p810_provider, fn _attempt, _payload ->
        :counters.add(provider_calls, 1, 1)
        :accepted
      end)

      try do
        assert {:ok, _} =
                 Ash.update(
                   f.grants.place,
                   %{actor_id: f.approver.id, reason_code: :security_review},
                   action: :revoke,
                   authorize?: false
                 )

        assert P805.account!(account.id).security_version > account.security_version

        assert {:ok, :source_invalid} = NewYou.Communications.execute(intent.id)
        closed = Ash.get!(NewYou.Communications.MessageIntent, intent.id, authorize?: false)
        assert closed.dispatch_disposition == :closed
        assert closed.terminal_reason == "source_invalid"
        assert delivery_attempts(intent) == []
        assert protected_envelopes(intent) == []

        assert {:ok, :closed} = NewYou.Communications.execute(intent.id)
        assert delivery_attempts(intent) == []
        assert :counters.get(provider_calls, 1) == 0
      after
        Process.delete(:p810_provider)
      end
    end)
  end

  defp delivery_attempts(intent) do
    NewYou.Communications.DeliveryAttempt
    |> Ash.Query.filter(message_intent_id == ^intent.id)
    |> Ash.read!(authorize?: false)
  end

  defp protected_envelopes(intent) do
    NewYou.Communications.ProtectedEnvelope
    |> Ash.Query.filter(message_intent_id == ^intent.id)
    |> Ash.read!(authorize?: false)
  end

  test "legacy v1 binding is rejected for an otherwise unchanged account" do
    P813HoldFixture.with_fixture(fn f ->
      account = P805.account!(f.target.id)
      proof = request_current_proof(account.email, account.id, operation())
      bearer = delivery!(proof, account.email, "af")
      sessions = session_count(account.id)

      {:ok, {module, opts}} =
        AshAuthentication.Info.authentication_tokens_signing_secret(NewYou.Identity.Account)

      {:ok, secret} =
        AshAuthentication.Secret.secret_for(
          module,
          [:authentication, :tokens, :signing_secret],
          NewYou.Identity.Account,
          opts,
          %{}
        )

      binding =
        :crypto.mac(
          :hmac,
          :sha256,
          secret,
          :erlang.term_to_binary(
            {"magic-login-account:v1",
             AshAuthentication.Info.authentication_tokens_signing_algorithm!(
               NewYou.Identity.Account
             ), account.id, account.email, account.hashed_password, account.email_verified?,
             account.credential_status, account.account_status, account.security_posture},
            [:deterministic]
          )
        )

      NewYou.Repo.query!("UPDATE tokens SET magic_account_binding = $1 WHERE jti = $2", [
        binding,
        proof.jti
      ])

      assert delivery_rejected?(proof.jti, account.email, "af")
      assert consume(bearer) == :denied
      assert session_count(account.id) == sessions
    end)
  end

  test "password replacement invalidates an outstanding proof" do
    P813HoldFixture.with_fixture(fn f ->
      member = f.target
      account = P805.account!(member.id)
      proof = request_current_proof(account.email, member.id, operation())
      bearer = delivery!(proof, account.email, "af")
      sessions = session_count(member.id)
      assert :ok = Identity.request_password_reset(account.email, "af", operation())
      reset = NewYou.Proof.ResetCases.current_proof(member.id)
      assert {:ok, reset_bearer} = NewYou.Proof.ResetCases.delivery(reset, account.email)
      assert {:ok, :reset} = NewYou.Proof.ResetCases.reset(reset_bearer)
      replaced = P805.account!(member.id)
      assert replaced.credential_version > account.credential_version
      assert replaced.security_version > account.security_version
      assert delivery_rejected?(proof.jti, account.email, "af")
      assert consume(bearer) == :denied
      assert session_count(member.id) == sessions
    end)
  end

  test "MFA enrollment and confirmation each invalidate current proofs" do
    P813HoldFixture.with_fixture(fn _f ->
      member = P813HoldFixture.member()
      account = P805.account!(member.id)
      first = request_current_proof(account.email, member.id, operation())
      first_bearer = delivery!(first, account.email, "af")
      sessions = session_count(member.id)

      assert {:ok, %{secret: secret}} =
               Identity.enroll_privileged_mfa(member.credentials, member.password)

      pending = P805.account!(member.id)
      assert pending.security_version > account.security_version
      assert delivery_rejected?(first.jti, account.email, "af")
      assert consume(first_bearer) == :denied
      second = request_current_proof(account.email, member.id, operation())
      second_bearer = delivery!(second, account.email, "af")

      # Pin the validator clock so password verification cannot cross a TOTP boundary.
      captured = NewYou.Proof.PrivilegedAccessSeam.timestamp()
      Process.put(NewYou.Proof.PrivilegedAccessSeam, captured)

      try do
        assert {:ok, :ok} =
                 Identity.confirm_privileged_mfa(
                   member.credentials,
                   member.password,
                   NimbleTOTP.verification_code(secret, time: captured)
                 )
      after
        Process.delete(NewYou.Proof.PrivilegedAccessSeam)
      end

      assert P805.account!(member.id).security_version > pending.security_version
      assert delivery_rejected?(second.jti, account.email, "af")
      assert consume(second_bearer) == :denied
      assert session_count(member.id) == sessions
    end)
  end

  for reason <- [:security_review, :suspected_compromise] do
    test "security hold and release permanently invalidate a proof for #{reason}" do
      P813HoldFixture.with_fixture(fn f ->
        email = P805.account!(f.target.id).email
        original_op = operation()
        proof = request_current_proof(email, f.target.id, original_op)
        bearer = delivery!(proof, email, "af")
        sessions = session_count(f.target.id)
        assert {:ok, :ok} = P813HoldFixture.step_up(f.actor, :place_security_hold)
        request = %{P813HoldFixture.request(f, :place, 0) | reason_code: unquote(reason)}
        assert {:ok, %{status: :held}} = Identity.place_security_hold(request)
        assert delivery_rejected?(proof.jti, email, "af")
        assert consume(bearer) == :denied
        assert {:ok, :ok} = P813HoldFixture.step_up(f.reviewer, :review_security_hold)

        assert {:ok, %{status: :reviewed}} =
                 Identity.review_security_hold(P813HoldFixture.request(f, :review, 1))

        assert {:ok, :ok} = P813HoldFixture.step_up(f.actor, :release_security_hold)

        assert {:ok, %{status: :released}} =
                 Identity.release_security_hold(P813HoldFixture.request(f, :release, 1))

        tokens = token_count_for_operation(original_op)
        intents = length(P805.intents(original_op))
        stored = magic_proof_snapshot(proof.jti)
        assert :ok = Identity.request_magic_login(email, "af", original_op)
        assert token_count_for_operation(original_op) == tokens
        assert magic_proof_snapshot(proof.jti) == stored
        assert length(P805.intents(original_op)) == intents
        assert delivery_rejected?(proof.jti, email, "af")
        assert consume(bearer) == :denied
        assert session_count(f.target.id) == sessions
        fresh = request_current_proof(email, f.target.id, operation())
        fresh_bearer = delivery!(fresh, email, "af")
        assert consume(fresh_bearer) == :accepted
        assert consume(fresh_bearer) == :denied
      end)
    end
  end

  test "recovery hold and governed release permanently invalidate a proof" do
    P813HoldFixture.with_fixture(fn f ->
      request = P805.request()
      {:ok, registered} = Identity.register(request)
      recovery_op = operation()
      assert :ok = RecoverySeam.isolated_fixture_request(request.email, recovery_op)
      assert {:ok, :verified} = Identity.verify_email(registered.verification_proof)
      assert :ok = RecoverySeam.isolated_fixture_request(request.email, recovery_op)
      assert {:ok, [recovery]} = RecoveryScenarios.cases(registered.account_id)
      assert {:ok, recovery_bearer} = RecoveryScenarios.delivery(recovery, request.email)
      proof = request_current_proof(request.email, registered.account_id, operation())
      bearer = delivery!(proof, request.email, "af")
      sessions = session_count(registered.account_id)
      assert {:ok, :accepted} = Identity.submit_recovery_proof(recovery_bearer, operation())
      account = P805.account!(registered.account_id)
      assert account.security_posture == :held
      target = %{id: account.id}
      review = P813HoldFixture.grant(f.reviewer, target, f.approver, :security_hold_review)
      release = P813HoldFixture.grant(f.actor, target, f.approver, :security_hold_release)
      fixture = %{f | target: target, grants: %{f.grants | review: review, release: release}}
      assert {:ok, :ok} = P813HoldFixture.step_up(f.reviewer, :review_security_hold)

      assert {:ok, %{status: :reviewed}} =
               Identity.review_security_hold(
                 P813HoldFixture.request(fixture, :review, account.hold_version)
               )

      assert {:ok, :ok} = P813HoldFixture.step_up(f.actor, :release_security_hold)

      assert {:ok, %{status: :released}} =
               Identity.release_security_hold(
                 P813HoldFixture.request(fixture, :release, account.hold_version)
               )

      assert P805.account!(account.id).security_posture == :normal
      assert delivery_rejected?(proof.jti, request.email, "af")
      assert consume(bearer) == :denied
      assert session_count(account.id) == sessions
    end)
  end
end
