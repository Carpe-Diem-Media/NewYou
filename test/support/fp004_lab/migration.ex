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
      add :subject_id, :uuid, null: false
      add :field, :text
      add :activation_id, references(:fp004_lab_events, type: :uuid)
      add :operation_id, :uuid, null: false
      add :kind, :text, null: false
      add :source, :text, null: false
      add :value, :text, null: false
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

    fields = Enum.map_join(NewYou.FP004Lab.Intake.fields(), ", ", &"'#{&1}'")

    create constraint(:fp004_lab_events, :fp004_lab_source,
             check: """
             source = 'synthetic_self_report' AND
             (activation_id IS NOT NULL) = (field IS NOT DISTINCT FROM 'conditional_detail') AND (
               (field IS NULL AND value IN ('synthetic', 'synthetic-a', 'synthetic-b')) OR
               (field IS NOT NULL AND field IN (#{fields}) AND (
                 value IN ('negative', 'unknown', 'present') OR
                 (field = 'supplement' AND value = 'not_tested') OR
                 (field IN ('allergy', 'intolerance', 'supplement') AND value = 'prefer_not_to_answer')
               ))
             )
             """
           )

    create constraint(:fp004_lab_events, :fp004_lab_kind,
             check: "kind IN ('observation', 'correction', 'retraction')"
           )
  end
end
