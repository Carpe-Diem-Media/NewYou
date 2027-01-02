defmodule NewYou.Temperament.CurrentProfileSelection do
  @moduledoc """
  Derived current selection pointer, maintained only by a new ledger insert.
  Deleting the pointed-to selection removes this pointer, never selects history.
  """

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_current_profile_selections"
    repo NewYou.Repo

    references do
      reference :selection, match_with: [recipient_id: :recipient_id], on_delete: :delete
    end

    custom_statements do
      statement :current_profile_selection_backfill do
        after_tables ["temperament_profile_selections"]

        up """
        INSERT INTO temperament_current_profile_selections(recipient_id, selection_id)
        SELECT recipient_id, max(id) FROM temperament_profile_selections GROUP BY recipient_id;
        """

        down "SELECT 1;"
      end

      statement :profile_pointer_write_function do
        after_tables ["temperament_profile_selections"]

        up """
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
        """

        down "DROP FUNCTION temperament_guard_profile_pointer();"
      end

      statement :profile_pointer_write_guard do
        up "CREATE TRIGGER temperament_guard_profile_pointer BEFORE INSERT OR UPDATE OR DELETE ON temperament_current_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_guard_profile_pointer();"

        down "DROP TRIGGER temperament_guard_profile_pointer ON temperament_current_profile_selections;"
      end

      statement :profile_choice_incumbent_function do
        after_tables ["temperament_profile_selections"]

        up """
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
        """

        down "DROP FUNCTION temperament_require_profile_incumbent();"
      end

      statement :profile_choice_incumbent_guard do
        after_tables ["temperament_profile_selections"]

        up "CREATE TRIGGER temperament_require_profile_incumbent BEFORE INSERT ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_require_profile_incumbent();"

        down "DROP TRIGGER temperament_require_profile_incumbent ON temperament_profile_selections;"
      end

      statement :current_profile_selection_function do
        after_tables ["temperament_profile_selections"]

        up """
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
        """

        down "DROP FUNCTION temperament_advance_profile_selection();"
      end

      statement :current_profile_selection_trigger do
        after_tables ["temperament_profile_selections"]

        up "CREATE TRIGGER temperament_advance_profile_selection AFTER INSERT ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION temperament_advance_profile_selection();"

        down "DROP TRIGGER temperament_advance_profile_selection ON temperament_profile_selections;"
      end
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :recipient_id, :uuid, primary_key?: true, allow_nil?: false
  end

  relationships do
    belongs_to :selection, NewYou.Temperament.ProfileSelection do
      attribute_type :integer
      allow_nil? false
    end
  end
end
