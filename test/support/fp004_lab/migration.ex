defmodule NewYou.FP004Lab.Migration do
  use Ecto.Migration

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    create table(:fp004_export_admissions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :request_id, :uuid, null: false
    end

    create table(:fp004_export_observations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :admission_id, references(:fp004_export_admissions, type: :uuid), null: false
      add :outcome, :text, null: false
    end

    create unique_index(:fp004_export_observations, [:admission_id])

    create table(:fp004_lab_authorities, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :session_id, :uuid, null: false
      add :right_id, :uuid, null: false
      add :purpose_id, :uuid, null: false
      add :owner_id, :uuid, null: false
      add :generation, :integer, null: false
      add :reviewed_generation, :integer, null: false
      add :review_id, :uuid
      add :purpose_active, :boolean, null: false
      add :used_purposes, {:array, :uuid}, null: false
      add :closed_at, :utc_datetime_usec
      add :recovery_receipt, :uuid
      add :deletion_request_id, :uuid
      add :retired, :boolean, null: false
      add :suppressed, :boolean, null: false
    end

    create unique_index(:fp004_lab_authorities, [:subject_id],
             name: :fp004_lab_authorities_subject_index
           )

    create unique_index(:fp004_lab_authorities, [:session_id],
             name: :fp004_lab_authorities_session_index
           )

    create table(:fp004_lab_deletion_requests, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :authority_id, references(:fp004_lab_authorities, type: :uuid), null: false
      add :generation, :integer, null: false
      add :state, :text, null: false
      add :requested_at, :utc_datetime_usec, null: false
      add :cancelled_at, :utc_datetime_usec
      add :executed_at, :utc_datetime_usec
      add :completed_at, :utc_datetime_usec
    end

    create table(:fp004_lab_exports, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :authority_id, references(:fp004_lab_authorities, type: :uuid), null: false
      add :generation, :integer, null: false
      add :credential_digest, :binary, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :state, :text, null: false
      add :capability_digest, :binary
      add :projection_digest, :binary
      add :released_at, :utc_datetime_usec
    end

    create table(:fp004_lab_representations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :ack_request_id, references(:fp004_lab_deletion_requests, type: :uuid)
    end

    create table(:fp004_lab_policies, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :family_id, :uuid, null: false
      add :version, :integer, null: false
      add :mode, :text, null: false
      add :reason, :text, null: false
      add :authority_id, references(:fp004_lab_authorities, type: :uuid), null: false
      add :issued_at, :utc_datetime_usec, null: false
      add :purpose_id, :uuid
    end

    create unique_index(:fp004_lab_policies, [:subject_id, :family_id, :version],
             name: :fp004_lab_policies_family_index
           )

    create table(:fp004_lab_holds, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :family_id, :uuid, null: false
      add :reason, :text, null: false
      add :authority_id, references(:fp004_lab_authorities, type: :uuid), null: false
      add :issued_at, :utc_datetime_usec, null: false
      add :review_at, :utc_datetime_usec, null: false
      add :released_at, :utc_datetime_usec
    end

    create table(:fp004_lab_events, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :field, :text
      add :operation_id, :uuid, null: false
      add :kind, :text, null: false
      add :source, :text, null: false
      add :value, :text
      add :disposition_version, :integer
      add :disposed_at, :utc_datetime_usec
      add :disposition, :text, null: false, default: "active"
      add :parent_id, references(:fp004_lab_events, type: :uuid), null: true
      add :effective_at, :utc_datetime_usec, null: false
      add :version, :integer, null: false
      add :operation_at, :utc_datetime_usec, null: false
      add :known_at, :utc_datetime_usec, null: false
    end

    create unique_index(:fp004_lab_events, [:subject_id, :operation_id],
             name: :fp004_lab_events_operation_index
           )

    create unique_index(:fp004_lab_events, [:subject_id, :version])
    create unique_index(:fp004_lab_events, [:parent_id])

    create constraint(:fp004_lab_events, :fp004_lab_source,
             check: """
             source = 'synthetic_self_report' AND (
               (disposition = 'disposed' AND value IS NULL AND field IS NULL) OR
               (disposition IN ('active', 'deferred', 'restricted') AND value IS NOT NULL AND (
                 (field IS NULL AND value IN ('synthetic', 'synthetic-a', 'synthetic-b')) OR
                 (field IS NOT NULL AND value IN ('negative', 'unknown', 'present', 'not_tested', 'prefer_not_to_answer'))
               ))
             )
             """
           )

    create constraint(:fp004_lab_events, :fp004_lab_kind,
             check: "kind IN ('observation', 'correction', 'retraction')"
           )
  end
end
