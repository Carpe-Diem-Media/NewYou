defmodule NewYou.Identity.PrivilegedAccess do
  @moduledoc false

  require Ash.Query

  alias AshAuthentication.{Argon2Provider, Jwt}
  alias NewYou.Audit
  @pricing_test_enabled Mix.env() == :test

  alias NewYou.Identity.{Account, IdentityGrant, Session, Token}

  @purposes [
              :place_security_hold,
              :review_security_hold,
              :release_security_hold,
              :review_reconciliation,
              :apply_reconciliation,
              :change_primary_email,
              :approve_manual_recovery,
              :complete_manual_recovery,
              :lookup_identity
            ] ++
              if(Mix.env() == :test,
                do: [:commercial_case, :pricing, :assessment_review],
                else: []
              )
  @typep capability ::
           :place_security_hold
           | :review_security_hold
           | :release_security_hold
           | :review_reconciliation
           | :apply_reconciliation
           | :change_primary_email
           | :approve_manual_recovery
           | :complete_manual_recovery
           | :lookup_identity
           | :commercial_case
           | :pricing
           | :assessment_review
  @typep authority :: %{
           actor: Account.t(),
           target: Account.t(),
           session: Session.t(),
           grant: IdentityGrant.t(),
           accounts: %{optional(Ecto.UUID.t()) => Account.t()}
         }

  @pricing_approval_scopes %{
    pricing_read: :approve_pricing_read,
    pricing_draft: :approve_pricing_draft,
    pricing_approve: :approve_pricing_approve,
    pricing_allocation_approve: :approve_pricing_allocation_approve,
    pricing_withdraw: :approve_pricing_withdraw
  }

  @step_up_seconds 5 * 60
  @max_failed_codes 5
  @cooldown_seconds 15 * 60

  defmacrop totp_timestamp do
    if Mix.env() == :test do
      quote do: NewYou.Proof.PrivilegedAccessSeam.timestamp()
    else
      quote do: System.os_time(:second)
    end
  end

  def enroll_mfa(credentials, password) do
    case transact_session(credentials, fn account, _token, _session ->
           enroll_locked(account, password)
         end) do
      {:ok, {:ok, secret}} -> {:ok, %{secret: secret}}
      _ -> unavailable()
    end
  end

  def confirm_mfa(credentials, password, code) do
    with true <- valid_code_shape?(code),
         {:ok, result} <-
           transact_session(credentials, fn account, _token, session ->
             confirm_locked(account, session, password, code)
           end) do
      if result == :ok, do: {:ok, :ok}, else: unavailable()
    else
      _ -> unavailable()
    end
  end

  if Mix.env() == :test do
    def step_up(credentials, password, code, purpose)
        when purpose in [:studio_authoring, :studio_management] do
      alias NewYou.Audit.StudioEvent
      actor = authenticated_actor_id(credentials)

      with true <- NewYou.Identity.Studio.enabled?(),
           true <- valid_code_shape?(code),
           {:ok, event} <- StudioEvent.start(purpose, actor, nil, nil, nil) do
        result = elevate_studio(event, credentials, password, code, purpose)

        if result == {:ok, :ok} do
          result
        else
          studio_denial(event)
        end
      else
        _ -> unavailable()
      end
    end
  end

  def step_up(credentials, password, code, purpose) do
    with true <- purpose in @purposes,
         true <- valid_code_shape?(code),
         {:ok, result} <-
           transact_session(credentials, fn account, _token, session ->
             step_up_locked(account, session, password, code, purpose)
           end) do
      if result == :ok, do: {:ok, :ok}, else: unavailable()
    else
      _ -> unavailable()
    end
  end

  @doc false
  @spec authorize_locked(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          capability()
        ) ::
          {:ok, authority()} | {:error, :privileged_access_unavailable}
  def authorize_locked(credentials, grant_id, target_id, capability)
      when capability in @purposes do
    authorize_locked(credentials, grant_id, target_id, capability, [])
  end

  def authorize_locked(_, _, _, _), do: unavailable()

  @doc false
  # The caller owns the transaction. Lock all participating Accounts before
  # checking current Token, Session, step-up and scoped grant authority.
  @spec authorize_locked(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          capability(),
          [Ecto.UUID.t()]
        ) ::
          {:ok, authority()} | {:error, :privileged_access_unavailable}
  def authorize_locked(credentials, grant_id, target_id, capability, additional_account_ids)
      when capability in @purposes and is_list(additional_account_ids) do
    with true <- Ash.DataLayer.in_transaction?(Account),
         {:ok, claims} <- verified_claims(credentials),
         {:ok, actor_id} <- account_id_from_subject(claims["sub"]),
         {:ok, accounts} <- lock_accounts([actor_id, target_id | additional_account_ids]),
         actor <- Map.fetch!(accounts, actor_id),
         target <- Map.fetch!(accounts, target_id),
         {:ok, %{session: session, token: token}} <-
           lock_session_after_account(credentials, actor, claims["sub"], claims["jti"]),
         {:ok, grant} <- lock_grant(grant_id),
         true <-
           capability not in [:pricing, :assessment_review] or session_current?(session, token),
         true <- valid_step_up?(session, actor, capability),
         true <- valid_grant?(grant, actor, target, capability),
         {:ok, %{"sub" => subject, "jti" => jti}, Account} <-
           Jwt.verify(credentials.token, Account),
         true <- subject == AshAuthentication.user_to_subject(actor),
         true <- jti == token.jti do
      {:ok, %{actor: actor, target: target, session: session, grant: grant, accounts: accounts}}
    else
      _ -> unavailable()
    end
  end

  def authorize_locked(_, _, _, _, _), do: unavailable()

  @doc false
  # Recheck the recorded reviewer against current authority inside the caller's
  # transaction. The caller must already hold the participating Account locks.
  def authorize_recorded_locked(review, target_id, capability, actor)
      when is_map(review) and capability in @purposes do
    with true <- Ash.DataLayer.in_transaction?(Account),
         true <- is_map(actor) and actor.id == review["reviewer_id"],
         true <- eligible?(actor),
         {:ok, [session]} <- lock_recorded_session(review["session_id"], actor.id),
         {:ok, [token]} <- lock_user_token(session.token_jti, actor.id),
         true <- token.purpose == "user" and before?(token.expires_at),
         true <- before?(session.expires_at) and before?(session.idle_expires_at),
         true <- not_revoked?(token.jti),
         {:ok, grant} <- lock_grant(review["grant_id"]),
         true <- grant.version == review["grant_version"],
         true <- actor.mfa_version == review["mfa_version"],
         true <- actor.security_version == review["security_version"],
         true <- valid_step_up?(session, actor, capability),
         {:ok, target} <-
           Account |> Ash.Query.filter(id == ^target_id) |> Ash.read_one(authorize?: false),
         true <- valid_grant?(grant, actor, target, capability) do
      {:ok,
       %{
         actor: actor,
         target: target,
         session: session,
         token: token,
         grant: grant,
         review: review
       }}
    else
      _ -> unavailable()
    end
  end

  def authorize_recorded_locked(_, _, _, _), do: unavailable()

  @doc false
  def authenticated_actor_id(credentials) do
    case Ash.transact([Account, Token, Session], fn -> lock_current_session(credentials) end) do
      {:ok, {:ok, %{actor: actor}}} -> actor.id
      _ -> nil
    end
  end

  if Mix.env() == :test do
    defp studio_denial(event) do
      case NewYou.Audit.StudioEvent.deny(event) do
        :ok -> unavailable()
        error -> error
      end
    end

    defp elevate_studio(event, credentials, password, code, purpose) do
      transact_session(credentials, fn account, token, session ->
        with true <- staff_current?(session),
             :ok <- step_up_locked(account, session, password, code, purpose) do
          confirm_studio_step_up(event, credentials, session, token)
        else
          false -> {:error, :unavailable}
          failure -> failure
        end
      end)
    end

    defp confirm_studio_step_up(event, credentials, session, token) do
      with :ok <- NewYou.Audit.StudioEvent.record(event, :succeeded),
           true <- session_current?(session, token),
           {:ok, _} <- studio_session(credentials, event.operation) do
        :ok
      else
        _ -> {:error, :unavailable}
      end
    end

    # Synthetic staff sessions are shorter than the participant 30-minute idle / 24-hour absolute limits.
    defp staff_current?(session) do
      now = NewYou.Identity.Studio.now()

      NewYou.Identity.Studio.enabled?() and
        DateTime.before?(now, DateTime.add(session.last_seen_at, 900)) and
        DateTime.before?(now, DateTime.add(session.created_at, 3600))
    end

    @doc false
    def studio_session(credentials, purpose)
        when purpose in [:studio_management, :studio_authoring] do
      with true <- Ash.DataLayer.in_transaction?(Account),
           {:ok, %{actor: actor, session: session}} <- lock_current_session(credentials),
           true <- staff_current?(session) and valid_step_up?(session, actor, purpose) do
        {:ok, actor.id}
      else
        _ -> unavailable()
      end
    end

    @doc false
    def assessment_scopes(credentials) do
      case authenticated_actor_id(credentials) do
        actor when is_binary(actor) ->
          scopes = [:author, :methodology, :content, :en, :af, :editorial, :publish]

          grants =
            IdentityGrant
            |> Ash.Query.filter(
              subject_account_id == ^actor and state == :active and scope in ^scopes
            )
            |> Ash.Query.sort(:id)
            |> Ash.Query.limit(16)
            |> Ash.read!(authorize?: false)

          for grant <- grants,
              key = %{grant_id: grant.id, author_id: grant.target_account_id, scope: grant.scope},
              access = Map.put(key, :credentials, credentials),
              {:ok, {:ok, _}} <- [
                Ash.transact(Account, fn -> assessment_authority(access, :inspect, []) end)
              ] do
            key
          end

        _ ->
          []
      end
    end

    @doc false
    def assessment_authority(access), do: assessment_authority(access, :review, [])

    # Include all immutable decision actors in the same ordered Account lock
    # set as the caller, before session or grant locks. Only the invoking
    # publisher needs a current session. Narrowing requires no target consent.
    def assessment_authority(
          %{credentials: credentials, grant_id: grant_id, author_id: author_id},
          stage,
          reviewer_ids
        ) do
      with {:ok, %{target: author, grant: grant, actor: actor, accounts: accounts}} <-
             authorize_locked(credentials, grant_id, author_id, :assessment_review, reviewer_ids),
           true <-
             eligible?(author) or
               (grant.scope == :publish and stage in [:retired, :withdrawn, :inspect]) do
        auth = %{
          actor_id: actor.id,
          author_id: author.id,
          scope: grant.scope,
          grant_id: grant.id,
          grant_version: grant.version
        }

        if stage in [:published, :inspect],
          do: {:ok, Map.put(auth, :accounts, eligible_accounts(accounts))},
          else: {:ok, auth}
      else
        _ -> unavailable()
      end
    end

    @doc false
    def lock_assessment_stream(ids) do
      with true <- Ash.DataLayer.in_transaction?(Account),
           {:ok, accounts} <- lock_accounts(ids) do
        {:ok, eligible_accounts(accounts)}
      else
        _ -> unavailable()
      end
    end

    # Keep Account data inside Identity. Only eligible, locked IDs can
    # support a recorded decision in this transaction.
    defp eligible_accounts(accounts) do
      for {id, account} <- accounts,
          eligible?(account),
          into: %{},
          do: {id, Map.take(account, [:id])}
    end

    @doc false
    def current_assessment_grants?(decisions, accounts) do
      # Evaluate time only after the last lock wait, including when an earlier
      # delegation expires while another grant is being revoked.
      ids = Enum.map(decisions, & &1.grant_id)

      query =
        IdentityGrant
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.sort(:id)
        |> Ash.Query.lock(:for_update)

      with true <- Ash.DataLayer.in_transaction?(Account),
           {:ok, grants} <- Ash.read(query, authorize?: false) do
        by_id = Map.new(grants, &{&1.id, &1})

        Enum.all?(decisions, &current_decision?(&1, by_id, accounts))
      else
        _ -> false
      end
    end

    defp current_decision?(decision, grants, accounts) do
      with %{id: _} = actor <- accounts[decision.actor_id],
           %{id: _} = author <- accounts[decision.author_id],
           %IdentityGrant{} = grant <- grants[decision.grant_id] do
        grant.version == decision.grant_version and
          grant.scope == decision.scope and valid_grant?(grant, actor, author, :assessment_review)
      else
        _ -> false
      end
    end

    # The author account is already locked by authorize_locked. Replacing a
    # delegation cannot make a subject created under a revoked grant current.
    def current_authorship?(id, version, author_id) do
      case lock_grant(id) do
        {:ok, %{version: ^version, scope: :author} = grant} ->
          valid_grant?(grant, %{id: author_id}, %{id: author_id}, :assessment_review)

        _ ->
          false
      end
    end
  end

  @doc false
  def authorize_pricing_locked(credentials, scope) do
    with true <- @pricing_test_enabled,
         true <- Ash.DataLayer.in_transaction?(Account),
         {:ok, %{actor: actor, session: session, token: token}} <-
           lock_current_session(credentials),
         {:ok, [grant]} <-
           IdentityGrant
           |> Ash.Query.filter(
             subject_account_id == ^actor.id and role == :pricing and scope == ^scope and
               state == :active
           )
           |> Ash.Query.lock(:for_update)
           |> Ash.read(domain: NewYou.Identity, authorize?: false),
         true <- grant.target_account_id == actor.id and grant.approver_account_id != actor.id,
         {:ok, approval} <- lock_grant(grant.approval_grant_id),
         true <- session_current?(session, token),
         true <- valid_step_up?(session, actor, :pricing),
         true <- current_pricing_grant?(grant),
         true <- valid_pricing_approval?(approval, grant, scope) do
      {:ok, %{actor_id: actor.id, grant_id: grant.id, version: grant.version}}
    else
      _ -> unavailable()
    end
  end

  defp current_pricing_grant?(grant) do
    grant.state == :active and is_nil(grant.revoked_at) and
      DateTime.compare(now_usec(), grant.starts_at) != :lt and before?(grant.expires_at)
  end

  defp valid_pricing_approval?(approval, grant, scope) do
    approval.role == :pricing_grant_approver and
      approval.scope == Map.fetch!(@pricing_approval_scopes, scope) and
      approval.subject_account_id == grant.approver_account_id and
      approval.target_account_id == grant.subject_account_id and
      approval.approver_account_id != approval.subject_account_id and
      current_pricing_grant?(approval)
  end

  defp transact_session(credentials, callback) do
    case transaction([Account, Token, Session], fn ->
           run_session_callback(credentials, callback)
         end) do
      {:ok, result} -> {:ok, result}
      _ -> unavailable()
    end
  end

  defp run_session_callback(credentials, callback) do
    case lock_current_session(credentials) do
      {:ok, %{actor: account, token: token, session: session}} ->
        callback.(account, token, session)

      _ ->
        {:error, :unavailable}
    end
  end

  defp enroll_locked(account, password) do
    with :ok <- not_locked?(account),
         :ok <- reauthenticate_or_record_failure(account, password) do
      case account.mfa_enrollment_state do
        :disabled -> begin_enrollment(account)
        :pending -> resume_enrollment(account)
        _ -> {:error, :unavailable}
      end
    else
      {:denied, _} = denied -> denied
      _ -> {:error, :unavailable}
    end
  end

  defp begin_enrollment(account) do
    secret = NimbleTOTP.secret()

    case update_account(account, %{
           pending_totp_secret: secret,
           mfa_enrollment_state: :pending,
           mfa_failed_attempts: 0,
           mfa_locked_until: nil,
           mfa_version: account.mfa_version + 1,
           security_version: account.security_version + 1
         }) do
      {:ok, _} -> {:ok, secret}
      _ -> {:error, :unavailable}
    end
  end

  defp resume_enrollment(account) do
    # Reauthentication may recover an interrupted setup response while pending.
    # The Account lock keeps retries on one factor; activation closes this path.
    case load_account(account.id, [:pending_totp_secret]) do
      {:ok, [%{pending_totp_secret: secret}]} when is_binary(secret) -> {:ok, secret}
      _ -> {:error, :unavailable}
    end
  end

  defp confirm_locked(account, session, password, code) do
    with :ok <- not_locked?(account),
         :ok <- reauthenticate_or_record_failure(account, password),
         true <- account.mfa_enrollment_state == :pending,
         {:ok, [current]} <- load_account(account.id, [:pending_totp_secret]),
         true <- is_binary(current.pending_totp_secret) do
      period = current_period()

      confirm_pending_factor(account, current, session, code, period)
    else
      {:denied, _} = denied ->
        denied

      _ ->
        {:error, :unavailable}
    end
  end

  defp confirm_pending_factor(account, current, session, code, period) do
    if valid_totp?(current.pending_totp_secret, code, period) do
      confirm_factor(current, session, period)
    else
      failure_outcome(account, :invalid_code)
    end
  end

  defp confirm_factor(current, session, period) do
    with {:ok, _updated} <-
           update_account(current, %{
             totp_secret: current.pending_totp_secret,
             pending_totp_secret: nil,
             mfa_enrollment_state: :active,
             mfa_confirmed_at: now_usec(),
             mfa_last_accepted_period: period,
             mfa_failed_attempts: 0,
             mfa_locked_until: nil,
             mfa_version: current.mfa_version + 1,
             security_version: current.security_version + 1
           }),
         {:ok, :ok} <- audit_mfa_confirmation(current, session) do
      :ok
    else
      _ -> {:error, :unavailable}
    end
  end

  # Called only by the Account-locked participant revocation transaction.
  # Kept separate from @purposes so it cannot admit privileged Grant use.
  def step_up_for_revocation(account, session, password, code) do
    case account.mfa_enrollment_state do
      :active ->
        if valid_code_shape?(code) do
          step_up_locked(account, session, password, code, :revoke_all_sessions)
        else
          {:denied, :invalid_code}
        end

      :disabled ->
        with :ok <- not_locked?(account),
             :ok <- reauthenticate_or_record_failure(account, password),
             {:ok, _session} <- set_step_up(session, account, :revoke_all_sessions) do
          :ok
        end
    end
  end

  def current_revocation_step_up?(session, account),
    do: current_step_up?(session, account, :revoke_all_sessions)

  defp step_up_locked(account, session, password, code, purpose) do
    with :ok <- not_locked?(account),
         :ok <- reauthenticate_or_record_failure(account, password),
         true <- account.mfa_enrollment_state == :active,
         {:ok, [current]} <- load_account(account.id, [:totp_secret]),
         true <- is_binary(current.totp_secret),
         period <- current_period(),
         true <-
           is_nil(current.mfa_last_accepted_period) or period > current.mfa_last_accepted_period,
         true <- valid_totp?(current.totp_secret, code, period) do
      with {:ok, _updated} <-
             update_account(current, %{
               mfa_last_accepted_period: period,
               mfa_failed_attempts: 0,
               mfa_locked_until: nil
             }),
           {:ok, _session} <-
             set_step_up(session, current, purpose) do
        :ok
      else
        _ -> {:error, :unavailable}
      end
    else
      false ->
        failure_outcome(account, :invalid_code)

      {:denied, _} = denied ->
        denied

      {:error, _} ->
        {:denied, :unavailable}

      _ ->
        {:error, :unavailable}
    end
  end

  defp set_step_up(session, account, purpose) do
    now = step_up_time(purpose)

    Ash.update(
      session,
      %{
        step_up_purpose: purpose,
        step_up_at: now,
        step_up_expires_at: DateTime.add(now, @step_up_seconds, :second),
        step_up_mfa_version: account.mfa_version,
        step_up_security_version: account.security_version
      },
      action: :set_step_up,
      authorize?: false
    )
  end

  defp reauthenticate(account, password)
       when is_binary(password) and byte_size(password) in 1..1024 do
    if Argon2Provider.valid?(password, account.hashed_password),
      do: :ok,
      else: {:error, :password}
  end

  defp reauthenticate(_, _), do: {:error, :password}

  defp reauthenticate_or_record_failure(account, password) do
    case reauthenticate(account, password) do
      :ok ->
        :ok

      _ ->
        failure_outcome(account, :password)
    end
  end

  defp record_failure(account) do
    attempts = account.mfa_failed_attempts + 1

    locked_until =
      if attempts >= @max_failed_codes,
        do: DateTime.add(now_usec(), @cooldown_seconds, :second),
        else: account.mfa_locked_until

    update_account(account, %{mfa_failed_attempts: attempts, mfa_locked_until: locked_until})
  end

  defp failure_outcome(account, reason) do
    case record_failure(account) do
      {:ok, _account} -> {:denied, reason}
      _ -> {:error, :unavailable}
    end
  end

  defp not_locked?(%{mfa_locked_until: nil}), do: :ok

  defp not_locked?(%{mfa_locked_until: lock}) do
    if DateTime.compare(now_usec(), lock) == :lt, do: {:denied, :locked}, else: :ok
  end

  defp audit_mfa_confirmation(account, session) do
    Audit.establish_identity_security_obligation(%{
      source_operation_id: Ecto.UUID.generate(),
      source_occurred_at: now_usec(),
      evidence_type: :identity_mfa_confirmed,
      actor_id: account.id,
      target_id: account.id,
      session_id: session.id,
      outcome: :succeeded
    })
    |> case do
      {:ok, _obligation} -> {:ok, :ok}
      _ -> {:error, :unavailable}
    end
  end

  defp lock_current_session(%{session_id: id, token: bearer})
       when is_binary(id) and is_binary(bearer) do
    with {:ok, %{"sub" => subject, "jti" => jti}, Account} <- Jwt.verify(bearer, Account),
         {:ok, account} <- lock_account_by_subject(subject),
         {:ok, result} <-
           lock_session_after_account(%{session_id: id, token: bearer}, account, subject, jti) do
      {:ok, Map.put(result, :actor, account)}
    else
      _ -> unavailable()
    end
  end

  defp lock_current_session(_), do: unavailable()

  defp lock_account_by_subject(subject) do
    case account_id_from_subject(subject) do
      {:ok, account_id} -> lock_account(account_id)
      _ -> unavailable()
    end
  end

  defp lock_accounts(ids) do
    ids
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.reduce_while({:ok, %{}}, fn id, {:ok, locked} ->
      case lock_account(id) do
        {:ok, account} -> {:cont, {:ok, Map.put(locked, id, account)}}
        _ -> {:halt, unavailable()}
      end
    end)
  end

  defp lock_session_after_account(%{session_id: id, token: bearer}, account, subject, jti) do
    with true <- eligible?(account),
         ^subject <- AshAuthentication.user_to_subject(account),
         {:ok, [token]} <- lock_user_token(jti, account.id),
         true <- not_revoked?(jti),
         {:ok, [session]} <- lock_session(id, jti, account.id),
         {:ok, %{"sub" => ^subject, "jti" => ^jti}, Account} <- Jwt.verify(bearer, Account),
         true <- session_current?(session, token) do
      {:ok, %{token: token, session: session}}
    else
      _ -> unavailable()
    end
  end

  defp session_current?(session, token) do
    session.state == :active and before?(token.expires_at) and
      before?(session.expires_at) and before?(session.idle_expires_at)
  end

  defp verified_claims(%{token: bearer}) when is_binary(bearer) do
    case Jwt.verify(bearer, Account) do
      {:ok, %{"sub" => subject, "jti" => jti} = claims, Account}
      when is_binary(subject) and is_binary(jti) ->
        {:ok, claims}

      _ ->
        unavailable()
    end
  end

  defp verified_claims(_), do: unavailable()

  defp account_id_from_subject("account?id=" <> account_id), do: Ecto.UUID.cast(account_id)
  defp account_id_from_subject(_), do: {:error, :subject}

  defp lock_account(id) do
    Account
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
    |> case do
      {:ok, [account]} -> {:ok, account}
      _ -> unavailable()
    end
  end

  defp lock_user_token(jti, account_id) do
    Token
    |> Ash.Query.filter(jti == ^jti and account_id == ^account_id and purpose == "user")
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
  end

  defp not_revoked?(jti) do
    Token
    |> Ash.Query.filter(purpose == "revocation" and jti == ^jti)
    |> Ash.exists?(domain: NewYou.Identity, authorize?: false)
    |> then(&(&1 == false))
  end

  defp lock_session(id, jti, account_id) do
    Session
    |> Ash.Query.filter(id == ^id and token_jti == ^jti and account_id == ^account_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
  end

  defp lock_recorded_session(id, account_id) do
    Session
    |> Ash.Query.filter(id == ^id and account_id == ^account_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
  end

  defp lock_grant(id) do
    IdentityGrant
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
    |> case do
      {:ok, [grant]} -> {:ok, grant}
      _ -> unavailable()
    end
  end

  defp valid_grant?(grant, actor, target, capability) do
    now = now_usec()

    grant.state == :active and IdentityGrant.permits?(grant, capability) and
      grant.subject_account_id == actor.id and grant.target_account_id == target.id and
      is_nil(grant.revoked_at) and grant.approver_account_id != actor.id and
      DateTime.compare(now, grant.starts_at) != :lt and
      DateTime.compare(now, grant.expires_at) == :lt
  end

  defp valid_step_up?(session, account, purpose),
    do: account.mfa_enrollment_state == :active and current_step_up?(session, account, purpose)

  defp current_step_up?(session, account, purpose) do
    now = step_up_time(purpose)

    session.step_up_purpose == purpose and not is_nil(session.step_up_at) and
      not is_nil(session.step_up_expires_at) and
      DateTime.compare(now, session.step_up_at) != :lt and
      DateTime.compare(now, session.step_up_expires_at) == :lt and
      session.step_up_mfa_version == account.mfa_version and
      session.step_up_security_version == account.security_version
  end

  defp load_account(id, fields) do
    Account
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(fields)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(domain: NewYou.Identity, authorize?: false)
  end

  defp update_account(account, attributes) do
    Ash.update(account, attributes, action: :update_privileged_mfa, authorize?: false)
  end

  defp eligible?(account) do
    account.email_verified? and account.credential_status == :active and
      account.account_status == :open and account.security_posture == :normal
  end

  defp valid_code_shape?(code),
    do: is_binary(code) and Regex.match?(~r/\A[0-9]{6}\z/, code)

  defp valid_totp?(secret, code, period),
    do: NimbleTOTP.valid?(secret, code, time: period * 30)

  defp current_period, do: div(totp_timestamp(), 30)

  if Mix.env() == :test do
    defp step_up_time(purpose) when purpose in [:studio_management, :studio_authoring],
      do: NewYou.Identity.Studio.now()
  end

  defp step_up_time(_), do: now_usec()

  defp now_usec, do: DateTime.utc_now() |> DateTime.truncate(:microsecond)
  defp before?(datetime), do: DateTime.compare(now_usec(), datetime) == :lt

  defp transaction(resources, callback) do
    Ash.transact(resources, callback)
  end

  defp unavailable, do: {:error, :privileged_access_unavailable}
end
