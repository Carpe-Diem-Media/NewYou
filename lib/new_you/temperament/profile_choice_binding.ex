defmodule NewYou.Temperament.ProfileChoiceBinding do
  @moduledoc """
  Private same-owner exact confirmation replay binding, not a selection writer.
  Source erasure cascades this binding, without resurrecting a previous profile.
  """

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_profile_choice_bindings"
    repo NewYou.Repo

    references do
      reference :selection, match_with: [recipient_id: :recipient_id], on_delete: :delete
      reference :incumbent, match_with: [recipient_id: :recipient_id], on_delete: :delete
      reference :offer, match_with: [recipient_id: :recipient_id], on_delete: :delete
    end

    custom_indexes do
      index [:incumbent_id, :recipient_id]
      index [:offer_id, :recipient_id]
    end

    custom_statements do
      statement :profile_choice_binding_immutable do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_profile_choice_bindings FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON temperament_profile_choice_bindings;"
      end

      statement :profile_choice_binding_function do
        after_tables [
          "temperament_profile_selections",
          "temperament_assessment_availabilities",
          "temperament_declarations",
          "temperament_current_profile_selections"
        ]

        up """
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
        """

        down "DROP FUNCTION temperament_profile_choice_binding();"
      end

      statement :profile_choice_binding_guard do
        up "CREATE TRIGGER temperament_profile_choice_binding BEFORE INSERT ON temperament_profile_choice_bindings FOR EACH ROW EXECUTE FUNCTION temperament_profile_choice_binding();"

        down "DROP TRIGGER temperament_profile_choice_binding ON temperament_profile_choice_bindings;"
      end

      statement :profile_choice_completed_function do
        after_tables ["temperament_profile_selections"]

        up """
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
        """

        down "DROP FUNCTION temperament_profile_choice_completed();"
      end

      statement :profile_choice_completed_guard do
        after_tables ["temperament_profile_selections"]

        up "CREATE CONSTRAINT TRIGGER temperament_profile_choice_completed AFTER INSERT ON temperament_profile_selections DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION temperament_profile_choice_completed();"

        down "DROP TRIGGER temperament_profile_choice_completed ON temperament_profile_selections;"
      end
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :bind do
        public? false
        accept [:selection_id, :recipient_id, :incumbent_id, :offer_id]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :selection_id, :integer, primary_key?: true, allow_nil?: false
    attribute :recipient_id, :uuid, allow_nil?: false
  end

  relationships do
    belongs_to :selection, NewYou.Temperament.ProfileSelection do
      attribute_type :integer
      allow_nil? false
      define_attribute? false
    end

    belongs_to :incumbent, NewYou.Temperament.ProfileSelection do
      attribute_type :integer
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :offer, NewYou.Temperament.AssessmentAvailability do
      allow_nil? false
      attribute_writable? true
    end
  end
end
