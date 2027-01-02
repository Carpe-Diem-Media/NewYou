defmodule NewYou.Repo.Migrations.Well609SubmissionOwner do
  @moduledoc """
  Preserve prior attempts and financial observations; add exact immutable
  accepted-input, result and ordinary refund cutoff storage. Generated from
  native resource snapshots, with a protected populated rollback.
  """

  use Ecto.Migration

  def up do
    alter table(:temperament_attempts) do
      add :frozen_method_id, :text
      add :frozen_method_version, :bigint
      add :frozen_method_digest, :text
      add :frozen_source_digest, :text
    end

    create constraint(:temperament_attempts, :attempt_frozen_method,
             check: """
               ((frozen_method_id IS NULL AND frozen_method_version IS NULL AND frozen_method_digest IS NULL
               AND frozen_source_digest IS NULL) OR
              (accepted_at IS NOT NULL AND frozen_method_id IS NOT NULL AND length(frozen_method_id) BETWEEN 1 AND 48
               AND frozen_method_version IS NOT NULL AND frozen_method_version > 0
               AND frozen_method_digest IS NOT NULL AND frozen_method_digest ~ '^[a-f0-9]{64}$'
               AND frozen_source_digest IS NOT NULL AND frozen_source_digest ~ '^[a-f0-9]{64}$')) IS TRUE

             """
           )

    execute("""
    CREATE FUNCTION temperament_attempt_frozen_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF OLD.accepted_at IS NOT NULL AND
        ROW(NEW.recipient_id,NEW.purchase_id,NEW.right_id,NEW.claim_id,NEW.operation_id,
            NEW.author_id,NEW.candidate_id,NEW.locale,NEW.answers,NEW.feedback,NEW.last_edit,
            NEW.revision,NEW.started_at,NEW.started_scoring_at,NEW.deadline,NEW.warning_at,
            NEW.accepted_at,NEW.submission_operation_id,NEW.frozen_revision,NEW.frozen_candidate_digest,
            NEW.frozen_method_id,NEW.frozen_method_version,NEW.frozen_method_digest,NEW.frozen_source_digest)
        IS DISTINCT FROM
        ROW(OLD.recipient_id,OLD.purchase_id,OLD.right_id,OLD.claim_id,OLD.operation_id,
            OLD.author_id,OLD.candidate_id,OLD.locale,OLD.answers,OLD.feedback,OLD.last_edit,
            OLD.revision,OLD.started_at,OLD.started_scoring_at,OLD.deadline,OLD.warning_at,
            OLD.accepted_at,OLD.submission_operation_id,OLD.frozen_revision,OLD.frozen_candidate_digest,
            OLD.frozen_method_id,OLD.frozen_method_version,OLD.frozen_method_digest,OLD.frozen_source_digest)
      THEN RAISE EXCEPTION 'accepted assessment input is immutable' USING ERRCODE = '23514'; END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_attempt_frozen_immutable BEFORE UPDATE ON temperament_attempts FOR EACH ROW EXECUTE FUNCTION temperament_attempt_frozen_immutable();
    """)

    create table(:temperament_assessment_results, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :submission_operation_id, :uuid, null: false
      add :candidate_id, :uuid, null: false
      add :candidate_version, :bigint, null: false
      add :candidate_digest, :text, null: false
      add :method_id, :text, null: false
      add :method_version, :bigint, null: false
      add :method_digest, :text, null: false
      add :source_digest, :text, null: false
      add :locale, :text, null: false
      add :frozen_revision, :bigint, null: false
      add :accepted_at, :"timestamptz(6)", null: false
      add :projection, :map, null: false

      add :attempt_id,
          references(:temperament_attempts,
            column: :id,
            name: "temperament_assessment_results_attempt_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create unique_index(:temperament_assessment_results, [:attempt_id],
             name: "temperament_assessment_results_attempt_index"
           )

    create constraint(:temperament_assessment_results, :assessment_result_provenance,
             check: """
               (candidate_version > 0 AND method_version > 0 AND frozen_revision >= 0
               AND locale IN ('en','af') AND candidate_digest ~ '^[a-f0-9]{64}$'
               AND method_digest ~ '^[a-f0-9]{64}$' AND source_digest ~ '^[a-f0-9]{64}$'
               AND jsonb_typeof(projection) = 'object' AND jsonb_typeof(projection->'raw') = 'object'
               AND jsonb_typeof(projection->'fractions') = 'object'
               AND jsonb_typeof(projection->'rank_groups') = 'array') IS TRUE

             """
           )

    execute("""
    CREATE FUNCTION temperament_assessment_result_guard() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION 'assessment result is immutable' USING ERRCODE = '23514';
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM temperament_attempts a JOIN temperament_candidates c
          ON c.id=a.candidate_id AND c.author_id=a.author_id AND c.digest=a.frozen_candidate_digest
        WHERE a.id=NEW.attempt_id AND a.accepted_at=NEW.accepted_at
          AND a.submission_operation_id=NEW.submission_operation_id
          AND a.candidate_id=NEW.candidate_id AND c.version=NEW.candidate_version
          AND a.frozen_candidate_digest=NEW.candidate_digest
          AND a.frozen_method_id=NEW.method_id AND a.frozen_method_version=NEW.method_version
          AND a.frozen_method_digest=NEW.method_digest AND a.frozen_source_digest=NEW.source_digest
          AND a.locale=NEW.locale AND a.frozen_revision=NEW.frozen_revision
      ) THEN
        RAISE EXCEPTION 'assessment result provenance does not match accepted input' USING ERRCODE = '23514';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_assessment_result_guard BEFORE INSERT OR UPDATE ON temperament_assessment_results FOR EACH ROW EXECUTE FUNCTION temperament_assessment_result_guard();
    """)

    alter table(:commerce_assessment_admissions) do
      add :ordinary_refund_cutoff_at, :"timestamptz(6)"
    end

    create constraint(:commerce_assessment_admissions, :assessment_admission_ordinary_cutoff,
             check: """
               (ordinary_refund_cutoff_at IS NULL OR (state = 'reconciled' AND resolution_id IS NOT NULL AND ordinary_refund_cutoff_at >= resolved_at)) IS TRUE
             """
           )

    execute("""
    CREATE FUNCTION assessment_ordinary_cutoff_immutable() RETURNS trigger
    LANGUAGE plpgsql SET search_path = pg_catalog AS $$
    BEGIN
      IF ((OLD.state='pending' AND NEW.state IN ('paid','nonpayable')) OR
          (OLD.state='paid' AND NEW.state='reconciled')) AND
         to_jsonb(NEW) - ARRAY['state','resolved_at','resolution_id'] =
         to_jsonb(OLD) - ARRAY['state','resolved_at','resolution_id'] THEN
        RETURN NEW;
      END IF;

      IF OLD.state='reconciled' AND NEW.state='reconciled'
         AND OLD.ordinary_refund_cutoff_at IS NULL AND NEW.ordinary_refund_cutoff_at IS NOT NULL
         AND to_jsonb(NEW) - 'ordinary_refund_cutoff_at' = to_jsonb(OLD) - 'ordinary_refund_cutoff_at'
         AND EXISTS (SELECT 1 FROM public.temperament_attempts a
                     WHERE a.purchase_id=OLD.purchase_id AND a.recipient_id=OLD.recipient_id
                       AND a.right_id=OLD.resolution_id AND a.accepted_at=NEW.ordinary_refund_cutoff_at
                       AND a.frozen_method_id IS NOT NULL AND a.state='active') THEN
        RETURN NEW;
      END IF;

      RAISE EXCEPTION 'immutable assessment admission evidence or invalid lifecycle transition'
        USING ERRCODE = '23514', CONSTRAINT = 'well197_history_update';
    END;
    $$;
    """)

    execute("""
    DROP TRIGGER well197_guard_update ON commerce_assessment_admissions;
    """)

    execute("""
    CREATE TRIGGER well197_guard_update BEFORE UPDATE ON commerce_assessment_admissions FOR EACH ROW EXECUTE FUNCTION assessment_ordinary_cutoff_immutable();
    """)

    alter table(:commerce_fixture_refunds) do
      add :ordinary_assessment, :boolean, null: false, default: false
    end

    create constraint(:commerce_fixture_refunds, :fixture_refund_ordinary_assessment,
             check: """
               NOT ordinary_assessment OR allocation = 'assessment'
             """
           )
  end

  def down do
    execute(
      "LOCK TABLE commerce_plan_purchases, commerce_assessment_admissions, commerce_fixture_refunds, temperament_attempts, temperament_assessment_results IN ACCESS EXCLUSIVE MODE"
    )

    execute """
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM commerce_assessment_admissions WHERE ordinary_refund_cutoff_at IS NOT NULL)
        OR EXISTS (SELECT 1 FROM commerce_fixture_refunds WHERE ordinary_assessment)
        OR EXISTS (SELECT 1 FROM temperament_attempts WHERE frozen_method_id IS NOT NULL)
        OR EXISTS (SELECT 1 FROM temperament_assessment_results)
      THEN
        RAISE EXCEPTION 'retained accepted assessment or classified ordinary correction requires forward recovery';
      END IF;
    END $$;
    """

    drop_if_exists constraint(:commerce_fixture_refunds, :fixture_refund_ordinary_assessment)

    alter table(:commerce_fixture_refunds) do
      remove :ordinary_assessment
    end

    execute("""
    DROP TRIGGER well197_guard_update ON commerce_assessment_admissions;
    """)

    execute("""
    CREATE TRIGGER well197_guard_update BEFORE UPDATE ON commerce_assessment_admissions FOR EACH ROW EXECUTE FUNCTION public.well197_guard_update();
    """)

    execute("""
    DROP FUNCTION assessment_ordinary_cutoff_immutable();
    """)

    drop_if_exists constraint(
                     :commerce_assessment_admissions,
                     :assessment_admission_ordinary_cutoff
                   )

    alter table(:commerce_assessment_admissions) do
      remove :ordinary_refund_cutoff_at
    end

    execute("""
    DROP TRIGGER temperament_assessment_result_guard ON temperament_assessment_results;
    """)

    execute("""
    DROP FUNCTION temperament_assessment_result_guard();
    """)

    drop_if_exists constraint(:temperament_assessment_results, :assessment_result_provenance)

    drop constraint(
           :temperament_assessment_results,
           "temperament_assessment_results_attempt_id_fkey"
         )

    drop_if_exists unique_index(:temperament_assessment_results, [:attempt_id],
                     name: "temperament_assessment_results_attempt_index"
                   )

    drop table(:temperament_assessment_results)

    execute("""
    DROP TRIGGER temperament_attempt_frozen_immutable ON temperament_attempts;
    """)

    execute("""
    DROP FUNCTION temperament_attempt_frozen_immutable();
    """)

    drop_if_exists constraint(:temperament_attempts, :attempt_frozen_method)

    alter table(:temperament_attempts) do
      remove :frozen_source_digest
      remove :frozen_method_digest
      remove :frozen_method_version
      remove :frozen_method_id
    end
  end
end
