defmodule NewYou.FP004Lab.Protocol.Migration do
  use Ecto.Migration

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    create table(:fp004_protocol_obligations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :scope, :text, null: false
      add :version, :integer, null: false
      add :event, :text, null: false
      add :state, :text, null: false
    end

    create unique_index(:fp004_protocol_obligations, [:scope, :version])

    create table(:fp004_protocol_evidence, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :obligation_id, references(:fp004_protocol_obligations, type: :uuid), null: false
      add :event, :text, null: false
    end

    create unique_index(:fp004_protocol_evidence, [:obligation_id])

    create table(:fp004_protocol_scopes, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :scope, :text, null: false
      add :owner, :text, null: false
      add :withdrawals, :map, null: false, default: %{}
      add :clock_floor, :utc_datetime_usec
      add :active_version, :integer
      add :highest_version, :integer, null: false
      add :current_decision_id, :uuid
    end

    create unique_index(:fp004_protocol_scopes, [:scope])

    # Only fixed atoms from the protocol can enter these TEST constraints.
    pairs = NewYou.FP004Lab.Protocol.fixture_owners()
    scope_names = Enum.map_join(pairs, ", ", fn {scope, _} -> "'#{scope}'" end)
    valid_version = "scope IN (#{scope_names}) AND version IN (1, 2)"

    owners =
      Enum.map_join(pairs, " OR ", fn {scope, owner} ->
        "(scope = '#{scope}' AND owner = '#{owner}')"
      end)

    create constraint(:fp004_protocol_scopes, :fp004_protocol_closed_scope, check: owners)

    create table(:fp004_protocol_versions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :scope, :text, null: false
      add :version, :integer, null: false
      add :expires_at, :utc_datetime_usec, null: false
    end

    create unique_index(:fp004_protocol_versions, [:scope, :version])

    create constraint(:fp004_protocol_versions, :fp004_protocol_closed_version,
             check: valid_version
           )

    create table(:fp004_protocol_decisions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :scope, :text, null: false
      add :version, :integer, null: false
      add :fixture_case, :text, null: false
      add :context, :text, null: false
      add :outcome, :text, null: false
    end

    create unique_index(:fp004_protocol_decisions, [:scope, :version, :fixture_case, :context],
             name: :fp004_protocol_basis_index
           )

    create constraint(:fp004_protocol_decisions, :fp004_protocol_closed_decision,
             check:
               "#{valid_version} AND fixture_case IN ('a', 'b', 'c', 'd') AND context = 'not_requested' AND outcome IN ('eligible_automated', 'general_wellness_only', 'professional_review_required', 'insufficient_information')"
           )

    create table(:fp004_protocol_impacts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :decision_id, references(:fp004_protocol_decisions, type: :uuid), null: false
      add :fingerprint, :text, null: false
    end

    create unique_index(:fp004_protocol_impacts, [:decision_id, :fingerprint])

    create constraint(:fp004_protocol_impacts, :fp004_protocol_impact_fingerprint,
             check: "fingerprint ~ '^[0-9a-f]{64}$'"
           )
  end
end

# Separate disposable migration: preserve already-migrated LAB receipts and
# do not change the meaning of any original fixed-case row.
defmodule NewYou.FP004Lab.Protocol.ReassessmentMigration do
  use Ecto.Migration

  def up do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    alter table(:fp004_protocol_decisions) do
      add :review_operation, :text, null: false, default: "legacy"
      add :review_binding, :binary
    end

    drop index(:fp004_protocol_decisions, [], name: :fp004_protocol_basis_index)

    create unique_index(
             :fp004_protocol_decisions,
             [:scope, :version, :fixture_case, :context, :review_operation],
             name: :fp004_protocol_basis_index
           )

    create unique_index(:fp004_protocol_decisions, [:scope, :review_operation],
             name: :fp004_reassessment_operation,
             where: "review_operation <> 'legacy'"
           )

    create constraint(:fp004_protocol_decisions, :fp004_reassessment_minimum,
             check:
               "(review_operation = 'legacy' AND review_binding IS NULL) OR (review_operation <> 'legacy' AND review_binding IS NOT NULL AND octet_length(review_binding) = 32)"
           )
  end
end

defmodule NewYou.FP004Lab.Protocol.ScopeBindingMigration do
  use Ecto.Migration

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    alter table(:fp004_protocol_scopes) do
      add :subject, :uuid
      add :right, :uuid
    end
  end
end

defmodule NewYou.FP004Lab.Protocol.Fixture do
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{FP004Lab.Protocol, Repo}

  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    Sandbox.mode(Repo, :auto)

    try do
      result = Ecto.Migrator.up(Repo, 20_261_218_000_002, Protocol.Migration, log: false)
      true = result in [:ok, :already_up]

      result =
        Ecto.Migrator.up(Repo, 20_261_218_000_498, Protocol.ReassessmentMigration, log: false)

      true = result in [:ok, :already_up]

      result =
        Ecto.Migrator.up(Repo, 20_261_226_000_498, Protocol.ScopeBindingMigration, log: false)

      true = result in [:ok, :already_up]
      :ok
    after
      Sandbox.mode(Repo, :manual)
    end
  end
end
