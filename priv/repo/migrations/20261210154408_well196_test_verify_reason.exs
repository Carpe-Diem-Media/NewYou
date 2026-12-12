defmodule NewYou.Repo.Migrations.Well196TestVerifyReason do
  use Ecto.Migration

  @prior_check """
  latest_verify_reason IS NULL OR (integration = 'voelgoedwinkel' AND claim_id IS NOT NULL
    AND latest_verify_reason IN ('awaiting_payment_evidence', 'payment_failed',
                                 'insufficient_funds', 'checkout_abandoned'))
  OR (integration = 'local_fixture' AND claim_id IS NOT NULL AND latest_verify_reason IN
    ('awaiting_payment_evidence', 'payment_failed', 'insufficient_funds', 'checkout_abandoned',
     'verifying', 'verification_unavailable'))
  """
  @test_check """
  OR (integration = 'voelgoedwinkel' AND environment = 'test' AND claim_id IS NOT NULL
    AND latest_verify_reason = 'verification_unavailable')
  """

  def up do
    drop constraint(:commerce_hosted_dispatches, :hosted_dispatch_latest_verify_reason)

    create constraint(:commerce_hosted_dispatches, :hosted_dispatch_latest_verify_reason,
             check: @prior_check <> @test_check
           )
  end

  def down do
    drop constraint(:commerce_hosted_dispatches, :hosted_dispatch_latest_verify_reason)

    create constraint(:commerce_hosted_dispatches, :hosted_dispatch_latest_verify_reason,
             check: @prior_check
           )
  end
end
