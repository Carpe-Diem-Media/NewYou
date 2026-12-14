defmodule NewYou.Identity.PricingGrants do
  @moduledoc "Identity-owned synthetic pricing grant issuance for isolated test development."

  if Mix.env() == :test do
    alias NewYou.Identity.{Account, IdentityGrant, PrivilegedAccess}

    @approval_scopes %{
      pricing_read: :approve_pricing_read,
      pricing_draft: :approve_pricing_draft,
      pricing_approve: :approve_pricing_approve,
      pricing_allocation_approve: :approve_pricing_allocation_approve,
      pricing_withdraw: :approve_pricing_withdraw
    }

    @doc "Issues a synthetic grant after an independent, currently scoped approver authenticates."
    @spec issue(
            NewYou.Identity.session_credentials(),
            Ecto.UUID.t(),
            Ecto.UUID.t(),
            atom(),
            DateTime.t()
          ) ::
            {:ok, IdentityGrant.t()} | {:error, :forbidden}
    def issue(credentials, approval_id, subject_id, scope, expires_at) do
      with {:ok, approval_scope} <- Map.fetch(@approval_scopes, scope),
           {:ok, {:ok, grant}} <-
             Ash.transact([Account, IdentityGrant], fn ->
               issue_locked(
                 credentials,
                 approval_id,
                 subject_id,
                 scope,
                 approval_scope,
                 expires_at
               )
             end) do
        {:ok, grant}
      else
        _ -> {:error, :forbidden}
      end
    end

    defp issue_locked(credentials, approval_id, subject_id, scope, approval_scope, expires_at) do
      with {:ok, authority} <-
             PrivilegedAccess.authorize_locked(
               credentials,
               approval_id,
               subject_id,
               :pricing
             ),
           true <- authority.actor.id != subject_id,
           true <- authority.grant.scope == approval_scope,
           true <- match?(%DateTime{}, expires_at),
           now = DateTime.utc_now(),
           :gt <- DateTime.compare(expires_at, now),
           true <- DateTime.compare(expires_at, authority.grant.expires_at) != :gt,
           {:ok, grant} <-
             Ash.create(
               IdentityGrant,
               %{
                 role: :pricing,
                 scope: scope,
                 subject_account_id: subject_id,
                 target_account_id: subject_id,
                 approver_account_id: authority.actor.id,
                 approval_grant_id: authority.grant.id,
                 reason_code: :security_review,
                 starts_at: now,
                 expires_at: expires_at
               },
               action: :provision_fixture_pricing_grant,
               authorize?: false
             ) do
        {:ok, grant}
      else
        _ -> {:error, :forbidden}
      end
    end
  end
end
