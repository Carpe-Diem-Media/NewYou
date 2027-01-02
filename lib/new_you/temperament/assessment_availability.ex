defmodule NewYou.Temperament.AssessmentAvailability do
  @moduledoc "Private exact qualifying report availability, distinct from retained minimal delivery history."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_assessment_availabilities"
    repo NewYou.Repo

    references do
      reference :report, on_delete: :delete
    end

    custom_statements do
      # A real qualifying row cannot become an independently durable partial
      # availability under this short atomic owner-composed arrangement.
      statement :availability_completed_transaction_function do
        after_tables [
          "temperament_assessment_delivery_history",
          "entitlements_plan_rights",
          "temperament_attempts"
        ]

        up """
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
        """

        down "DROP FUNCTION assessment_availability_completed_transaction();"
      end

      statement :availability_completed_transaction_trigger do
        after_tables [
          "temperament_assessment_delivery_history",
          "entitlements_plan_rights",
          "temperament_attempts"
        ]

        up "CREATE CONSTRAINT TRIGGER assessment_availability_completed_transaction AFTER INSERT ON temperament_assessment_availabilities DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION assessment_availability_completed_transaction();"

        down "DROP TRIGGER assessment_availability_completed_transaction ON temperament_assessment_availabilities;"
      end

      statement :availability_provenance do
        after_tables [
          "temperament_assessment_reports",
          "temperament_assessment_results",
          "temperament_attempts",
          "entitlements_plan_rights"
        ]

        up """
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
        """

        down "DROP FUNCTION assessment_availability_provenance();"
      end

      statement :availability_insert_guard do
        after_tables [
          "temperament_assessment_reports",
          "temperament_assessment_results",
          "temperament_attempts",
          "entitlements_plan_rights"
        ]

        up "CREATE TRIGGER assessment_availability_provenance BEFORE INSERT ON temperament_assessment_availabilities FOR EACH ROW EXECUTE FUNCTION assessment_availability_provenance();"

        down "DROP TRIGGER assessment_availability_provenance ON temperament_assessment_availabilities;"
      end

      statement :availability_immutable do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_availabilities FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON temperament_assessment_availabilities;"
      end
    end

    check_constraints do
      check_constraint :authority_receipt_digest, "assessment_availability_receipt",
        check: "authority_receipt_digest ~ '^[a-f0-9]{64}$'"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :establish do
        public? false

        accept [
          :id,
          :attempt_id,
          :report_id,
          :recipient_id,
          :purchase_id,
          :right_id,
          :claim_id,
          :operation_id,
          :successful_at,
          :authority_receipt_digest
        ]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :attempt_id, :uuid, allow_nil?: false
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :purchase_id, :uuid, allow_nil?: false
    attribute :right_id, :uuid, allow_nil?: false
    attribute :claim_id, :uuid, allow_nil?: false
    attribute :operation_id, :uuid, allow_nil?: false
    attribute :successful_at, AshPostgres.TimestamptzUsec, allow_nil?: false
    attribute :authority_receipt_digest, :string, allow_nil?: false, sensitive?: true
  end

  relationships do
    belongs_to :report, NewYou.Temperament.AssessmentReport,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :owned_availability, [:id, :recipient_id]
    identity :report, [:report_id]
    identity :attempt, [:attempt_id]
    identity :recipient_operation, [:recipient_id, :operation_id]
  end
end
