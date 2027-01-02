defmodule NewYou.Repo.Migrations.Well614NativeSafetyBasis do
  @moduledoc """
  Native synthetic Safety basis schema generated from resource snapshots,
  with explicit immutable-receipt and preservation-safe rollback guards.
  """

  use Ecto.Migration

  def up do
    alter table(:privacy_synthetic_deletion_scopes) do
      add :safety_preparation_purpose, :text, null: false, default: "unset"
    end

    create constraint(
             :privacy_synthetic_deletion_scopes,
             :privacy_synthetic_safety_preparation_shape,
             check: """
               safety_preparation_purpose IN ('unset', 'allowed', 'withdrawn')
             """
           )

    create table(:safety_evidence_bases, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :recipient_id, :uuid, null: false
      add :purchase_id, :uuid, null: false
      add :right_id, :uuid, null: false
      add :payment_id, :uuid, null: false
      add :catalogue_version, :text, null: false
      add :revision, :bigint, null: false
      add :digest, :text, null: false

      add :known_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
    end

    create unique_index(
             :safety_evidence_bases,
             [:recipient_id, :purchase_id, :right_id, :payment_id, :catalogue_version, :revision],
             name: "safety_evidence_bases_exact_basis_revision_index"
           )

    create constraint(:safety_evidence_bases, :safety_evidence_basis_shape,
             check: """
               catalogue_version = 'fixture_v1' AND revision > 0 AND digest ~ '^[0-9a-f]{64}$'
             """
           )

    # SQL-level source/pin witness: owner authorization remains in the
    # Health/Safety interfaces, but a valid-shaped invented or stale receipt
    # cannot poison the unique historical ledger through a direct row insert.
    # Lock rows in the existing Purchase -> right -> Account -> Privacy order.
    execute("""
    CREATE FUNCTION safety_evidence_basis_verify_insert() RETURNS trigger
    LANGUAGE plpgsql AS $$
    DECLARE
      current_revision bigint;
      current_digest text;
    BEGIN
      -- Let NOT NULL and the closed shape CHECK classify malformed values.
      IF NEW.catalogue_version IS DISTINCT FROM 'fixture_v1'
         OR NEW.revision IS NULL OR NEW.revision <= 0
         OR NEW.digest IS NULL OR NEW.digest !~ '^[0-9a-f]{64}$' THEN
        RETURN NEW;
      END IF;

      PERFORM 1 FROM commerce_plan_purchases
      WHERE id = NEW.purchase_id AND recipient_id = NEW.recipient_id FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Safety basis source unavailable'
          USING ERRCODE = '23514', CONSTRAINT = 'safety_evidence_basis_current_pin';
      END IF;

      PERFORM 1 FROM entitlements_plan_rights
      WHERE id = NEW.right_id AND purchase_id = NEW.purchase_id
        AND recipient_id = NEW.recipient_id AND payment_id = NEW.payment_id
        AND component = 'plan' AND state = 'held_unconsumed' FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Safety basis source unavailable'
          USING ERRCODE = '23514', CONSTRAINT = 'safety_evidence_basis_current_pin';
      END IF;

      PERFORM 1 FROM accounts
      WHERE id = NEW.recipient_id AND canonical_account_id IS NULL
        AND pmr_status = 'active' FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Safety basis source unavailable'
          USING ERRCODE = '23514', CONSTRAINT = 'safety_evidence_basis_current_pin';
      END IF;

      PERFORM 1 FROM privacy_synthetic_deletion_scopes
      WHERE subject_id = NEW.recipient_id AND NOT suppressed
        AND health_storage_purpose = 'allowed'
        AND safety_preparation_purpose = 'allowed' FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Safety basis purpose unavailable'
          USING ERRCODE = '23514', CONSTRAINT = 'safety_evidence_basis_current_pin';
      END IF;

      SELECT max(version),
             encode(sha256(convert_to('newyou-synthetic-intake-basis-v1' || chr(10) ||
               string_agg(version::text || ':' || id::text, chr(10) ORDER BY version),
               'UTF8')), 'hex')
      INTO current_revision, current_digest
      FROM health_assertions
      WHERE recipient_id = NEW.recipient_id AND purchase_id = NEW.purchase_id
        AND right_id = NEW.right_id AND payment_id = NEW.payment_id
        AND catalogue_version = NEW.catalogue_version;

      IF current_revision IS DISTINCT FROM NEW.revision
         OR current_digest IS DISTINCT FROM NEW.digest THEN
        RAISE EXCEPTION 'Safety basis current pin unavailable'
          USING ERRCODE = '23514', CONSTRAINT = 'safety_evidence_basis_current_pin';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER safety_evidence_basis_current_pin
    BEFORE INSERT ON safety_evidence_bases
    FOR EACH ROW EXECUTE FUNCTION safety_evidence_basis_verify_insert();
    """)

    # Preserve terminal synthetic authority even under direct row UPDATE.
    # Existing Safety allowance may remain recorded when Health withdraws;
    # dependent erasure and both-purpose read guards make it non-exercisable.
    execute("""
    CREATE FUNCTION safety_preparation_monotone() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      IF (OLD.safety_preparation_purpose = 'withdrawn' AND NEW.safety_preparation_purpose <> 'withdrawn')
         OR (OLD.safety_preparation_purpose = 'allowed' AND NEW.safety_preparation_purpose = 'unset')
         OR (OLD.health_storage_purpose = 'withdrawn' AND NEW.health_storage_purpose <> 'withdrawn')
         OR (OLD.suppressed AND NOT NEW.suppressed)
         OR (NEW.safety_preparation_purpose = 'allowed'
             AND OLD.safety_preparation_purpose <> 'allowed'
             AND (NEW.health_storage_purpose = 'withdrawn' OR NEW.suppressed)) THEN
        RAISE EXCEPTION 'Synthetic Safety and dependent terminal purpose cannot reopen'
          USING ERRCODE = '23514', CONSTRAINT = 'privacy_synthetic_safety_preparation_monotone';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER privacy_synthetic_safety_preparation_monotone
    BEFORE UPDATE ON privacy_synthetic_deletion_scopes
    FOR EACH ROW EXECUTE FUNCTION safety_preparation_monotone();
    """)

    execute("""
    CREATE FUNCTION safety_evidence_basis_refuse_update() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'Safety evidence basis receipts are immutable';
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER safety_evidence_basis_immutable
    BEFORE UPDATE ON safety_evidence_bases
    FOR EACH ROW EXECUTE FUNCTION safety_evidence_basis_refuse_update();
    """)
  end

  def down do
    # Preserve explicit synthetic purpose and immutable receipt provenance.
    # Lock in the owner order so new disposition/retention cannot race rollback.
    execute("LOCK TABLE privacy_synthetic_deletion_scopes IN ACCESS EXCLUSIVE MODE")
    execute("LOCK TABLE safety_evidence_bases IN ACCESS EXCLUSIVE MODE")

    execute("""
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM safety_evidence_bases) OR EXISTS (
        SELECT 1 FROM privacy_synthetic_deletion_scopes
        WHERE safety_preparation_purpose <> 'unset'
      ) THEN
        RAISE EXCEPTION 'Roll forward to preserve Safety evidence and synthetic Privacy decisions';
      END IF;
    END;
    $$;
    """)

    execute(
      "DROP TRIGGER privacy_synthetic_safety_preparation_monotone ON privacy_synthetic_deletion_scopes"
    )

    execute("DROP FUNCTION safety_preparation_monotone()")
    execute("DROP TRIGGER safety_evidence_basis_current_pin ON safety_evidence_bases")
    execute("DROP FUNCTION safety_evidence_basis_verify_insert()")
    execute("DROP TRIGGER safety_evidence_basis_immutable ON safety_evidence_bases")
    execute("DROP FUNCTION safety_evidence_basis_refuse_update()")

    drop_if_exists constraint(:safety_evidence_bases, :safety_evidence_basis_shape)

    drop_if_exists unique_index(
                     :safety_evidence_bases,
                     [
                       :recipient_id,
                       :purchase_id,
                       :right_id,
                       :payment_id,
                       :catalogue_version,
                       :revision
                     ],
                     name: "safety_evidence_bases_exact_basis_revision_index"
                   )

    drop table(:safety_evidence_bases)

    drop_if_exists constraint(
                     :privacy_synthetic_deletion_scopes,
                     :privacy_synthetic_safety_preparation_shape
                   )

    alter table(:privacy_synthetic_deletion_scopes) do
      remove :safety_preparation_purpose
    end
  end
end
