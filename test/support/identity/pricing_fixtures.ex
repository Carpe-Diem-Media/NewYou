defmodule NewYou.PricingFixtures do
  @moduledoc false
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Proof.P813HoldFixture

  def operator(exclude \\ []) do
    subject = P813HoldFixture.factor_member()
    approver = P813HoldFixture.factor_member()
    provisioner = P813HoldFixture.member()
    now = DateTime.utc_now()

    {:ok, :ok} = P813HoldFixture.step_up(approver, :pricing)

    for {scope, approval_scope} <- [
          pricing_read: :approve_pricing_read,
          pricing_draft: :approve_pricing_draft,
          pricing_approve: :approve_pricing_approve,
          pricing_allocation_approve: :approve_pricing_allocation_approve,
          pricing_withdraw: :approve_pricing_withdraw
        ],
        scope not in exclude do
      base = %{
        target_account_id: subject.id,
        reason_code: :security_review,
        starts_at: DateTime.add(now, -60),
        expires_at: DateTime.add(now, 3600)
      }

      approval =
        Ash.create!(
          IdentityGrant,
          Map.merge(base, %{
            role: :pricing_grant_approver,
            scope: approval_scope,
            subject_account_id: approver.id,
            approver_account_id: provisioner.id
          }),
          action: :provision_fixture_pricing_grant,
          authorize?: false
        )

      {:ok, _} =
        NewYou.Identity.PricingGrants.issue(
          approver.credentials,
          approval.id,
          subject.id,
          scope,
          base.expires_at
        )
    end

    {:ok, :ok} = P813HoldFixture.step_up(subject, :pricing)
    subject.credentials
  end
end
