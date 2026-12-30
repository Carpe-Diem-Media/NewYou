defmodule NewYou.Identity do
  use Ash.Domain, otp_app: :new_you

  @moduledoc """
  Identity owns Accounts, credentials, PMR assignment, purpose-bound Tokens,
  durable Sessions, and registration and resend operation bindings.

  Registration coordinates with Audit and Communications through their owner
  interfaces. Communications owns MessageIntents and protected envelopes; Audit owns
  the initial registration evidence obligation and durable schedule. Identity does
  not own delivery execution or Audit materialisation.
  """

  require Ash.Query

  alias NewYou.Identity.{
    Account,
    Email,
    PMR,
    RegistrationBinding,
    RegistrationOperation,
    ResendOperation,
    RegistrationResult,
    Token,
    IdentityGrant
  }

  @operation_lifetime_seconds 24 * 60 * 60
  @registration_operation_expiry_batch_size 100
  @verifier_provider "AshAuthentication.Argon2Provider"
  @verifier_version "argon2_elixir-4.1.3"
  @verification_token_lifetime {24, :hours}

  resources do
    resource Account
    resource Token
    resource NewYou.Identity.DeviceAssurance

    resource RegistrationOperation do
      define :accept_new_registration, action: :accept_registration
    end

    resource NewYou.Identity.ResendOperation
    resource NewYou.Identity.Session
    resource IdentityGrant
    resource NewYou.Identity.StudioDecision
    resource NewYou.Identity.StudioRejection
    resource NewYou.Identity.ReconciliationCase
    resource NewYou.Identity.RecoveryCase
  end

  @typedoc "Bearer credentials for one durable Identity Session. Treat the token as a secret."
  @type session_credentials :: %{session_id: Ecto.UUID.t(), token: binary()}

  @typedoc "A committed security-hold transition and its resulting Account hold version."
  @type security_hold_receipt :: %{
          status: :held | :reviewed | :released,
          version: non_neg_integer()
        }

  @typedoc "A primary-email apply decision or a replay of its terminal result."
  @type email_change_decision ::
          :applied | :already_applied | :held | :already_held | :rejected | :already_rejected

  @typedoc "The Account address and current primary-email-change projection for its Session holder."
  @type email_change_status :: %{
          email: String.t(),
          mfa?: boolean(),
          operation_id: Ecto.UUID.t() | nil,
          content_context: :p8_16 | :well156,
          state: atom(),
          apply_after: DateTime.t() | nil,
          requires_review?: boolean()
        }

  @typedoc "The reconciliation case fields available under current scoped review authority."
  @type reconciliation_status :: %{
          id: Ecto.UUID.t(),
          status: :detected | :candidate | :review | :approved | :rejected | :conflict | :applied,
          version: non_neg_integer(),
          candidate_id: Ecto.UUID.t(),
          canonical_id: Ecto.UUID.t()
        }

  @type recovery_context :: :p8_15 | :well183

  @doc "Start or reuse a recovery case with a neutral result. Requests alone do not change Account security or access. A missing channel remains unproven until the existing Identity verification boundary establishes it."
  @spec request_recovery(term(), term(), term()) :: :ok
  def request_recovery(email, locale, operation_id),
    do: NewYou.Identity.Recovery.request(email, locale, operation_id)

  @doc """
  Request bounded Recovery in a trusted server-selected context. The ordinary
  context limits issuance to synthetic accounts and uses its own Content
  applicability. Every outcome is neutral and retry preserves the original case.
  """
  @spec request_recovery(term(), term(), term(), recovery_context()) :: :ok
  def request_recovery(email, locale, operation_id, context),
    do: NewYou.Identity.Recovery.request(email, locale, operation_id, context)

  @doc "Accept current proof explicitly. Proof consumption and case assurance commit together."
  @spec submit_recovery_proof(term(), term()) ::
          {:ok, :accepted | :failed | :expired} | {:error, :recovery_unavailable}
  def submit_recovery_proof(proof, operation_id),
    do: recovery_action(:submit_recovery_proof, %{proof: proof, operation_id: operation_id})

  @doc "Complete ordinary recovery once. An unchanged operation retry returns its committed receipt and cannot apply another password."
  @spec complete_recovery(term(), term(), term()) ::
          {:ok, :completed | :already_completed | :failed | :expired}
          | {:error, :recovery_unavailable}
  def complete_recovery(proof, password, operation_id),
    do:
      recovery_action(:complete_recovery, %{
        proof: proof,
        password: password,
        operation_id: operation_id
      })

  @doc "Consume current proof in its exact server-selected browser context. A hold returns without admitting password completion."
  @spec submit_recovery_proof(term(), term(), String.t(), recovery_context()) ::
          {:ok, :accepted | :held | :failed | :expired} | {:error, :recovery_unavailable}
  def submit_recovery_proof(proof, operation_id, locale, context),
    do:
      recovery_action(:submit_recovery_proof, %{
        proof: proof,
        operation_id: operation_id,
        locale: locale,
        entry_context: context
      })

  @doc "Complete Recovery within its original context. The same committed operation returns its receipt without applying a second credential or creating a Session."
  @spec complete_recovery(term(), term(), term(), String.t(), recovery_context()) ::
          {:ok, :completed | :already_completed | :failed | :expired}
          | {:error, :recovery_unavailable}
  def complete_recovery(proof, password, operation_id, locale, context),
    do:
      recovery_action(:complete_recovery, %{
        proof: proof,
        password: password,
        operation_id: operation_id,
        locale: locale,
        entry_context: context
      })

  @doc "Record case-bound current scoped manual review. This does not complete recovery or release a security hold."
  @spec approve_manual_recovery(term()) ::
          {:ok, %{status: :approved, version: non_neg_integer()}}
          | {:error, :recovery_unavailable}
  def approve_manual_recovery(request), do: recovery_action(:approve_manual_recovery, request)

  @doc "Complete after distinct current scoped approval and independently committed E1 admission. All Identity effects and required owner obligations commit together."
  @spec complete_manual_recovery(term()) ::
          {:ok, :completed | :already_completed} | {:error, :recovery_unavailable}
  def complete_manual_recovery(request), do: recovery_action(:complete_manual_recovery, request)

  @doc "Cancel a current case with its purpose-bound claimant proof. Terminal cases remain final."
  @spec cancel_recovery(term(), term()) ::
          {:ok, :cancelled | :failed | :expired} | {:error, :recovery_unavailable}
  def cancel_recovery(proof, operation_id),
    do: recovery_action(:cancel_recovery, %{proof: proof, operation_id: operation_id})

  @doc "Cancel a current claimant case in its original server-selected context."
  @spec cancel_recovery(term(), term(), String.t(), recovery_context()) ::
          {:ok, :cancelled | :failed | :expired} | {:error, :recovery_unavailable}
  def cancel_recovery(proof, operation_id, locale, context),
    do:
      recovery_action(:cancel_recovery, %{
        proof: proof,
        operation_id: operation_id,
        locale: locale,
        entry_context: context
      })

  @doc "Trusted transient proof serialization inside a delivery transaction. Content eligibility remains independently required before sending."
  @spec recovery_delivery(term(), term(), term()) ::
          {:ok, binary()} | {:error, :source_invalid | :capability_unavailable}
  def recovery_delivery(reference, destination, locale),
    do: NewYou.Identity.Recovery.delivery(reference, destination, locale)

  defp recovery_action(name, request) when is_map(request) do
    NewYou.Identity.RecoveryCase
    |> Ash.ActionInput.for_action(name, %{request: request}, authorize?: false)
    |> Ash.run_action()
    |> case do
      {:ok, result} -> {:ok, result}
      _ -> {:error, :recovery_unavailable}
    end
  rescue
    _ -> {:error, :recovery_unavailable}
  end

  defp recovery_action(_, _), do: {:error, :recovery_unavailable}

  @doc "Request a historical P8-12 password-reset link through the neutral, bounded development boundary. No Account or Session is created."
  @spec request_password_reset(term(), term(), term()) :: :ok
  def request_password_reset(email, locale, operation_id),
    do: NewYou.Identity.PasswordReset.request(email, locale, operation_id)

  @doc """
  Request a reset link in an explicit, server-selected development context.

  WELL-136 callers must select `:well136`; missing Phase-9 Content eligibility
  never falls back to P8-12. Context is not selected from participant form input.
  All outcomes are neutral, including invalid contexts. No Account or Session is
  created, and an unchanged operation retry never creates another obligation.
  """
  @spec request_password_reset(term(), term(), term(), :p8_12 | :well136) :: :ok
  def request_password_reset(email, locale, operation_id, context),
    do: NewYou.Identity.PasswordReset.request(email, locale, operation_id, context)

  @doc "Explicitly replace a password using current reset proof. A committed-operation retry returns its prior outcome without applying new input. An unconfirmed transaction returns reset_uncertain, never a confirmed failure. No login occurs."
  @spec reset_password(term(), term(), term()) ::
          {:ok, :reset | :already_reset} | {:error, :reset_unavailable | :reset_uncertain}
  def reset_password(proof, password, operation_id)
      when is_binary(proof) and byte_size(proof) in 1..8192 do
    Account
    |> Ash.ActionInput.for_action(
      :reset_password,
      %{proof: proof, password: password, operation_id: operation_id},
      authorize?: false
    )
    |> Ash.run_action()
    |> case do
      {:ok, outcome} when outcome in [:reset, :already_reset] -> {:ok, outcome}
      {:ok, outcome} when outcome in [:reset_unavailable, :reset_uncertain] -> {:error, outcome}
      {:error, %Ash.Error.Invalid{}} -> {:error, :reset_unavailable}
      _ -> {:error, :reset_uncertain}
    end
  rescue
    _ -> {:error, :reset_uncertain}
  end

  def reset_password(_, _, _), do: {:error, :reset_unavailable}

  @doc "Trusted Communications-only transient serialization of current reset proof. Requires its delivery transaction and rechecks current Identity authority."
  @spec password_reset_delivery(String.t(), String.t(), String.t()) ::
          {:ok, binary()} | {:error, :source_invalid | :capability_unavailable}
  def password_reset_delivery(reference, destination, locale),
    do: NewYou.Identity.PasswordReset.delivery(reference, destination, locale)

  @doc "Request optional existing-Account sign-in. Every public outcome is neutral; this never registers or authenticates an Account."
  @spec request_magic_login(term(), term(), term()) :: :ok
  def request_magic_login(email, locale, operation_id),
    do: NewYou.Identity.MagicLogin.request(email, locale, operation_id)

  @doc "Consume a magic-login proof only after explicit participant confirmation. Returns the existing Session transport or one neutral failure."
  @spec authenticate_magic_link(term()) ::
          {:ok, session_credentials()} | {:error, :authentication_unavailable}
  def authenticate_magic_link(proof) when is_binary(proof) and byte_size(proof) in 1..8192 do
    Account
    |> Ash.ActionInput.for_action(:authenticate_magic_link, %{proof: proof}, authorize?: false)
    |> Ash.run_action()
    |> case do
      {:ok, credentials} -> {:ok, credentials}
      _ -> {:error, :authentication_unavailable}
    end
  rescue
    _ -> {:error, :authentication_unavailable}
  end

  def authenticate_magic_link(_), do: {:error, :authentication_unavailable}

  @doc "Trusted Communications-only seam inside its transaction. Revalidate current Identity proof and return its transient serialization; never persist the result."
  @spec magic_login_delivery(String.t(), String.t(), String.t()) ::
          {:ok, binary()} | {:error, :source_invalid | :capability_unavailable}
  def magic_login_delivery(reference, destination, locale),
    do: NewYou.Identity.MagicLogin.delivery(reference, destination, locale)

  @doc """
  Authenticate a password and atomically issue an Identity-owned Session and token.

  The returned token is a transient bearer. Callers must protect it and must not
  store it in the Session or logs. All unavailable outcomes share one error.
  """
  @spec authenticate_password(term(), term()) ::
          {:ok, session_credentials()} | {:error, :authentication_unavailable}
  def authenticate_password(email, password),
    do: NewYou.Identity.PasswordSession.authenticate(email, password)

  @doc """
  Password sign-in for the bounded browser journey (WELL-329).

  Behaves like `authenticate_password/2`, except that a current correct password
  for an Account that is open, normal, has an active credential and is blocked
  only by an unverified email address returns `{:error, :verification_pending}`.
  No Session, token or message is created for that outcome. Unknown email, wrong
  password, restricted Accounts and every ambiguous failure keep the shared
  `:authentication_unavailable` error.
  """
  @spec sign_in_with_password(term(), term()) ::
          {:ok, session_credentials()}
          | {:error, :verification_pending | :authentication_unavailable}
  def sign_in_with_password(email, password),
    do: NewYou.Identity.PasswordSession.sign_in(email, password)

  @doc "Revalidate current Session, token and Account authority and return only the Account ID."
  @spec authorize_session(term()) ::
          {:ok, %{account_id: String.t()}} | {:error, :authentication_unavailable}
  def authorize_session(credentials), do: NewYou.Identity.PasswordSession.authorize(credentials)

  @doc """
  Read the current Session holder's language for public navigation without extending
  or expiring the Session. Missing credentials return `:public`; invalid or
  unavailable authority returns `:unavailable`.
  """
  @spec public_navigation_status(term()) ::
          :public | :unavailable | {:ok, %{preferred_language: :en | :af}}
  def public_navigation_status(credentials),
    do: NewYou.Identity.PasswordSession.public_navigation_status(credentials)

  @doc """
  Update the current Session holder's preferred language through Identity. The
  Session is revalidated without extending it. Repeating the same selection is safe.
  """
  @spec update_preferred_language(term(), term()) ::
          {:ok, :en | :af} | {:error, :authentication_unavailable}
  def update_preferred_language(credentials, language),
    do: NewYou.Identity.PasswordSession.update_preferred_language(credentials, language)

  @doc """
  Authorize a current verified session whose Account still owns an active
  member reference. The transaction holds the Account lock until the owning
  caller's transaction ends when called within the same data layer.
  """
  @spec authorize_canonical_session(map()) ::
          {:ok, %{account_id: String.t()}} | {:error, :authentication_unavailable}
  def authorize_canonical_session(credentials),
    do: NewYou.Identity.PasswordSession.authorize_canonical(credentials)

  @doc """
  Check the current canonical status and access posture of an already bound
  Plan recipient. The transaction holds a shared Account lock through the
  caller's commit.
  """
  @spec locked_plan_recipient(Ecto.UUID.t()) ::
          {:ok, :allowed | :blocked} | {:error, :recipient_unavailable}
  def locked_plan_recipient(id) do
    with true <- Ash.DataLayer.in_transaction?(Account),
         {:ok, account} <-
           Account
           |> Ash.Query.filter(id == ^id)
           |> Ash.Query.lock("FOR SHARE")
           |> Ash.read_one(authorize?: false) do
      case account do
        %Account{
          canonical_account_id: nil,
          pmr_status: :active,
          account_status: :open,
          email_verified?: true,
          credential_status: :active,
          security_posture: :normal,
          pmr: pmr
        } ->
          {:ok, if(PMR.valid?(pmr), do: :allowed, else: :blocked)}

        _ ->
          {:ok, :blocked}
      end
    else
      _ -> {:error, :recipient_unavailable}
    end
  end

  @doc "Check the locked Plan recipient for TEST fixture grant and dispute work."
  @spec locked_fixture_recipient(Ecto.UUID.t()) ::
          {:ok, :allowed | :blocked} | {:error, :recipient_unavailable}
  if Mix.env() == :test do
    def locked_fixture_recipient(id), do: locked_plan_recipient(id)
  else
    def locked_fixture_recipient(_), do: {:error, :recipient_unavailable}
  end

  @doc "Materialise one independently approved Finance or Support grant for an exact synthetic commercial case."
  @spec issue_fixture_commercial_grant(session_credentials(), Ecto.UUID.t(), map()) ::
          {:ok, IdentityGrant.t()} | {:error, :commercial_grant_unavailable}
  if Mix.env() == :test do
    def issue_fixture_commercial_grant(credentials, approver_grant_id, request),
      do: NewYou.Identity.FixtureCommercialGrants.issue(credentials, approver_grant_id, request)
  else
    def issue_fixture_commercial_grant(_, _, _), do: {:error, :commercial_grant_unavailable}
  end

  @doc "Revoke one TEST commercial grant through the corresponding current grant-approval scope."
  @spec revoke_fixture_commercial_grant(session_credentials(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, IdentityGrant.t()} | {:error, :commercial_grant_unavailable}
  if Mix.env() == :test do
    def revoke_fixture_commercial_grant(credentials, approver_grant_id, grant_id),
      do: NewYou.Identity.FixtureCommercialGrants.revoke(credentials, approver_grant_id, grant_id)
  else
    def revoke_fixture_commercial_grant(_, _, _), do: {:error, :commercial_grant_unavailable}
  end

  @doc "Record an independently approved Finance or Audit dispute-disclosure grant in TEST."
  @spec issue_fixture_dispute_grant(session_credentials(), map()) ::
          {:ok, IdentityGrant.t()} | {:error, :disclosure_grant_unavailable}
  if Mix.env() == :test do
    def issue_fixture_dispute_grant(credentials, scope),
      do: NewYou.Identity.FixtureDisputeGrants.issue(credentials, scope)

    @doc "Revoke a TEST dispute-disclosure grant under its current Domain approval scope."
    @spec revoke_fixture_dispute_grant(session_credentials(), Ecto.UUID.t()) ::
            {:ok, IdentityGrant.t()} | {:error, :disclosure_grant_unavailable}
    def revoke_fixture_dispute_grant(credentials, grant_id),
      do: NewYou.Identity.FixtureDisputeGrants.revoke(credentials, grant_id)

    @doc false
    @spec require_fixture_dispute_grants(map()) :: :ok | {:error, :disclosure_grant_unavailable}
    def require_fixture_dispute_grants(scope),
      do: NewYou.Identity.FixtureDisputeGrants.require_current(scope)
  else
    def issue_fixture_dispute_grant(_, _), do: {:error, :disclosure_grant_unavailable}

    @doc "Revoke a TEST dispute-disclosure grant under its current Domain approval scope."
    @spec revoke_fixture_dispute_grant(session_credentials(), Ecto.UUID.t()) ::
            {:ok, IdentityGrant.t()} | {:error, :disclosure_grant_unavailable}
    def revoke_fixture_dispute_grant(_, _), do: {:error, :disclosure_grant_unavailable}

    @doc false
    @spec require_fixture_dispute_grants(map()) :: :ok | {:error, :disclosure_grant_unavailable}
    def require_fixture_dispute_grants(_), do: {:error, :disclosure_grant_unavailable}
  end

  @doc """
  Return the presenting Session holder's current canonical Platform Member Reference.
  The Session ID and bearer must resolve to the same active verified Account. This
  reuses the normal Session activity refresh and returns one generic error on
  denial. It never allocates a reference or follows a retired Account to its survivor.
  """
  @spec self_member_reference(%{session_id: String.t() | nil, token: String.t() | nil}) ::
          {:ok, String.t()} | {:error, :authentication_unavailable}
  def self_member_reference(credentials),
    do: NewYou.Identity.PasswordSession.self_member_reference(credentials)

  @typedoc "A bounded participant-facing projection of a currently usable Session."
  @type active_session :: %{
          id: Ecto.UUID.t(),
          current?: boolean(),
          created_at: DateTime.t(),
          last_seen_at: DateTime.t()
        }

  @doc """
  List a page of the presenting Account's currently usable Sessions.

  Revalidates the Account, Session and bearer on every page. An optional cursor
  continues the same Account-scoped query. Listing does not extend any Session.
  """
  @spec list_active_sessions(map(), Ecto.UUID.t() | nil) ::
          {:ok, %{sessions: [active_session()], next_cursor: Ecto.UUID.t() | nil}}
          | {:error, :authentication_unavailable}
  def list_active_sessions(credentials, cursor \\ nil),
    do: NewYou.Identity.PasswordSession.list_active(credentials, cursor)

  @type trusted_device :: %{
          id: Ecto.UUID.t(),
          name: String.t() | nil,
          expires_at: DateTime.t(),
          current?: boolean()
        }

  @type trusted_device_operation ::
          :list
          | {:list, binary() | nil}
          | {:grant, binary()}
          | {:rename, Ecto.UUID.t(), String.t()}
          | {:revoke, Ecto.UUID.t()}

  @doc """
  Manage device trust for the presenting ordinary Account. The caller must submit
  a fresh random 32-byte artifact only after explicit consent. A successful
  replay of that artifact keeps the original expiry. Terminal artifacts cannot
  grant again. The optional listing artifact identifies the current device.
  Revoke ends trust only. An uncertain write requires a fresh inventory read.
  """
  @spec manage_trusted_devices(map(), trusted_device_operation()) ::
          {:ok, [trusted_device()] | trusted_device() | :renamed | :revoked | :already_ended}
          | {:error, :device_unavailable | :device_result_uncertain}
  def manage_trusted_devices(credentials, operation),
    do: NewYou.Identity.PasswordSession.manage_trusted_devices(credentials, operation)

  @doc """
  Terminate one other currently usable Session owned by the presenting Account.

  Foreign, missing and self targets share a denial. A bound terminal target is
  safe to retry. Success includes the durable Audit obligation. A confirmed
  Audit rejection rolls back the transition. An unconfirmed result must be
  reconciled by rereading the Account's current Sessions.
  """
  @spec revoke_other_session(map(), Ecto.UUID.t()) ::
          {:ok, :revoked | :already_ended | :stale}
          | {:error,
             :session_unavailable | :session_revocation_failed | :session_result_uncertain}
  def revoke_other_session(credentials, session_id),
    do: NewYou.Identity.PasswordSession.revoke_other(credentials, session_id)

  @doc """
  Validate the current ordinary Session and project its global sign-out form requirements.
  This read does not extend the Session or establish assurance.
  """
  @spec global_session_revocation_form(map()) ::
          {:ok, %{session_id: Ecto.UUID.t(), mfa_required?: boolean()}}
          | {:error, :session_unavailable}
  def global_session_revocation_form(credentials),
    do: NewYou.Identity.PasswordSession.global_revocation_form(credentials)

  @doc """
  Reauthenticate an ordinary Account holder and atomically end all their current
  Sessions, linked authentication tokens and trusted devices with Audit evidence.
  The presenting Session is consumed. If the result is uncertain, sign in again
  and inspect current Sessions. A stale Session cannot repeat the operation.
  """
  @spec revoke_all_sessions(map(), String.t(), String.t() | nil) ::
          {:ok, :revoked}
          | {:error,
             :session_unavailable | :session_revocation_failed | :session_result_uncertain}
  def revoke_all_sessions(credentials, password, code),
    do: NewYou.Identity.PasswordSession.revoke_all(credentials, password, code)

  @doc "Begin or resume pending Support MFA setup after current Session/password reauthentication. Active factors never return setup material."
  @spec enroll_privileged_mfa(term(), term()) ::
          {:ok, %{secret: binary()}} | {:error, :privileged_access_unavailable}
  def enroll_privileged_mfa(credentials, password),
    do: NewYou.Identity.PrivilegedAccess.enroll_mfa(credentials, password)

  @doc "Confirm pending Support MFA with the reauthenticated password and a current TOTP code."
  @spec confirm_privileged_mfa(term(), term(), term()) ::
          {:ok, :ok} | {:error, :privileged_access_unavailable}
  def confirm_privileged_mfa(credentials, password, code),
    do: NewYou.Identity.PrivilegedAccess.confirm_mfa(credentials, password, code)

  @doc "Bind fresh password and TOTP assurance to the current Session for one Support capability."
  @spec step_up_privileged(term(), term(), term(), term()) ::
          {:ok, :ok} | {:error, :privileged_access_unavailable}
  def step_up_privileged(credentials, password, code, purpose) do
    case NewYou.Identity.PrivilegedAccess.step_up(credentials, password, code, purpose) do
      {:error, :evidence_unavailable} -> {:error, :privileged_access_unavailable}
      result -> result
    end
  end

  @doc "Look up one grant-bound Account by its canonical email and return only minimum Identity context."
  @spec lookup_support_identity(term(), term(), term(), term()) ::
          {:ok, map() | :not_found} | {:error, :support_lookup_unavailable}
  def lookup_support_identity(credentials, grant_id, target_account_id, email),
    do:
      NewYou.Identity.SupportLookup.lookup(
        credentials,
        grant_id,
        target_account_id,
        email
      )

  @doc """
  Place a version-bound hold under current scoped Support authority. Placement
  ends active Sessions, revokes trusted devices and terminalizes an in-flight
  primary-email change in the same source transaction as the Audit obligation.
  """
  @spec place_security_hold(map()) ::
          {:ok, security_hold_receipt()} | {:error, :security_hold_unavailable}
  def place_security_hold(request),
    do: NewYou.Identity.SecurityHold.run(:place_security_hold, request)

  @doc "Record independent current security review of one held generation. This does not release the hold."
  @spec review_security_hold(map()) ::
          {:ok, security_hold_receipt()} | {:error, :security_hold_unavailable}
  def review_security_hold(request),
    do: NewYou.Identity.SecurityHold.run(:review_security_hold, request)

  @doc "Release a reviewed hold after Audit E1 commits and current Identity authority is revalidated. Admission survives source failure."
  @spec release_security_hold(map()) ::
          {:ok, security_hold_receipt()} | {:error, :security_hold_unavailable}
  def release_security_hold(request),
    do: NewYou.Identity.SecurityHold.run(:release_security_hold, request)

  @doc "Open a duplicate-identity case using grant_id and canonical_grant_id scoped to its two Accounts. Detection never applies a canonical decision."
  @spec open_reconciliation(map()) ::
          {:ok, NewYou.Identity.ReconciliationCase.t()} | {:error, :reconciliation_unavailable}
  defdelegate open_reconciliation(request), to: NewYou.Identity.Reconciliation, as: :open

  @doc "Return the minimum current reconciliation state under review step-up and grants for both Accounts."
  @spec reconciliation_status(map()) ::
          {:ok, reconciliation_status()} | {:error, :reconciliation_unavailable}
  defdelegate reconciliation_status(request), to: NewYou.Identity.Reconciliation, as: :status

  @doc "Bind a current Account Session to the exact review generation for its own case."
  @spec reconciliation_control_binding(map(), Ecto.UUID.t()) ::
          {:ok, {Ecto.UUID.t(), pos_integer()}} | {:error, :reconciliation_unavailable}
  defdelegate reconciliation_control_binding(credentials, case_id),
    to: NewYou.Identity.Reconciliation,
    as: :control_binding

  @doc "Check current apply prerequisites for confirmation. Apply repeats these checks and admits Audit E1 separately."
  @spec prepare_reconciliation_apply(map()) :: :ok | {:error, :reconciliation_unavailable}
  defdelegate prepare_reconciliation_apply(request),
    to: NewYou.Identity.Reconciliation,
    as: :prepare_apply

  @doc "Advance review under grants for both Accounts. Approval requires verified controls and owner review; reopening approval preserves its evidence and requires fresh review."
  @spec review_reconciliation(map()) ::
          {:ok, NewYou.Identity.ReconciliationCase.t()} | {:error, :reconciliation_unavailable}
  defdelegate review_reconciliation(request), to: NewYou.Identity.Reconciliation, as: :review

  @doc "Apply the reviewed canonical decision after independent Audit E1 admission. Replays preserve the committed outcome."
  @spec apply_reconciliation(map()) ::
          {:ok, NewYou.Identity.ReconciliationCase.t()} | {:error, :reconciliation_unavailable}
  defdelegate apply_reconciliation(request),
    to: NewYou.Identity.Reconciliation,
    as: :apply_decision

  @doc "Log out the identified Session."
  @spec logout(term()) :: :ok | {:error, :authentication_unavailable}
  def logout(credentials), do: NewYou.Identity.PasswordSession.logout(credentials)

  @doc "Revoke the identified Session."
  @spec revoke_session(term()) :: :ok | {:error, :authentication_unavailable}
  def revoke_session(credentials), do: NewYou.Identity.PasswordSession.revoke(credentials)

  @doc "Reconcile a bounded batch of Sessions whose expiry deadlines have passed."
  @spec expire_due_sessions() :: {:ok, non_neg_integer()} | {:error, :authentication_unavailable}
  def expire_due_sessions, do: NewYou.Identity.PasswordSession.expire_due()

  @doc "Read the current eligible Account's canonical address and email-change status."
  @spec primary_email_change_status(map()) ::
          {:ok, email_change_status()} | {:error, :primary_email_change_unavailable}
  def primary_email_change_status(credentials),
    do: NewYou.Identity.PrimaryEmailChange.status(credentials)

  @doc "Apply the current Phase-9 change under the presenting operation-bound Session."
  @spec apply_authenticated_primary_email_change(map(), Ecto.UUID.t()) ::
          {:ok, email_change_decision()} | {:error, :primary_email_change_unavailable}
  def apply_authenticated_primary_email_change(credentials, operation_id),
    do: NewYou.Identity.PrimaryEmailChange.apply_authenticated(credentials, operation_id)

  @doc "Request an Account-owned primary-email change under the current authenticated Session."
  @spec request_primary_email_change(term(), term(), term(), term()) ::
          {:ok, :requested} | {:error, :primary_email_change_unavailable}
  def request_primary_email_change(credentials, target, locale, operation_id),
    do: NewYou.Identity.PrimaryEmailChange.request(credentials, target, locale, operation_id)

  @doc "Require fresh password and current Session assurance before issuing or refreshing proof authority."
  @spec reauthenticate_primary_email_change(term(), term(), term()) ::
          {:ok, :proof_pending | :assurance_refreshed}
          | {:error, :primary_email_change_unavailable}
  def reauthenticate_primary_email_change(credentials, password, operation_id),
    do: NewYou.Identity.PrimaryEmailChange.reauthenticate(credentials, password, operation_id)

  @doc "Explicitly consume the current new-address proof. Confirmation does not apply the email."
  @spec confirm_primary_email_change(term()) ::
          {:ok, :confirmed} | {:error, :primary_email_change_unavailable}
  def confirm_primary_email_change(proof),
    do: NewYou.Identity.PrimaryEmailChange.confirm(proof)

  @doc "Confirm an exact locale-bound WELL-156 proof without applying the change."
  @spec confirm_phase9_primary_email_change(binary(), String.t()) ::
          {:ok, :confirmed} | {:error, :primary_email_change_unavailable}
  def confirm_phase9_primary_email_change(proof, locale) when locale in ["en", "af"],
    do: NewYou.Identity.PrimaryEmailChange.confirm(proof, :well156, locale)

  def confirm_phase9_primary_email_change(_proof, _locale),
    do: {:error, :primary_email_change_unavailable}

  @doc "Apply a current, confirmed primary-email change after its Identity-owned guards pass."
  @spec apply_primary_email_change(term()) ::
          {:ok, email_change_decision()} | {:error, :primary_email_change_unavailable}
  def apply_primary_email_change(operation_id),
    do: NewYou.Identity.PrimaryEmailChange.apply(operation_id)

  @doc "Cancel the current primary-email-change operation from its authenticated Account Session."
  @spec cancel_primary_email_change(term(), term()) ::
          {:ok, :cancelled | :already_cancelled}
          | {:error, :primary_email_change_unavailable}
  def cancel_primary_email_change(credentials, operation_id),
    do: NewYou.Identity.PrimaryEmailChange.cancel(credentials, operation_id)

  @doc "Expire one current primary-email-change operation after its persisted deadline."
  @spec expire_primary_email_change(term()) ::
          {:ok, :expired | :already_expired | :not_expired}
          | {:error, :primary_email_change_unavailable}
  def expire_primary_email_change(operation_id),
    do: NewYou.Identity.PrimaryEmailChange.expire(operation_id)

  @doc "Reconcile due primary-email-change operations from durable Account state."
  @spec expire_due_primary_email_changes(pos_integer()) ::
          {:ok, non_neg_integer()} | {:error, :primary_email_change_unavailable}
  def expire_due_primary_email_changes(limit \\ 100),
    do: NewYou.Identity.PrimaryEmailChange.expire_due(limit)

  @doc "Review a risk-required operation after fresh password and current applicable MFA step-up."
  @spec review_primary_email_change(term(), term(), term()) ::
          {:ok, :reviewed | :already_reviewed}
          | {:error, :primary_email_change_unavailable}
  def review_primary_email_change(credentials, password, operation_id),
    do: NewYou.Identity.PrimaryEmailChange.review(credentials, password, operation_id)

  @doc false
  @spec primary_email_change_delivery(String.t(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, :source_invalid | :capability_unavailable}
  def primary_email_change_delivery(reference, destination, locale),
    do: NewYou.Identity.PrimaryEmailChange.delivery(reference, destination, locale)

  @doc """
  Consumes an email-verification capability and verifies its Account atomically.

  Call only for explicit participant confirmation. The bearer is transient. The
  action rechecks signed claims, stored proof and current Account under database
  locks. Replays and every unavailable outcome share one public error. This never
  authenticates the participant or issues a Session.
  """
  @spec verify_email(term()) :: {:ok, :verified} | {:error, :verification_unavailable}
  def verify_email(proof) when is_binary(proof) and byte_size(proof) in 1..8192 do
    Account
    |> Ash.ActionInput.for_action(:confirm_email, %{proof: proof}, authorize?: false)
    |> Ash.run_action()
    |> case do
      {:ok, :verified} -> {:ok, :verified}
      _ -> {:error, :verification_unavailable}
    end
  rescue
    _ -> {:error, :verification_unavailable}
  catch
    _, _ -> {:error, :verification_unavailable}
  end

  def verify_email(_), do: {:error, :verification_unavailable}

  @doc """
  Accepts a registration bound to its opaque operation ID.

  A new Account commits with its credential, PMR, verification Token, Communications
  MessageIntent and protected envelope, and the initial Audit obligation and schedule
  in one source transaction. Replaying the same immutable request returns its prior
  result without repeating those effects. A distinct operation for an existing
  canonical email returns the neutral pending result without creating another Account
  or its consequences. A first accepted result contains the transient verification
  proof used to establish the protected envelope; replays do not return that proof.
  """
  @spec register(map()) :: {:ok, RegistrationResult.t()} | {:error, atom()}
  def register(request) when is_map(request) do
    with {:ok, operation_id} <- operation_id(request),
         {:ok, existing} <- read_operation(operation_id) do
      case existing do
        nil -> register_new(request, operation_id)
        operation -> replay_or_reject(operation, request)
      end
    else
      _ -> {:error, :invalid_registration}
    end
  end

  def register(_), do: {:error, :invalid_registration}

  @doc """
  Accepts a verification resend for an active, unverified Account.

  Every valid request permanently binds the operation ID to a keyed fingerprint of
  its immutable request, including neutral outcomes. An exact replay returns the
  same neutral public result; changed input returns `:resend_unavailable`. Accepted
  requests supersede active verification Tokens and commit one replacement Token,
  Communications MessageIntent, protected envelope and Identity resend record in one
  transaction. The operation does not create an Audit obligation or Communications
  job.
  """
  @spec resend_verification(map()) :: {:ok, :verification_pending} | {:error, :resend_unavailable}
  def resend_verification(request) when is_map(request) do
    with {:ok, operation_id} <- resend_operation_id(Map.get(request, :operation_id)),
         {:ok, account_id} <- account_id(Map.get(request, :account_id)),
         result <- accept_resend(operation_id, :account_id, account_id, {:account_id, account_id}) do
      result
    else
      _ -> {:error, :resend_unavailable}
    end
  rescue
    _ -> {:error, :resend_unavailable}
  catch
    _, _ -> {:error, :resend_unavailable}
  end

  def resend_verification(_), do: {:error, :resend_unavailable}

  @doc """
  Accepts a resend request addressed by canonical email without exposing an Account ID
  to the browser. An unknown or ineligible address receives the same neutral pending
  outcome. Accepted requests use the same Identity-owned operation binding as
  `resend_verification/1`.
  """
  @spec resend_verification_by_email(map()) ::
          {:ok, :verification_pending} | {:error, :resend_unavailable}
  def resend_verification_by_email(request) when is_map(request) do
    with {:ok, operation_id} <- resend_operation_id(Map.get(request, :operation_id)),
         {:ok, email} <- Email.canonicalize(Map.get(request, :email)),
         result <- accept_resend(operation_id, :email, email, {:email, email}) do
      result
    else
      _ -> {:error, :resend_unavailable}
    end
  rescue
    _ -> {:error, :resend_unavailable}
  catch
    _, _ -> {:error, :resend_unavailable}
  end

  def resend_verification_by_email(_), do: {:error, :resend_unavailable}

  @doc false
  # Keep acceptance and receipt timestamps on the same configured Identity clock.
  @spec registration_now() :: DateTime.t()
  def registration_now, do: now()

  @doc false
  @spec validate_registration_acceptance(map(), term()) ::
          {:ok, map()} | {:error, :invalid_registration}
  def validate_registration_acceptance(registration_input, pmr) when is_map(registration_input) do
    with {:ok, operation_id} <- operation_id(registration_input),
         {:ok, registration} <- validate_request(registration_input, operation_id),
         true <- PMR.valid?(pmr),
         {:ok, request_fingerprint, fingerprint_key_version} <-
           RegistrationBinding.fingerprint(registration) do
      {:ok,
       %{
         registration_input: registration,
         request_fingerprint: request_fingerprint,
         fingerprint_key_version: fingerprint_key_version,
         pmr: pmr
       }}
    else
      _ -> {:error, :invalid_registration}
    end
  end

  def validate_registration_acceptance(_, _), do: {:error, :invalid_registration}

  @doc "Tombstone live registration bindings linked to an Account after an Identity invalidation."
  @spec invalidate_registration_operations(String.t()) :: :ok | {:error, atom()}
  def invalidate_registration_operations(account_id) when is_binary(account_id) do
    with {:ok, account_id} <- Ecto.UUID.cast(account_id),
         query <- Ash.Query.filter(RegistrationOperation, created_account_id == ^account_id),
         {:ok, operations} <- Ash.read(query, domain: __MODULE__, authorize?: false),
         {:ok, :ok} <-
           Ash.transaction([RegistrationOperation], fn ->
             tombstone_operations(operations)
           end) do
      :ok
    else
      _ -> {:error, :registration_unavailable}
    end
  end

  def invalidate_registration_operations(_), do: {:error, :registration_unavailable}

  @doc "Tombstone expired registration bindings in bounded Identity-owned batches."
  @spec expire_registration_operations() :: {:ok, non_neg_integer()} | {:error, atom()}
  def expire_registration_operations do
    now = now()

    query =
      Ash.Query.filter(
        RegistrationOperation,
        state == :bound and expires_at <= ^now
      )
      |> Ash.Query.sort(expires_at: :asc)
      |> Ash.Query.limit(@registration_operation_expiry_batch_size)

    with {:ok, operations} <- Ash.read(query, domain: __MODULE__, authorize?: false),
         {:ok, count} <- tombstone_expired_operations(operations) do
      {:ok, count}
    else
      _ -> {:error, :registration_unavailable}
    end
  rescue
    _ -> {:error, :registration_unavailable}
  catch
    _, _ -> {:error, :registration_unavailable}
  end

  defp tombstone_operations(operations) do
    Enum.reduce_while(operations, :ok, fn operation, :ok ->
      case tombstone_if_bound(operation) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp tombstone_expired_operations([]), do: {:ok, 0}

  defp tombstone_expired_operations(operations) do
    case Ash.transaction([RegistrationOperation], fn -> tombstone_expired_batch(operations) end) do
      {:ok, count} when is_integer(count) -> {:ok, count}
      _ -> {:error, :registration_unavailable}
    end
  end

  defp tombstone_expired_batch(operations) do
    case tombstone_operations(operations) do
      :ok -> length(operations)
      {:error, _} = error -> error
    end
  end

  defp register_new(request, operation_id) do
    with {:ok, input} <- validate_request(request, operation_id),
         {:ok, fingerprint, key_version} <- RegistrationBinding.fingerprint(input) do
      allocate_account(input, fingerprint, key_version, 1)
    else
      _ -> {:error, :invalid_registration}
    end
  end

  defp accept_resend(operation_id, subject_type, subject_value, selector) do
    case RegistrationBinding.resend_fingerprint(operation_id, subject_type, subject_value) do
      {:ok, request_fingerprint, fingerprint_key_version} ->
        input = %{
          operation_id: operation_id,
          subject_type: subject_type,
          subject_value: subject_value,
          selector: selector,
          request_fingerprint: request_fingerprint,
          fingerprint_key_version: fingerprint_key_version
        }

        case resend_transaction(input) do
          {:ok, {:ok, :verification_pending}} ->
            {:ok, :verification_pending}

          {:ok, :verification_pending} ->
            {:ok, :verification_pending}

          {:ok, {:error, _reason}} ->
            {:error, :resend_unavailable}

          {:error, error} ->
            resend_transaction_error(input, error)

          _ ->
            {:error, :resend_unavailable}
        end

      _ ->
        {:error, :resend_unavailable}
    end
  end

  defp resend_transaction(input) do
    Ash.transact(
      [
        Account,
        Token,
        ResendOperation,
        NewYou.Communications.MessageIntent,
        NewYou.Communications.ProtectedEnvelope,
        NewYou.Communications.EnvelopeNonce
      ],
      fn -> accept_resend_locked(input) end
    )
  end

  defp accept_resend_locked(input) do
    case read_resend_operation(input.operation_id) do
      {:ok, %ResendOperation{} = operation} -> replay_resend_operation(operation, input)
      {:ok, nil} -> accept_resend_after_initial_read(input)
      _ -> {:error, :resend_unavailable}
    end
  end

  defp accept_resend_after_initial_read(input) do
    with {:ok, account} <- lock_resend_account(input.selector),
         {:ok, operation} <- read_resend_operation(input.operation_id) do
      case operation do
        %ResendOperation{} = operation -> replay_resend_operation(operation, input)
        nil -> accept_resend_state(account, input)
      end
    else
      _ -> {:error, :resend_unavailable}
    end
  end

  defp accept_resend_state(nil, input), do: record_neutral_resend(input)

  defp accept_resend_state(
         %Account{credential_status: :active, email_verified?: false} = account,
         input
       ),
       do: establish_resend(account, input)

  defp accept_resend_state(%Account{}, input), do: record_neutral_resend(input)

  defp resend_transaction_error(input, error) do
    if resend_operation_id_collision?(error) do
      replay_resend_after_race(input)
    else
      {:error, :resend_unavailable}
    end
  end

  defp lock_resend_account({:account_id, account_id}) do
    query =
      Account
      |> Ash.Query.filter(id == ^account_id)
      |> Ash.Query.lock(:for_update)

    read_locked_resend_account(query)
  end

  defp lock_resend_account({:email, email}) do
    query =
      Account
      |> Ash.Query.filter(email == ^email)
      |> Ash.Query.lock(:for_update)

    read_locked_resend_account(query)
  end

  defp read_locked_resend_account(query) do
    case Ash.read(query, domain: __MODULE__, authorize?: false) do
      {:ok, [account]} -> {:ok, account}
      {:ok, []} -> {:ok, nil}
      _ -> {:error, :resend_unavailable}
    end
  end

  defp establish_resend(%Account{} = account, input) do
    accepted_at = registration_now()

    with :ok <- supersede_active_challenges(account),
         {:ok, bearer, claims} <- issue_resend_proof(account),
         {:ok, _intent} <-
           establish_resend_intent(account, input.operation_id, accepted_at, claims, bearer),
         {:ok, _operation} <-
           record_resend_operation(input, :accepted, account.id, accepted_at) do
      {:ok, :verification_pending}
    else
      error -> error
    end
  end

  defp record_neutral_resend(input) do
    with {:ok, _operation} <- record_resend_operation(input, :neutral, nil, nil) do
      {:ok, :verification_pending}
    end
  end

  defp record_resend_operation(input, outcome, account_id, accepted_at) do
    Ash.create(
      ResendOperation,
      %{
        operation_id: input.operation_id,
        account_id: account_id,
        accepted_at: accepted_at,
        request_fingerprint: input.request_fingerprint,
        fingerprint_key_version: input.fingerprint_key_version,
        outcome: outcome
      },
      action: :accept,
      domain: __MODULE__,
      authorize?: false
    )
  end

  defp supersede_active_challenges(account) do
    now = registration_now()

    query =
      Ash.Query.filter(
        Token,
        account_id == ^account.id and purpose == "email_verification" and expires_at > ^now
      )

    case Ash.read(query, domain: __MODULE__, authorize?: false) do
      {:ok, tokens} -> revoke_active_challenges(tokens, account)
      _ -> {:error, :resend_unavailable}
    end
  end

  defp revoke_active_challenges(tokens, account) do
    Enum.reduce_while(tokens, :ok, fn token, :ok ->
      case AshAuthentication.TokenResource.Actions.revoke_jti(
             Token,
             token.jti,
             token.subject,
             domain: __MODULE__,
             authorize?: false,
             context: %{ash_authentication: %{user: account}}
           ) do
        :ok -> {:cont, :ok}
        _ -> {:halt, {:error, :resend_unavailable}}
      end
    end)
  end

  defp issue_resend_proof(account) do
    case AshAuthentication.Jwt.token_for_user(
           account,
           %{"purpose" => "email_verification"},
           purpose: :email_verification,
           token_lifetime: @verification_token_lifetime,
           domain: __MODULE__,
           authorize?: false
         ) do
      {:ok, bearer, claims} when is_binary(bearer) and is_map(claims) ->
        {:ok, bearer, claims}

      _ ->
        {:error, :token_creation_failed}
    end
  rescue
    _ -> {:error, :token_creation_failed}
  end

  defp establish_resend_intent(account, operation_id, accepted_at, claims, bearer) do
    NewYou.Communications.establish_verification(
      %{
        source_operation_id: operation_id,
        source_reference: claims["jti"],
        destination: account.email,
        destination_provenance: "identity_challenge_issuance",
        destination_authorized_at: accepted_at,
        locale: Atom.to_string(account.preferred_language)
      },
      bearer
    )
  end

  defp replay_resend_after_race(input) do
    case read_resend_operation(input.operation_id) do
      {:ok, %ResendOperation{} = operation} -> replay_resend_operation(operation, input)
      _ -> {:error, :resend_unavailable}
    end
  end

  defp read_resend_operation(operation_id) do
    query = Ash.Query.filter(ResendOperation, operation_id == ^operation_id)

    case Ash.read(query, domain: __MODULE__, authorize?: false) do
      {:ok, [operation]} -> {:ok, operation}
      {:ok, []} -> {:ok, nil}
      _ -> {:error, :resend_unavailable}
    end
  end

  defp replay_resend_operation(
         %ResendOperation{fingerprint_key_version: "legacy-account-id-v1"} = operation,
         input
       ) do
    with {:ok, account_id} <- legacy_resend_account_id(operation, input),
         fingerprint <-
           RegistrationBinding.legacy_resend_fingerprint(operation.operation_id, account_id),
         true <- RegistrationBinding.equal?(operation.request_fingerprint, fingerprint),
         :accepted <- operation.outcome do
      {:ok, :verification_pending}
    else
      _ -> {:error, :resend_unavailable}
    end
  end

  defp replay_resend_operation(%ResendOperation{} = operation, input) do
    with {:ok, fingerprint} <-
           RegistrationBinding.resend_fingerprint_for_version(
             input.operation_id,
             input.subject_type,
             input.subject_value,
             operation.fingerprint_key_version
           ),
         true <- RegistrationBinding.equal?(operation.request_fingerprint, fingerprint),
         true <- operation.outcome in [:accepted, :neutral] do
      {:ok, :verification_pending}
    else
      _ -> {:error, :resend_unavailable}
    end
  end

  defp legacy_resend_account_id(
         %ResendOperation{account_id: account_id},
         %{subject_type: :account_id, subject_value: account_id}
       ),
       do: {:ok, account_id}

  defp legacy_resend_account_id(
         %ResendOperation{account_id: account_id},
         %{subject_type: :email, subject_value: email}
       ) do
    query =
      Account
      |> Ash.Query.filter(id == ^account_id and email == ^email)

    case Ash.read(query, domain: __MODULE__, authorize?: false) do
      {:ok, [%Account{}]} -> {:ok, account_id}
      {:ok, []} -> {:error, :resend_unavailable}
      _ -> {:error, :resend_unavailable}
    end
  end

  defp legacy_resend_account_id(_, _), do: {:error, :resend_unavailable}

  defp resend_operation_id(value) do
    with {:ok, operation_id} when is_binary(operation_id) <- Ecto.UUID.cast(value),
         {:ok, <<_timestamp::48, 4::4, _random_a::12, 2::2, _random_b::62>>} <-
           Ecto.UUID.dump(operation_id) do
      {:ok, operation_id}
    else
      _ -> {:error, :invalid_operation_id}
    end
  end

  defp account_id(value) do
    case Ecto.UUID.cast(value) do
      {:ok, account_id} -> {:ok, account_id}
      _ -> {:error, :invalid_account_id}
    end
  end

  defp resend_operation_id_collision?(error) do
    error_has_unique_field?(error, :operation_id) or
      case error do
        %Ecto.ConstraintError{
          type: :unique,
          constraint: "resend_operations_opaque_operation_id_index"
        } ->
          true

        %{errors: errors} when is_list(errors) ->
          Enum.any?(errors, &resend_operation_id_collision?/1)

        _ ->
          false
      end
  end

  defp replay_or_reject(operation, request) do
    now = now()

    cond do
      operation.state == :tombstoned ->
        {:error, :registration_unavailable}

      is_nil(operation.expires_at) or DateTime.compare(now, operation.expires_at) != :lt ->
        _ = tombstone(operation)
        {:error, :registration_unavailable}

      operation.state != :bound ->
        {:error, :registration_unavailable}

      true ->
        with {:ok, input} <- validate_request(request, operation.operation_id),
             {:ok, fingerprint} <-
               RegistrationBinding.fingerprint_for_version(
                 input,
                 operation.fingerprint_key_version
               ),
             true <- RegistrationBinding.equal?(operation.request_fingerprint, fingerprint),
             true <- password_matches?(operation, input.password) do
          {:ok,
           %RegistrationResult{
             status: operation.outcome,
             account_id: operation.created_account_id,
             verification_proof: nil
           }}
        else
          _ -> {:error, :registration_unavailable}
        end
    end
  end

  defp allocate_account(input, fingerprint, key_version, attempt) do
    case next_pmr() do
      {:ok, pmr} -> create_registration_with_pmr(input, fingerprint, key_version, pmr, attempt)
      _ -> {:error, :registration_unavailable}
    end
  end

  defp create_registration_with_pmr(input, fingerprint, key_version, pmr, attempt) do
    result =
      accept_new_registration(
        %{
          registration_input: input,
          pmr: pmr
        },
        authorize?: false
      )

    case result do
      {:ok, %{status: :verification_pending} = accepted} ->
        {:ok,
         %RegistrationResult{
           status: accepted.status,
           account_id: accepted.account_id,
           verification_proof: accepted.verification_proof
         }}

      {:error, error} ->
        route_allocation_error(error, input, fingerprint, key_version, attempt)

      _ ->
        {:error, :registration_unavailable}
    end
  end

  defp route_allocation_error(error, input, fingerprint, key_version, attempt) do
    cond do
      attempt < 5 and error_has_unique_field?(error, :pmr) ->
        allocate_account(input, fingerprint, key_version, attempt + 1)

      error_has_unique_field?(error, :email) ->
        bind_duplicate_email(input, fingerprint, key_version)

      operation_id_collision?(error) ->
        replay_after_race(input)

      true ->
        {:error, :registration_unavailable}
    end
  end

  defp bind_duplicate_email(input, fingerprint, key_version) do
    case hash_password(input.password) do
      {:ok, password_verifier} ->
        store_duplicate_email_operation(input, fingerprint, key_version, password_verifier)

      _ ->
        {:error, :registration_unavailable}
    end
  end

  defp store_duplicate_email_operation(input, fingerprint, key_version, password_verifier) do
    operation_result =
      Ash.transaction([RegistrationOperation], fn ->
        committed_at = now()

        persist_duplicate_email_operation(
          input,
          fingerprint,
          key_version,
          password_verifier,
          committed_at
        )
      end)

    case operation_result do
      {:ok, %RegistrationResult{} = accepted} ->
        {:ok, accepted}

      {:error, error} ->
        if operation_id_collision?(error),
          do: replay_after_race(input),
          else: {:error, :registration_unavailable}

      _ ->
        {:error, :registration_unavailable}
    end
  end

  defp persist_duplicate_email_operation(
         input,
         fingerprint,
         key_version,
         password_verifier,
         committed_at
       ) do
    attributes = %{
      operation_id: input.operation_id,
      request_fingerprint: fingerprint,
      fingerprint_key_version: key_version,
      password_verifier: password_verifier,
      verifier_provider: @verifier_provider,
      verifier_version: @verifier_version,
      outcome: :verification_pending,
      committed_at: committed_at,
      expires_at: DateTime.add(committed_at, @operation_lifetime_seconds, :second),
      created_account_id: nil
    }

    case create_operation(attributes) do
      {:ok, _operation} -> %RegistrationResult{status: :verification_pending, account_id: nil}
      {:error, error} -> {:error, error}
    end
  end

  defp replay_after_race(input) do
    case read_operation(input.operation_id) do
      {:ok, %RegistrationOperation{} = operation} -> replay_or_reject(operation, input)
      _ -> {:error, :registration_unavailable}
    end
  end

  defp create_operation(attributes) do
    Ash.create(RegistrationOperation, attributes,
      action: :bind,
      domain: __MODULE__,
      authorize?: false
    )
  end

  defp read_operation(operation_id) do
    query = Ash.Query.filter(RegistrationOperation, operation_id == ^operation_id)

    case Ash.read(query, domain: __MODULE__, authorize?: false) do
      {:ok, [operation]} -> {:ok, operation}
      {:ok, []} -> {:ok, nil}
      {:ok, _} -> {:error, :registration_unavailable}
      {:error, _} -> {:error, :registration_unavailable}
    end
  end

  defp tombstone_if_bound(%RegistrationOperation{state: :bound} = operation),
    do: tombstone(operation)

  defp tombstone_if_bound(%RegistrationOperation{}), do: :ok

  defp tombstone(operation) do
    case Ash.update(operation, %{},
           action: :tombstone,
           domain: __MODULE__,
           authorize?: false
         ) do
      {:ok, _operation} -> :ok
      {:error, _} -> {:error, :registration_unavailable}
    end
  end

  defp validate_request(request, operation_id) do
    with {:ok, first_name} <- nonblank_text(Map.get(request, :first_name)),
         {:ok, surname} <- nonblank_text(Map.get(request, :surname)),
         {:ok, email_input} <- required_text(Map.get(request, :email)),
         {:ok, email} <- Email.canonicalize(email_input),
         {:ok, password} <- required_password(Map.get(request, :password)),
         {:ok, preferred_language} <- language(Map.get(request, :preferred_language)),
         true <- Map.get(request, :confirmed_age_18?) == true,
         {:ok, terms_version_id, privacy_version_id} <- legal_versions(request) do
      {:ok,
       %{
         operation_id: operation_id,
         first_name: first_name,
         surname: surname,
         email: email,
         password: password,
         preferred_language: preferred_language,
         acceptance_locale: preferred_language,
         confirmed_age_18?: true,
         terms_version_id: terms_version_id,
         privacy_version_id: privacy_version_id
       }}
    else
      _ -> {:error, :invalid_registration}
    end
  end

  defp operation_id(request) do
    with {:ok, operation_id} when is_binary(operation_id) <-
           Ecto.UUID.cast(Map.get(request, :operation_id)),
         {:ok, <<_timestamp::48, 4::4, _random_a::12, 2::2, _random_b::62>>} <-
           Ecto.UUID.dump(operation_id) do
      {:ok, operation_id}
    else
      _ -> {:error, :invalid_registration}
    end
  end

  defp nonblank_text(value) do
    with {:ok, value} <- required_text(value),
         true <- String.trim(value) != "" do
      {:ok, value}
    else
      _ -> {:error, :invalid_registration}
    end
  end

  defp required_text(value) when is_binary(value) and byte_size(value) > 0,
    do: {:ok, value}

  defp required_text(_), do: {:error, :invalid_registration}

  defp required_password(value) when is_binary(value) and byte_size(value) > 0,
    do: {:ok, value}

  defp required_password(_), do: {:error, :invalid_registration}

  defp language(:af), do: {:ok, :af}
  defp language(:en), do: {:ok, :en}
  defp language("af"), do: {:ok, :af}
  defp language("en"), do: {:ok, :en}
  defp language(_), do: {:error, :invalid_registration}

  defp legal_versions(request) do
    with {:ok, versions} <- NewYou.Content.Registration.legal_versions(),
         true <- Map.get(request, :terms_version_id) == versions.terms_version_id,
         true <- Map.get(request, :privacy_version_id) == versions.privacy_version_id do
      {:ok, versions.terms_version_id, versions.privacy_version_id}
    else
      _ -> {:error, :invalid_registration}
    end
  end

  defp password_matches?(%RegistrationOperation{} = operation, password) do
    operation.verifier_provider == @verifier_provider and
      operation.verifier_version == @verifier_version and
      is_binary(operation.password_verifier) and
      safe_password_verify(password, operation.password_verifier)
  end

  defp safe_password_verify(password, verifier) do
    AshAuthentication.Argon2Provider.valid?(password, verifier)
  rescue
    _ -> false
  end

  defp hash_password(password) do
    case AshAuthentication.Argon2Provider.hash(password) do
      {:ok, verifier} when is_binary(verifier) -> {:ok, verifier}
      _ -> {:error, :password_hash_failed}
    end
  rescue
    _ -> {:error, :password_hash_failed}
  end

  defp next_pmr do
    generator = Application.get_env(:new_you, :identity_pmr_generator, &PMR.generate/0)

    case generator.() do
      {:ok, pmr} when is_binary(pmr) ->
        if PMR.valid?(pmr), do: {:ok, pmr}, else: {:error, :generation_failed}

      _ ->
        {:error, :generation_failed}
    end
  rescue
    _ -> {:error, :generation_failed}
  end

  defp error_has_unique_field?(error, field) do
    case error do
      %Ash.Error.Changes.InvalidAttribute{field: ^field, private_vars: private_vars} ->
        Keyword.get(private_vars || [], :constraint_type) == :unique

      %{errors: errors} when is_list(errors) ->
        Enum.any?(errors, &error_has_unique_field?(&1, field))

      _ ->
        false
    end
  end

  defp operation_id_collision?(error) do
    error_has_unique_field?(error, :operation_id) or
      case error do
        %Ecto.ConstraintError{
          type: :unique,
          constraint: "registration_operations_opaque_operation_id_index"
        } ->
          true

        %{errors: errors} when is_list(errors) ->
          Enum.any?(errors, &operation_id_collision?/1)

        _ ->
          false
      end
  end

  defp now do
    clock = Application.get_env(:new_you, :identity_clock, &DateTime.utc_now/0)
    clock.() |> DateTime.truncate(:microsecond)
  end
end
