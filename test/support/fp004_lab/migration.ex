defmodule NewYou.FP004Lab.Migration do
  use Ecto.Migration

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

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
      add :trigger_transition_id, :uuid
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

    create unique_index(:fp004_lab_authorities, [:id, :subject_id])

    create table(:fp004_lab_deletion_requests, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false

      add :authority_id,
          references(:fp004_lab_authorities, type: :uuid, with: [subject_id: :subject_id]),
          null: false

      add :generation, :integer, null: false
      add :state, :text, null: false
      add :event_ids, {:array, :uuid}, null: false
      add :copy_ids, {:array, :uuid}, null: false
      add :inventory_version, :integer, null: false
      add :confirmed_version, :integer
      add :requested_at, :utc_datetime_usec, null: false
      add :cancelled_at, :utc_datetime_usec
      add :executed_at, :utc_datetime_usec
      add :completed_at, :utc_datetime_usec
    end

    create unique_index(:fp004_lab_deletion_requests, [:id, :subject_id])

    create constraint(:fp004_lab_deletion_requests, :request_lifecycle,
             check: """
             (state = 'requested' AND cancelled_at IS NULL AND executed_at IS NULL AND completed_at IS NULL)
             OR (state = 'cancelled' AND cancelled_at IS NOT NULL AND cancelled_at >= requested_at
                 AND cancelled_at < requested_at + interval '14 days' AND executed_at IS NULL AND completed_at IS NULL)
             OR (executed_at IS NOT NULL AND executed_at >= requested_at + interval '14 days' AND cancelled_at IS NULL
                 AND ((state = 'pending' AND completed_at IS NULL)
                   OR (state = 'completed' AND completed_at IS NOT NULL AND completed_at >= executed_at
                       AND confirmed_version IS NOT NULL AND confirmed_version = inventory_version)))
             """
           )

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

    create constraint(:fp004_lab_exports, :export_lifecycle,
             check: """
             CASE state
               WHEN 'requested' THEN projection_digest IS NOT NULL AND capability_digest IS NULL AND released_at IS NULL
               WHEN 'ready' THEN projection_digest IS NOT NULL AND capability_digest IS NOT NULL AND released_at IS NULL
               WHEN 'released' THEN projection_digest IS NULL AND capability_digest IS NULL AND released_at IS NOT NULL
               WHEN 'revoked' THEN projection_digest IS NULL AND capability_digest IS NULL AND released_at IS NULL
               ELSE FALSE
             END
             AND (projection_digest IS NULL OR octet_length(projection_digest) = 32)
             AND (capability_digest IS NULL OR octet_length(capability_digest) = 32)
             """
           )

    create table(:fp004_export_admissions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :request_id, references(:fp004_lab_exports, type: :uuid), null: false
      add :binding, :binary, null: false
      add :phase, :text, null: false
    end

    create table(:fp004_export_observations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :admission_id, references(:fp004_export_admissions, type: :uuid), null: false
      add :kind, :text, null: false
      add :outcome, :text, null: false
    end

    create unique_index(:fp004_export_observations, [:admission_id, :kind])

    create table(:fp004_lab_representations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :payload, :text
      add :status, :text, null: false
      add :ack_version, :integer
      add :retired_version, :integer

      add :ack_request_id,
          references(:fp004_lab_deletion_requests, type: :uuid, with: [subject_id: :subject_id])
    end

    create constraint(:fp004_lab_representations, :copy_evidence,
             check: """
             (status = 'registered' AND ack_request_id IS NULL AND ack_version IS NULL AND payload IS NOT NULL)
             OR (ack_request_id IS NOT NULL AND ack_version IS NOT NULL AND
                ((status IN ('unresolved', 'failed') AND payload IS NOT NULL) OR (status = 'retired' AND payload IS NULL AND retired_version IS NOT NULL)))
             """
           )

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

      add :subject_id, references(:fp004_lab_authorities, column: :subject_id, type: :uuid),
        null: false

      add :field, :text
      add :operation_id, :uuid, null: false
      add :kind, :text, null: false
      add :source, :text, null: false
      add :value, :text
      add :disposition_version, :integer
      add :disposed_at, :utc_datetime_usec
      add :disposition, :text, null: false, default: "active"
      add :effective_at, :utc_datetime_usec, null: false
      add :version, :integer, null: false
      add :operation_at, :utc_datetime_usec, null: false
      add :recorded_at, :utc_datetime_usec, null: false
      add :reviewed_generation, :integer, null: false
      add :session_ref, :text, null: false
      add :right_ref, :text, null: false
      add :purpose_ref, :text, null: false

      # A withdrawal may reopen an earlier positive trigger. The locked owner
      # determines which transition currently permits a submission.
      # Independently retained detail can still reference an erased trigger.
      # Tombstones carry no category and never qualify as active evidence.
      add :trigger_id, :uuid,
        generated: """
        ALWAYS AS (CASE WHEN disposition = 'disposed' THEN id
          WHEN field = 'conditional_trigger'
          AND (value = 'present' OR kind = 'retraction') THEN id END) STORED
        """
    end

    create unique_index(:fp004_lab_events, [:subject_id, :operation_id],
             name: :fp004_lab_events_operation_index
           )

    create unique_index(:fp004_lab_events, [:id, :subject_id])

    create table(:fp004_lab_form_receipts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :subject_id, :uuid, null: false
      add :operation_id, :uuid, null: false

      add :event_id, references(:fp004_lab_events, type: :uuid, with: [subject_id: :subject_id]),
        null: false

      add :basis, :text, null: false
      add :unchanged, :boolean, null: false
    end

    create unique_index(:fp004_lab_form_receipts, [:subject_id, :operation_id])
    create unique_index(:fp004_lab_events, [:subject_id, :version])
    create unique_index(:fp004_lab_events, [:trigger_id, :subject_id])

    alter table(:fp004_lab_events) do
      add :activation_id,
          references(:fp004_lab_events,
            column: :trigger_id,
            type: :uuid,
            with: [subject_id: :subject_id],
            name: :fp004_lab_activation_trigger
          )

      # Nullable keys would skip composite FK checks on ordinary or generic events.
      add :lineage, :text,
        generated:
          "ALWAYS AS (coalesce(field, '') || ':' || coalesce(activation_id::text, '')) STORED"
    end

    create unique_index(:fp004_lab_events, [:id, :subject_id, :lineage])

    alter table(:fp004_lab_events) do
      add :parent_id,
          references(:fp004_lab_events,
            type: :uuid,
            with: [subject_id: :subject_id, lineage: :lineage],
            name: :fp004_lab_parent_subject
          )
    end

    create unique_index(:fp004_lab_events, [:parent_id])

    fields = Enum.map_join(NewYou.FP004Lab.Intake.fields(), ", ", &"'#{&1}'")

    create constraint(:fp004_lab_events, :fp004_lab_source,
             check: """
             source = 'synthetic_self_report' AND
             (activation_id IS NOT NULL) = (field IS NOT DISTINCT FROM 'conditional_detail') AND (
               (disposition = 'disposed' AND value IS NULL AND field IS NULL) OR
               (disposition IN ('active', 'protected', 'deferred', 'restricted') AND (
                 (field IS NULL AND (value IS NULL OR value IN ('synthetic', 'synthetic-a', 'synthetic-b'))) OR
                 (field IS NOT NULL AND field IN (#{fields}) AND (
                   value IS NULL OR value IN ('negative', 'unknown', 'present') OR
                   (field = 'supplement' AND value = 'not_tested') OR
                   (field IN ('allergy', 'intolerance', 'supplement') AND value = 'prefer_not_to_answer')
                 ))
               ))
             )
             """
           )

    create constraint(:fp004_lab_events, :fp004_lab_disposition,
             check: """
             (disposition IN ('active', 'protected')) = (disposition_version IS NULL) AND
             (disposition = 'disposed') = (disposed_at IS NOT NULL)
             """
           )

    create constraint(:fp004_lab_events, :fp004_lab_kind,
             check: """
             (kind = 'retraction' AND parent_id IS NOT NULL AND value IS NULL)
             OR (kind IN ('observation', 'correction') AND (value IS NOT NULL OR disposition = 'disposed')
                 AND (kind = 'observation') = (parent_id IS NULL))
             """
           )
  end
end
