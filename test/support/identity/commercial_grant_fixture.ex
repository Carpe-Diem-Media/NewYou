defmodule NewYou.Identity.CommercialGrantFixture do
  @moduledoc false

  alias NewYou.Identity
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Proof.P813HoldFixture

  def approve(case_id, target, approver, provisioner, scope) do
    now = DateTime.utc_now()

    Ash.create!(
      IdentityGrant,
      %{
        role: :commercial_grant_approver,
        scope: scope,
        commercial_case_id: case_id,
        subject_account_id: approver.id,
        target_account_id: target,
        approver_account_id: provisioner.id,
        reason_code: :security_review,
        starts_at: now,
        expires_at: DateTime.add(now, 600, :second)
      },
      action: :provision_fixture_commercial_approver,
      authorize?: false
    )
  end

  def issue!(approver, grant, subject, scope) do
    {:ok, grant} =
      Identity.issue_fixture_commercial_grant(approver.credentials, grant.id, %{
        scope: scope,
        commercial_case_id: grant.commercial_case_id,
        target_account_id: grant.target_account_id,
        subject_account_id: subject.id,
        expires_at: DateTime.add(DateTime.utc_now(), 300, :second)
      })

    grant
  end

  def step_up!(actor) do
    {:ok, :ok} = P813HoldFixture.step_up(actor, :commercial_case)
    actor.credentials
  end
end
