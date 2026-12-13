defmodule NewYou.Repo.Migrations.Well211PricingAudit do
  use Ecto.Migration

  def change do
    create table(:audit_pricing_attempts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :purpose, :text, null: false, default: "pricing_management"
      add :request_id, :uuid, null: false
      add :actor_id, :uuid, null: false
      add :grant_id, :uuid, null: false
      add :grant_version, :bigint, null: false
      add :operation, :text, null: false
      add :target_id, :uuid
      add :expected_id, :uuid
      add :changes, :map, null: false, default: %{}
      add :completed, :boolean, null: false, default: false
      add :result_id, :uuid
      add :created_at, :utc_datetime_usec, null: false
    end

    create unique_index(:audit_pricing_attempts, [:request_id],
             name: "audit_pricing_attempts_request_index"
           )

    create constraint(:audit_pricing_attempts, :audit_pricing_attempts_operation,
             check: "operation IN ('read', 'draft', 'allocation_approve', 'approve', 'withdraw')"
           )

    create constraint(:audit_pricing_attempts, :audit_pricing_attempts_version,
             check: "grant_version > 0"
           )

    create constraint(:audit_pricing_attempts, :audit_pricing_attempts_receipt,
             check:
               "(NOT completed AND result_id IS NULL) OR (completed AND (operation = 'read' OR result_id IS NOT NULL))"
           )

    create constraint(:audit_pricing_attempts, :audit_pricing_attempts_purpose,
             check: "purpose = 'pricing_management'"
           )

    create table(:audit_pricing_denials, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :operation, :text, null: false
      add :target_id, :uuid
      add :actor_id, :uuid
      add :created_at, :utc_datetime_usec, null: false
    end

    create constraint(:audit_pricing_denials, :audit_pricing_denials_operation,
             check: "operation IN ('read', 'draft', 'allocation_approve', 'approve', 'withdraw')"
           )

    create table(:audit_pricing_outcomes, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :attempt_id, references(:audit_pricing_attempts, type: :uuid), null: false
      add :outcome, :text, null: false
      add :created_at, :utc_datetime_usec, null: false
    end

    create unique_index(:audit_pricing_outcomes, [:attempt_id],
             name: "audit_pricing_outcomes_attempt_index"
           )

    create constraint(:audit_pricing_outcomes, :audit_pricing_outcomes_kind,
             check: "outcome IN ('failed', 'succeeded')"
           )
  end
end
