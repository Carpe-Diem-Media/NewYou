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
      add :purpose_active, :boolean, null: false
      add :used_purposes, {:array, :uuid}, null: false
      add :closed_at, :utc_datetime_usec
      add :recovery_receipt, :uuid
      add :retired, :boolean, null: false
      add :suppressed, :boolean, null: false
    end

    create unique_index(:fp004_lab_authorities, [:subject_id],
             name: :fp004_lab_authorities_subject_index
           )

    create unique_index(:fp004_lab_authorities, [:session_id],
             name: :fp004_lab_authorities_session_index
           )

    create table(:fp004_lab_events, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :subject_id, references(:fp004_lab_authorities, column: :subject_id, type: :uuid),
        null: false

      add :field, :text
      add :operation_id, :uuid, null: false
      add :kind, :text, null: false
      add :source, :text, null: false
      add :value, :text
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
      add :trigger_id, :uuid,
        generated: """
        ALWAYS AS (CASE WHEN field = 'conditional_trigger'
          AND (value = 'present' OR kind = 'retraction') THEN id END) STORED
        """
    end

    create unique_index(:fp004_lab_events, [:subject_id, :operation_id],
             name: :fp004_lab_events_operation_index
           )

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
               (field IS NULL AND (value IS NULL OR value IN ('synthetic', 'synthetic-a', 'synthetic-b'))) OR
               (field IS NOT NULL AND field IN (#{fields}) AND (
                 value IS NULL OR value IN ('negative', 'unknown', 'present') OR
                 (field = 'supplement' AND value = 'not_tested') OR
                 (field IN ('allergy', 'intolerance', 'supplement') AND value = 'prefer_not_to_answer')
               ))
             )
             """
           )

    create constraint(:fp004_lab_events, :fp004_lab_kind,
             check: """
             (kind = 'retraction' AND parent_id IS NOT NULL AND value IS NULL)
             OR (kind IN ('observation', 'correction') AND value IS NOT NULL
                 AND (kind = 'observation') = (parent_id IS NULL))
             """
           )
  end
end
