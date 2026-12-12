defmodule NewYou.Repo.Migrations.ScheduleLegacyPaystackTestClaims do
  @moduledoc false

  use Ecto.Migration

  def up do
    schema = String.replace(prefix() || "public", "\"", "\"\"")
    attempts = ~s("#{schema}".commerce_hosted_dispatches)
    purchases = ~s("#{schema}".commerce_plan_purchases)
    payments = ~s("#{schema}".commerce_verified_payments)

    execute("""
    UPDATE #{attempts} AS dispatch
    SET verify_after = CURRENT_TIMESTAMP
    WHERE dispatch.provider = 'paystack'
      AND dispatch.integration = 'voelgoedwinkel'
      AND dispatch.environment = 'test'
      AND dispatch.claim_id IS NOT NULL
      AND dispatch.verify_round = 0
      AND dispatch.verify_after IS NULL
      AND NOT EXISTS (
        SELECT 1
        FROM #{purchases} AS purchase
        JOIN #{payments} AS payment
          ON payment.purchase_id = purchase.id AND payment.collection_kind = 'primary'
        WHERE purchase.attempt_id = dispatch.attempt_id
      )
    """)
  end

  # A restored schedule is live reconciliation work. Rolling back this marker
  # must not erase it, including reservations already made from that schedule.
  def down, do: :ok
end
