defmodule NewYou.Identity.FixtureCommercialGrants do
  @moduledoc false

  alias NewYou.{Audit, Repo}
  alias NewYou.Identity.{Account, IdentityGrant, PrivilegedAccess}

  @finance_scopes ~w(finance_inspect finance_correct_propose finance_correct_approve finance_correct_apply finance_reconcile finance_close)a
  @unavailable {:error, :commercial_grant_unavailable}

  def issue(credentials, approval_id, %{
        commercial_case_id: case_id,
        subject_account_id: subject_id,
        target_account_id: target_id,
        scope: scope,
        expires_at: %DateTime{} = expiry
      }) do
    transact(fn ->
      with {:ok, case_id} <- Ecto.UUID.cast(case_id),
           {:ok, subject_id} <- Ecto.UUID.cast(subject_id),
           {:ok, target_id} <- Ecto.UUID.cast(target_id),
           {role, approval_scope} <- issuing_scope(scope),
           {:ok, authority} <-
             authorize_issuer(
               credentials,
               approval_id,
               target_id,
               case_id,
               approval_scope,
               subject_id
             ),
           now = DateTime.utc_now(),
           :gt <- DateTime.compare(expiry, now),
           true <- DateTime.compare(expiry, authority.grant.expires_at) != :gt,
           {:ok, grant} <-
             Ash.create(
               IdentityGrant,
               %{
                 role: role,
                 scope: scope,
                 commercial_case_id: case_id,
                 subject_account_id: subject_id,
                 target_account_id: target_id,
                 approver_account_id: authority.actor.id,
                 approval_grant_id: authority.grant.id,
                 reason_code: :security_review,
                 starts_at: now,
                 expires_at: expiry
               },
               action: :approve_fixture_commercial_grant,
               authorize?: false
             ),
           {:ok, _} <- record_issue(grant, authority.session.id) do
        {:ok, grant}
      else
        _ -> @unavailable
      end
    end)
  end

  def issue(_, _, _), do: @unavailable

  def revoke(credentials, approval_id, grant_id) do
    transact(fn ->
      with {:ok, grant_id} <- Ecto.UUID.cast(grant_id),
           {:ok, %IdentityGrant{commercial_case_id: case_id} = grant} when is_binary(case_id) <-
             Ash.get(IdentityGrant, grant_id, authorize?: false),
           {_, approval_scope} <- issuing_scope(grant.scope),
           {:ok, authority} <-
             authorize_issuer(
               credentials,
               approval_id,
               grant.target_account_id,
               case_id,
               approval_scope,
               grant.subject_account_id
             ) do
        Ash.update(
          grant,
          %{actor_id: authority.actor.id, reason_code: :security_review},
          action: :revoke,
          authorize?: false
        )
      else
        _ -> @unavailable
      end
    end)
  end

  def authorize_locked(credentials, grant_id, target_id, case_id, scope, additional_accounts) do
    with {:ok, grant_id} <- Ecto.UUID.cast(grant_id),
         {:ok,
          %{
            grant: %IdentityGrant{
              scope: ^scope,
              commercial_case_id: ^case_id
            }
          } = authority} <-
           PrivilegedAccess.authorize_locked(
             credentials,
             grant_id,
             target_id,
             :commercial_case,
             additional_accounts
           ) do
      {:ok, authority}
    else
      _ -> @unavailable
    end
  end

  defp authorize_issuer(credentials, grant_id, target_id, case_id, scope, subject_id) do
    with {:ok, authority} <-
           authorize_locked(credentials, grant_id, target_id, case_id, scope, [subject_id]),
         true <- authority.actor.id != subject_id do
      {:ok, authority}
    else
      _ -> @unavailable
    end
  end

  defp issuing_scope(scope) when scope in @finance_scopes,
    do: {:finance, :approve_finance_commercial_grant}

  defp issuing_scope(:support_commercial_read), do: {:support, :approve_support_commercial_grant}
  defp issuing_scope(_), do: nil

  defp record_issue(grant, session_id) do
    Audit.establish_identity_security_obligation(%{
      source_operation_id: grant.id,
      source_occurred_at: grant.starts_at,
      evidence_type: :fixture_commercial_grant_approved,
      actor_id: grant.approver_account_id,
      target_id: grant.subject_account_id,
      grant_id: grant.id,
      session_id: session_id,
      case_id: grant.commercial_case_id,
      reason_code: grant.reason_code,
      outcome: :succeeded
    })
  end

  defp transact(fun) do
    Repo.without_query_telemetry(fn ->
      case Ash.transact([Account, IdentityGrant], fn ->
             case fun.() do
               {:ok, grant} -> grant
               _ -> Ash.DataLayer.rollback(IdentityGrant, :commercial_grant_unavailable)
             end
           end) do
        {:ok, %IdentityGrant{} = grant} -> {:ok, grant}
        _ -> @unavailable
      end
    end)
  end
end
