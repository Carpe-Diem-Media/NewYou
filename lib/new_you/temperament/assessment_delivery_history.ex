defmodule NewYou.Temperament.AssessmentDeliveryHistory do
  @moduledoc """
  Minimal successful delivery evidence separate from private availability.
  Only the bounded TEST signed retention class is established by this owner.
  No answers, report, content or operation payload is retained here.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_assessment_delivery_history"
    repo NewYou.Repo

    custom_indexes do
      index [:recipient_id, :successful_at]
    end

    check_constraints do
      check_constraint :authority_receipt_digest, "native_successful_delivery_receipt",
        check:
          "authority_receipt_digest ~ '^[a-f0-9]{64}$' AND retention_class='synthetic_minimum_history'"
    end

    custom_statements do
      statement :delivery_history_provenance do
        after_tables ["temperament_assessment_availabilities"]

        up """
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
        """

        down "DROP FUNCTION assessment_delivery_history_provenance();"
      end

      statement :delivery_history_insert_guard do
        after_tables ["temperament_assessment_availabilities"]

        up "CREATE TRIGGER assessment_delivery_history_provenance BEFORE INSERT ON temperament_assessment_delivery_history FOR EACH ROW EXECUTE FUNCTION assessment_delivery_history_provenance();"

        down "DROP TRIGGER assessment_delivery_history_provenance ON temperament_assessment_delivery_history;"
      end

      statement :delivery_history_immutable do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_delivery_history FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON temperament_assessment_delivery_history;"
      end
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :record do
        public? false

        accept [
          :id,
          :recipient_id,
          :purchase_id,
          :right_id,
          :claim_id,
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
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :purchase_id, :uuid, allow_nil?: false
    attribute :right_id, :uuid, allow_nil?: false
    attribute :claim_id, :uuid, allow_nil?: false
    attribute :successful_at, AshPostgres.TimestamptzUsec, allow_nil?: false
    attribute :authority_receipt_digest, :string, allow_nil?: false, sensitive?: true

    attribute :retention_class, :atom,
      allow_nil?: false,
      default: :synthetic_minimum_history,
      constraints: [one_of: [:synthetic_minimum_history]]
  end

  calculations do
    calculate :anniversary,
              AshPostgres.TimestamptzUsec,
              expr(
                fragment("date_add(?, interval '1 year', 'Africa/Johannesburg')", successful_at)
              )
  end

  identities do
    identity :original_right, [:right_id]
    identity :original_claim, [:claim_id]
  end
end
