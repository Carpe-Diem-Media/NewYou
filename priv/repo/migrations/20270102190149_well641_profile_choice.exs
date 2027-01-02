defmodule NewYou.Repo.Migrations.Well641ProfileChoice do
  @moduledoc """
  Generated full-domain selection schema with explicit preservation-safe downgrade guard.
  No rollback may reinterpret old retained choices as current.
  """

  use Ecto.Migration

  def up do
    create unique_index(:temperament_assessment_availabilities, [:id, :recipient_id],
             name: "temperament_assessment_availabilities_owned_availability_index"
           )

    alter table(:temperament_profile_selections) do
      add :choice_kind, :text, null: false, default: "legacy"

      add :availability_id,
          references(:temperament_assessment_availabilities,
            column: :id,
            with: [recipient_id: :recipient_id],
            name: "temperament_profile_selections_availability_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          )
    end

    create unique_index(:temperament_profile_selections, [:id, :recipient_id],
             name: "temperament_profile_selections_owned_selection_index"
           )

    alter table(:temperament_profile_selections) do
      modify :declaration_id, :uuid, null: true
    end

    create constraint(:temperament_profile_selections, :profile_selection_source,
             check: """
               (choice_kind IN ('legacy', 'keep') AND declaration_id IS NOT NULL AND availability_id IS NULL) OR (choice_kind = 'digital' AND declaration_id IS NULL AND availability_id IS NOT NULL)
             """
           )

    create index(:temperament_profile_selections, [:availability_id, :recipient_id])

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    create table(:temperament_current_profile_selections, primary_key: false) do
      add :recipient_id, :uuid, null: false, primary_key: true

      add :selection_id,
          references(:temperament_profile_selections,
            column: :id,
            with: [recipient_id: :recipient_id],
            name: "temperament_current_profile_selections_selection_id_fkey",
            type: :bigint,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    execute("""
    INSERT INTO temperament_current_profile_selections(recipient_id, selection_id)
    SELECT recipient_id, max(id) FROM temperament_profile_selections GROUP BY recipient_id;
    """)

    execute("""
    CREATE FUNCTION temperament_guard_profile_pointer() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF TG_OP='DELETE' THEN
        IF pg_trigger_depth() < 2 THEN
          RAISE EXCEPTION 'profile pointer requires source cascade' USING ERRCODE='23514';
        END IF;
        RETURN OLD;
      END IF;
      IF pg_trigger_depth() < 2 OR NEW.selection_id IS DISTINCT FROM (
        SELECT max(id) FROM public.temperament_profile_selections WHERE recipient_id=NEW.recipient_id
      ) OR (TG_OP='UPDATE' AND (OLD.recipient_id<>NEW.recipient_id OR OLD.selection_id>=NEW.selection_id))
      THEN RAISE EXCEPTION 'profile pointer requires new owned selection event' USING ERRCODE='23514'; END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_guard_profile_pointer BEFORE INSERT OR UPDATE OR DELETE ON temperament_current_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_guard_profile_pointer();
    """)

    execute("""
    CREATE FUNCTION temperament_require_profile_incumbent() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NEW.choice_kind <> 'legacy' AND NOT EXISTS (
        SELECT 1 FROM public.temperament_current_profile_selections p
        JOIN public.temperament_profile_selections i ON i.id=p.selection_id AND i.recipient_id=p.recipient_id
        WHERE p.recipient_id=NEW.recipient_id AND i.choice_kind='legacy'
          AND i.id=(SELECT max(id) FROM public.temperament_profile_selections WHERE recipient_id=NEW.recipient_id)
      ) THEN RAISE EXCEPTION 'profile choice requires current legacy incumbent' USING ERRCODE='23514'; END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_require_profile_incumbent BEFORE INSERT ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_require_profile_incumbent();
    """)

    execute("""
    CREATE FUNCTION temperament_advance_profile_selection() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      INSERT INTO public.temperament_current_profile_selections(recipient_id, selection_id)
        VALUES (NEW.recipient_id, NEW.id)
      ON CONFLICT (recipient_id) DO UPDATE SET selection_id=EXCLUDED.selection_id
        WHERE public.temperament_current_profile_selections.selection_id < EXCLUDED.selection_id;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_advance_profile_selection AFTER INSERT ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_advance_profile_selection();
    """)

    create table(:temperament_profile_choice_bindings, primary_key: false) do
      add :selection_id, :bigint, null: false, primary_key: true
      add :recipient_id, :uuid, null: false
    end

    alter table(:temperament_profile_choice_bindings) do
      modify :selection_id,
             references(:temperament_profile_selections,
               column: :id,
               with: [recipient_id: :recipient_id],
               name: "temperament_profile_choice_bindings_selection_id_fkey",
               type: :bigint,
               prefix: "public",
               on_delete: :delete_all
             )

      add :incumbent_id,
          references(:temperament_profile_selections,
            column: :id,
            with: [recipient_id: :recipient_id],
            name: "temperament_profile_choice_bindings_incumbent_id_fkey",
            type: :bigint,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false

      add :offer_id,
          references(:temperament_assessment_availabilities,
            column: :id,
            with: [recipient_id: :recipient_id],
            name: "temperament_profile_choice_bindings_offer_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create index(:temperament_profile_choice_bindings, [:incumbent_id, :recipient_id])

    create index(:temperament_profile_choice_bindings, [:offer_id, :recipient_id])

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_profile_choice_bindings FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    execute("""
    CREATE FUNCTION temperament_profile_choice_binding() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM public.temperament_profile_selections s
        JOIN public.temperament_profile_selections i ON i.id=NEW.incumbent_id
        JOIN public.temperament_declarations d ON d.id=i.declaration_id
        JOIN public.temperament_assessment_availabilities a ON a.id=NEW.offer_id
        WHERE s.id=NEW.selection_id AND s.recipient_id=NEW.recipient_id
          AND i.recipient_id=s.recipient_id AND d.recipient_id=s.recipient_id AND a.recipient_id=s.recipient_id
          AND i.choice_kind='legacy' AND d.purchase_id=a.purchase_id
          AND i.id=(SELECT max(id) FROM public.temperament_profile_selections
            WHERE recipient_id=s.recipient_id AND id<s.id)
          AND EXISTS(SELECT 1 FROM public.temperament_current_profile_selections p
            WHERE p.recipient_id=s.recipient_id AND p.selection_id=s.id)
          AND ((s.choice_kind='digital' AND s.availability_id=a.id)
            OR (s.choice_kind='keep' AND s.declaration_id=i.declaration_id))
      ) THEN RAISE EXCEPTION 'profile choice requires exact original incumbent and offer' USING ERRCODE='23514'; END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER temperament_profile_choice_binding BEFORE INSERT ON temperament_profile_choice_bindings FOR EACH ROW EXECUTE FUNCTION temperament_profile_choice_binding();
    """)

    execute("""
    CREATE FUNCTION temperament_profile_choice_completed() RETURNS trigger
    LANGUAGE plpgsql SET search_path=pg_catalog AS $$
    BEGIN
      IF NEW.choice_kind <> 'legacy' AND NOT EXISTS (
        SELECT 1 FROM public.temperament_profile_choice_bindings b
        WHERE b.selection_id=NEW.id AND b.recipient_id=NEW.recipient_id
      ) THEN RAISE EXCEPTION 'new profile choice requires replay binding' USING ERRCODE='23514'; END IF;
      RETURN NULL;
    END;
    $$;
    """)

    execute("""
    CREATE CONSTRAINT TRIGGER temperament_profile_choice_completed AFTER INSERT ON temperament_profile_selections DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION temperament_profile_choice_completed();
    """)
  end

  def down do
    execute("""
    LOCK TABLE temperament_assessment_availabilities, temperament_declarations,
      temperament_profile_selections, temperament_current_profile_selections,
      temperament_profile_choice_bindings IN ACCESS EXCLUSIVE MODE;
    """)

    execute("""
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM temperament_profile_selections WHERE choice_kind <> 'legacy')
        OR EXISTS (SELECT 1 FROM temperament_profile_choice_bindings)
        OR EXISTS (
          SELECT 1
          FROM (SELECT recipient_id, max(id) AS id FROM temperament_profile_selections GROUP BY recipient_id) l
          FULL OUTER JOIN temperament_current_profile_selections p ON p.recipient_id=l.recipient_id
          WHERE l.id IS DISTINCT FROM p.selection_id
        )
      THEN
        RAISE EXCEPTION 'profile choice downgrade would lose explicit choice or revive retained history' USING ERRCODE='23514';
      END IF;
    END;
    $$;
    """)

    execute("""
    DROP TRIGGER temperament_profile_choice_completed ON temperament_profile_selections;
    """)

    execute("""
    DROP FUNCTION temperament_profile_choice_completed();
    """)

    execute("""
    DROP TRIGGER temperament_profile_choice_binding ON temperament_profile_choice_bindings;
    """)

    execute("""
    DROP FUNCTION temperament_profile_choice_binding();
    """)

    execute("""
    DROP TRIGGER immutable_candidate ON temperament_profile_choice_bindings;
    """)

    drop_if_exists index(:temperament_profile_choice_bindings, [:offer_id, :recipient_id])

    drop_if_exists index(:temperament_profile_choice_bindings, [:incumbent_id, :recipient_id])

    drop constraint(
           :temperament_profile_choice_bindings,
           "temperament_profile_choice_bindings_offer_id_fkey"
         )

    drop constraint(
           :temperament_profile_choice_bindings,
           "temperament_profile_choice_bindings_incumbent_id_fkey"
         )

    drop constraint(
           :temperament_profile_choice_bindings,
           "temperament_profile_choice_bindings_selection_id_fkey"
         )

    alter table(:temperament_profile_choice_bindings) do
      remove :offer_id
      remove :incumbent_id
      modify :selection_id, :bigint
    end

    drop table(:temperament_profile_choice_bindings)

    execute("""
    DROP TRIGGER temperament_advance_profile_selection ON temperament_profile_selections;
    """)

    execute("""
    DROP FUNCTION temperament_advance_profile_selection();
    """)

    execute("""
    DROP TRIGGER temperament_require_profile_incumbent ON temperament_profile_selections;
    """)

    execute("""
    DROP FUNCTION temperament_require_profile_incumbent();
    """)

    execute("""
    DROP TRIGGER temperament_guard_profile_pointer ON temperament_current_profile_selections;
    """)

    execute("""
    DROP FUNCTION temperament_guard_profile_pointer();
    """)

    execute("""
    SELECT 1;
    """)

    drop constraint(
           :temperament_current_profile_selections,
           "temperament_current_profile_selections_selection_id_fkey"
         )

    drop table(:temperament_current_profile_selections)

    execute("""
    DROP TRIGGER immutable_candidate ON temperament_profile_selections;
    """)

    drop_if_exists index(:temperament_profile_selections, [:availability_id, :recipient_id])

    drop_if_exists constraint(:temperament_profile_selections, :profile_selection_source)

    drop constraint(
           :temperament_profile_selections,
           "temperament_profile_selections_availability_id_fkey"
         )

    alter table(:temperament_profile_selections) do
      modify :declaration_id, :uuid, null: false
    end

    drop_if_exists unique_index(:temperament_profile_selections, [:id, :recipient_id],
                     name: "temperament_profile_selections_owned_selection_index"
                   )

    alter table(:temperament_profile_selections) do
      remove :availability_id
      remove :choice_kind
    end

    drop_if_exists unique_index(:temperament_assessment_availabilities, [:id, :recipient_id],
                     name: "temperament_assessment_availabilities_owned_availability_index"
                   )
  end
end
