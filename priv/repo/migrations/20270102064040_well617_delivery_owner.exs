defmodule NewYou.Repo.Migrations.Well617DeliveryOwner do
  @moduledoc """
  Separate native qualifying availability, minimal retained delivery history
  and exact original Entitlements consumption, with protected rollback.
  """

  use Ecto.Migration

  def up do
    alter table(:temperament_attempts) do
      add :delivery_id, :uuid
    end

    drop_if_exists constraint(:temperament_attempts, :attempt_unclaimed)

    drop_if_exists constraint(:temperament_attempts, :attempt_frozen_submission)

    create constraint(:temperament_attempts, :attempt_unclaimed,
             check: """
               state IN ('active','expired','closed','delivered') AND locale IN ('en','af')
             """
           )

    create constraint(:temperament_attempts, :attempt_frozen_submission,
             check: """
               ((accepted_at IS NULL AND frozen_revision IS NULL AND submission_operation_id IS NULL
               AND frozen_candidate_digest IS NULL) OR
              (accepted_at IS NOT NULL AND frozen_revision IS NOT NULL AND submission_operation_id IS NOT NULL
               AND frozen_candidate_digest IS NOT NULL AND frozen_candidate_digest ~ '^[a-f0-9]{64}$'
               AND state IN ('active','delivered') AND NOT recovery_required AND claim_id IS NOT NULL
               AND frozen_revision >= 0 AND frozen_revision = revision AND accepted_at >= started_scoring_at AND accepted_at < deadline)) IS TRUE

             """
           )

    create constraint(:temperament_attempts, :attempt_delivered_receipt,
             check: """
               ((delivery_id IS NULL AND state<>'delivered') OR
               (delivery_id IS NOT NULL AND state='delivered' AND accepted_at IS NOT NULL
                 AND frozen_method_id IS NOT NULL AND NOT recovery_required)) IS TRUE

             """
           )

    create table(:temperament_assessment_availabilities, primary_key: false) do
      add :id, :uuid, null: false, primary_key: true
      add :attempt_id, :uuid, null: false
      add :recipient_id, :uuid, null: false
      add :purchase_id, :uuid, null: false
      add :right_id, :uuid, null: false
      add :claim_id, :uuid, null: false
      add :operation_id, :uuid, null: false
      add :successful_at, :"timestamptz(6)", null: false
      add :authority_receipt_digest, :text, null: false

      add :report_id,
          references(:temperament_assessment_reports,
            column: :id,
            name: "temperament_assessment_availabilities_report_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create unique_index(:temperament_assessment_availabilities, [:attempt_id],
             name: "temperament_assessment_availabilities_attempt_index"
           )

    create unique_index(:temperament_assessment_availabilities, [:recipient_id, :operation_id],
             name: "temperament_assessment_availabilities_recipient_operation_index"
           )

    create unique_index(:temperament_assessment_availabilities, [:report_id],
             name: "temperament_assessment_availabilities_report_index"
           )

    create constraint(:temperament_assessment_availabilities, :assessment_availability_receipt,
             check: """
               authority_receipt_digest ~ '^[a-f0-9]{64}$'
             """
           )

    alter table(:entitlements_plan_rights) do
      add :consumed_delivery_id, :uuid
      add :consumed_at, :"timestamptz(6)"
    end

    drop_if_exists constraint(:entitlements_plan_rights, :entitlements_plan_rights_state)

    create constraint(:entitlements_plan_rights, :entitlements_plan_rights_state,
             check: """
               state IN ('held_unconsumed', 'suspended', 'ended', 'consumed')
             """
           )

    create constraint(:entitlements_plan_rights, :assessment_consumed_receipt,
             check: """
               ((consumed_delivery_id IS NULL AND consumed_at IS NULL AND state <> 'consumed') OR
              (consumed_delivery_id IS NOT NULL AND consumed_at IS NOT NULL AND component='assessment'
               AND claim_id IS NOT NULL AND state IN ('consumed','suspended','ended'))) IS TRUE

             """
           )

    create index(:entitlements_plan_rights, [:consumed_delivery_id],
             unique: true,
             where: "consumed_delivery_id IS NOT NULL"
           )

    create table(:temperament_assessment_delivery_history, primary_key: false) do
      add :id, :uuid, null: false, primary_key: true
      add :recipient_id, :uuid, null: false
      add :purchase_id, :uuid, null: false
      add :right_id, :uuid, null: false
      add :claim_id, :uuid, null: false
      add :successful_at, :"timestamptz(6)", null: false
      add :authority_receipt_digest, :text, null: false
      add :retention_class, :text, null: false, default: "synthetic_minimum_history"
    end

    create unique_index(:temperament_assessment_delivery_history, [:claim_id],
             name: "temperament_assessment_delivery_history_original_claim_index"
           )

    create unique_index(:temperament_assessment_delivery_history, [:right_id],
             name: "temperament_assessment_delivery_history_original_right_index"
           )

    create constraint(
             :temperament_assessment_delivery_history,
             :native_successful_delivery_receipt,
             check: """
               authority_receipt_digest ~ '^[a-f0-9]{64}$' AND retention_class='synthetic_minimum_history'
             """
           )

    create index(:temperament_assessment_delivery_history, [:recipient_id, :successful_at])

    execute("""
    CREATE FUNCTION assessment_delivered_attempt_guard() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF TG_OP='INSERT' THEN
        IF NEW.delivery_id IS NOT NULL THEN
          RAISE EXCEPTION 'completion requires original owner transition' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
      END IF;
      IF OLD.delivery_id IS NOT NULL AND (NEW.delivery_id IS DISTINCT FROM OLD.delivery_id OR NEW.state IS DISTINCT FROM OLD.state) THEN
        RAISE EXCEPTION 'delivered assessment cannot reopen or replace original delivery' USING ERRCODE='23514';
      END IF;
      IF OLD.delivery_id IS NULL AND NEW.delivery_id IS NOT NULL AND
        (OLD.state<>'active' OR NEW.state<>'delivered' OR OLD.frozen_method_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM public.temperament_assessment_availabilities a
          JOIN public.temperament_assessment_delivery_history h ON h.id=a.id
          JOIN public.entitlements_plan_rights e ON e.id=a.right_id
          WHERE a.id=NEW.delivery_id AND a.attempt_id=OLD.id AND a.recipient_id=OLD.recipient_id
            AND a.purchase_id=OLD.purchase_id AND a.right_id=OLD.right_id AND a.claim_id=OLD.claim_id
            AND e.consumed_delivery_id=a.id AND e.state='consumed' AND e.consumed_at=a.successful_at
            AND h.successful_at=e.consumed_at AND h.right_id=e.id AND h.claim_id=e.claim_id
            AND h.recipient_id=e.recipient_id AND h.purchase_id=e.purchase_id
        )) THEN RAISE EXCEPTION 'delivered attempt requires original complete consumed availability' USING ERRCODE='23514'; END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER assessment_delivered_attempt_guard BEFORE INSERT OR UPDATE ON temperament_attempts FOR EACH ROW EXECUTE FUNCTION assessment_delivered_attempt_guard();
    """)

    execute("""
    CREATE FUNCTION assessment_availability_completed_transaction() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM public.temperament_assessment_delivery_history h
        JOIN public.entitlements_plan_rights e ON e.id=NEW.right_id
        JOIN public.temperament_attempts a ON a.id=NEW.attempt_id
        WHERE h.id=NEW.id AND h.successful_at=NEW.successful_at AND h.right_id=NEW.right_id
          AND h.claim_id=NEW.claim_id AND h.recipient_id=NEW.recipient_id AND h.purchase_id=NEW.purchase_id
          AND e.consumed_delivery_id=NEW.id AND e.consumed_at=NEW.successful_at
          AND e.claim_id=NEW.claim_id AND a.delivery_id=NEW.id AND a.state='delivered'
      ) THEN RAISE EXCEPTION 'committed availability requires exact same native history and consumption' USING ERRCODE='23514'; END IF;
      RETURN NULL;
    END;
    $$;
    """)

    execute("""
    CREATE CONSTRAINT TRIGGER assessment_availability_completed_transaction AFTER INSERT ON temperament_assessment_availabilities DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION assessment_availability_completed_transaction();
    """)

    execute("""
    CREATE FUNCTION assessment_availability_provenance() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM public.temperament_assessment_reports p
        JOIN public.temperament_assessment_results r ON r.id=p.result_id
        JOIN public.temperament_attempts a ON a.id=r.attempt_id
        JOIN public.entitlements_plan_rights e ON e.id=a.right_id
        WHERE p.id=NEW.report_id AND a.id=NEW.attempt_id AND a.state='active'
          AND a.frozen_method_id IS NOT NULL AND a.accepted_at<=NEW.successful_at
          AND a.recipient_id=NEW.recipient_id AND a.purchase_id=NEW.purchase_id
          AND a.right_id=NEW.right_id AND a.claim_id=NEW.claim_id
          AND e.recipient_id=NEW.recipient_id AND e.purchase_id=NEW.purchase_id
          AND e.claim_id=NEW.claim_id AND e.component='assessment'
          AND e.state='held_unconsumed' AND e.consumed_delivery_id IS NULL
          AND EXISTS(SELECT 1 FROM public.content_assessment_interpretation_publications WHERE interpretation_id=p.interpretation_id AND stage='published')
          AND NOT EXISTS(SELECT 1 FROM public.content_assessment_interpretation_publications WHERE interpretation_id=p.interpretation_id AND stage='withdrawn')
      ) THEN RAISE EXCEPTION 'availability requires exact held report claim' USING ERRCODE='23514';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER assessment_availability_provenance BEFORE INSERT ON temperament_assessment_availabilities FOR EACH ROW EXECUTE FUNCTION assessment_availability_provenance();
    """)

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_availabilities FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    execute("""
    CREATE FUNCTION assessment_consumed_right_guard() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF TG_OP='INSERT' THEN
        IF NEW.consumed_delivery_id IS NOT NULL THEN
          RAISE EXCEPTION 'completion requires original owner transition' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
      END IF;
      IF OLD.consumed_delivery_id IS NOT NULL AND
        (ROW(NEW.consumed_delivery_id,NEW.consumed_at,NEW.claim_id,NEW.purchase_id,NEW.payment_id,NEW.recipient_id,NEW.component)
         IS DISTINCT FROM
         ROW(OLD.consumed_delivery_id,OLD.consumed_at,OLD.claim_id,OLD.purchase_id,OLD.payment_id,OLD.recipient_id,OLD.component)
         OR (OLD.state='ended' AND NEW.state IS DISTINCT FROM OLD.state)) THEN
        RAISE EXCEPTION 'consumed assessment evidence is immutable' USING ERRCODE='23514';
      END IF;
      IF OLD.consumed_delivery_id IS NULL AND NEW.consumed_delivery_id IS NOT NULL AND
        (OLD.state<>'held_unconsumed' OR NEW.state<>'consumed' OR
         ROW(NEW.claim_id,NEW.purchase_id,NEW.payment_id,NEW.recipient_id,NEW.component)
         IS DISTINCT FROM ROW(OLD.claim_id,OLD.purchase_id,OLD.payment_id,OLD.recipient_id,OLD.component)
         OR NOT EXISTS (
           SELECT 1 FROM public.temperament_assessment_availabilities a
           JOIN public.temperament_assessment_delivery_history h ON h.id=a.id
           WHERE a.id=NEW.consumed_delivery_id AND a.right_id=OLD.id AND a.claim_id=OLD.claim_id
             AND a.recipient_id=OLD.recipient_id AND a.purchase_id=OLD.purchase_id
             AND a.successful_at=NEW.consumed_at AND h.successful_at=NEW.consumed_at
             AND h.right_id=OLD.id AND h.claim_id=OLD.claim_id AND h.purchase_id=OLD.purchase_id
             AND h.recipient_id=OLD.recipient_id AND h.authority_receipt_digest=a.authority_receipt_digest
         )) THEN
        RAISE EXCEPTION 'consumption requires exact qualifying native availability' USING ERRCODE='23514';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER assessment_consumed_right_guard BEFORE INSERT OR UPDATE ON entitlements_plan_rights FOR EACH ROW EXECUTE FUNCTION assessment_consumed_right_guard();
    """)

    execute("""
    CREATE FUNCTION assessment_delivery_history_provenance() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM public.temperament_assessment_availabilities a
        WHERE a.id=NEW.id AND a.recipient_id=NEW.recipient_id AND a.purchase_id=NEW.purchase_id
          AND a.right_id=NEW.right_id AND a.claim_id=NEW.claim_id AND a.successful_at=NEW.successful_at
          AND a.authority_receipt_digest=NEW.authority_receipt_digest
      ) THEN RAISE EXCEPTION 'native delivery history requires actual qualifying availability' USING ERRCODE='23514';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER assessment_delivery_history_provenance BEFORE INSERT ON temperament_assessment_delivery_history FOR EACH ROW EXECUTE FUNCTION assessment_delivery_history_provenance();
    """)

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_delivery_history FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)
  end

  def down do
    execute(
      "LOCK TABLE temperament_attempts, entitlements_plan_rights, temperament_assessment_availabilities, temperament_assessment_delivery_history IN ACCESS EXCLUSIVE MODE"
    )

    execute """
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM temperament_attempts WHERE delivery_id IS NOT NULL)
        OR EXISTS (SELECT 1 FROM entitlements_plan_rights WHERE consumed_delivery_id IS NOT NULL)
        OR EXISTS (SELECT 1 FROM temperament_assessment_availabilities)
        OR EXISTS (SELECT 1 FROM temperament_assessment_delivery_history)
      THEN RAISE EXCEPTION 'retained native assessment delivery and consumption evidence requires forward recovery';
      END IF;
    END $$;
    """

    execute("""
    DROP TRIGGER immutable_candidate ON temperament_assessment_delivery_history;
    """)

    execute("""
    DROP TRIGGER assessment_delivery_history_provenance ON temperament_assessment_delivery_history;
    """)

    execute("""
    DROP FUNCTION assessment_delivery_history_provenance();
    """)

    execute("""
    DROP TRIGGER assessment_consumed_right_guard ON entitlements_plan_rights;
    """)

    execute("""
    DROP FUNCTION assessment_consumed_right_guard();
    """)

    execute("""
    DROP TRIGGER immutable_candidate ON temperament_assessment_availabilities;
    """)

    execute("""
    DROP TRIGGER assessment_availability_provenance ON temperament_assessment_availabilities;
    """)

    execute("""
    DROP FUNCTION assessment_availability_provenance();
    """)

    execute("""
    DROP TRIGGER assessment_availability_completed_transaction ON temperament_assessment_availabilities;
    """)

    execute("""
    DROP FUNCTION assessment_availability_completed_transaction();
    """)

    execute("""
    DROP TRIGGER assessment_delivered_attempt_guard ON temperament_attempts;
    """)

    execute("""
    DROP FUNCTION assessment_delivered_attempt_guard();
    """)

    drop_if_exists index(:temperament_assessment_delivery_history, [:recipient_id, :successful_at])

    drop_if_exists constraint(
                     :temperament_assessment_delivery_history,
                     :native_successful_delivery_receipt
                   )

    drop_if_exists unique_index(:temperament_assessment_delivery_history, [:right_id],
                     name: "temperament_assessment_delivery_history_original_right_index"
                   )

    drop_if_exists unique_index(:temperament_assessment_delivery_history, [:claim_id],
                     name: "temperament_assessment_delivery_history_original_claim_index"
                   )

    drop table(:temperament_assessment_delivery_history)

    drop_if_exists index(:entitlements_plan_rights, [:consumed_delivery_id])

    drop_if_exists constraint(:entitlements_plan_rights, :assessment_consumed_receipt)

    drop_if_exists constraint(:entitlements_plan_rights, :entitlements_plan_rights_state)

    create constraint(:entitlements_plan_rights, :entitlements_plan_rights_state,
             check: """
               state IN ('held_unconsumed', 'suspended', 'ended')
             """
           )

    alter table(:entitlements_plan_rights) do
      remove :consumed_at
      remove :consumed_delivery_id
    end

    drop_if_exists constraint(
                     :temperament_assessment_availabilities,
                     :assessment_availability_receipt
                   )

    drop constraint(
           :temperament_assessment_availabilities,
           "temperament_assessment_availabilities_report_id_fkey"
         )

    drop_if_exists unique_index(:temperament_assessment_availabilities, [:report_id],
                     name: "temperament_assessment_availabilities_report_index"
                   )

    drop_if_exists unique_index(
                     :temperament_assessment_availabilities,
                     [:recipient_id, :operation_id],
                     name: "temperament_assessment_availabilities_recipient_operation_index"
                   )

    drop_if_exists unique_index(:temperament_assessment_availabilities, [:attempt_id],
                     name: "temperament_assessment_availabilities_attempt_index"
                   )

    drop table(:temperament_assessment_availabilities)

    drop_if_exists constraint(:temperament_attempts, :attempt_delivered_receipt)

    drop_if_exists constraint(:temperament_attempts, :attempt_frozen_submission)

    drop_if_exists constraint(:temperament_attempts, :attempt_unclaimed)

    create constraint(:temperament_attempts, :attempt_frozen_submission,
             check: """
               ((accepted_at IS NULL AND frozen_revision IS NULL AND submission_operation_id IS NULL
               AND frozen_candidate_digest IS NULL) OR
              (accepted_at IS NOT NULL AND frozen_revision IS NOT NULL AND submission_operation_id IS NOT NULL
               AND frozen_candidate_digest IS NOT NULL AND frozen_candidate_digest ~ '^[a-f0-9]{64}$'
               AND state = 'active' AND NOT recovery_required AND claim_id IS NOT NULL
               AND frozen_revision >= 0 AND frozen_revision = revision AND accepted_at >= started_scoring_at AND accepted_at < deadline)) IS TRUE

             """
           )

    create constraint(:temperament_attempts, :attempt_unclaimed,
             check: """
               state IN ('active','expired','closed') AND locale IN ('en','af')
             """
           )

    alter table(:temperament_attempts) do
      remove :delivery_id
    end
  end
end
