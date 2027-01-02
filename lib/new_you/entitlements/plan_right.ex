defmodule NewYou.Entitlements.PlanRight do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Entitlements,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "entitlements_plan_rights"
    repo NewYou.Repo

    check_constraints do
      check_constraint :component, "entitlements_plan_rights_component",
        check: "component IN ('assessment', 'plan')"

      check_constraint :claim_id, "assessment_claim_only",
        check: "claim_id IS NULL OR component = 'assessment'"

      check_constraint :state, "entitlements_plan_rights_state",
        check: "state IN ('held_unconsumed', 'suspended', 'ended', 'consumed')"

      check_constraint [:consumed_delivery_id, :consumed_at, :state],
                       "assessment_consumed_receipt",
                       check: """
                       ((consumed_delivery_id IS NULL AND consumed_at IS NULL AND state <> 'consumed') OR
                        (consumed_delivery_id IS NOT NULL AND consumed_at IS NOT NULL AND component='assessment'
                         AND claim_id IS NOT NULL AND state IN ('consumed','suspended','ended'))) IS TRUE
                       """
    end

    custom_statements do
      statement :consumed_right_guard_function do
        after_tables [
          "temperament_assessment_availabilities",
          "temperament_assessment_delivery_history"
        ]

        up """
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
        """

        down "DROP FUNCTION assessment_consumed_right_guard();"
      end

      statement :consumed_right_guard_trigger do
        after_tables [
          "temperament_assessment_availabilities",
          "temperament_assessment_delivery_history"
        ]

        up "CREATE TRIGGER assessment_consumed_right_guard BEFORE INSERT OR UPDATE ON entitlements_plan_rights FOR EACH ROW EXECUTE FUNCTION assessment_consumed_right_guard();"

        down "DROP TRIGGER assessment_consumed_right_guard ON entitlements_plan_rights;"
      end
    end

    custom_indexes do
      index [:recipient_id]
      index [:consumed_delivery_id], unique: true, where: "consumed_delivery_id IS NOT NULL"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :grant do
      public? false
      accept [:purchase_id, :payment_id, :recipient_id, :component]
      upsert? true
      upsert_identity :purchase_component
      upsert_fields []
      return_skipped_upsert? true
    end

    update :end_component do
      public? false
      accept []
      change atomic_update(:state, :ended)
    end

    if Mix.env() == :test do
      update :claim do
        public? false
        accept [:claim_id]
        require_attributes [:claim_id]

        change filter(
                 expr(component == :assessment and state == :held_unconsumed and is_nil(claim_id))
               )
      end

      update :consume_assessment do
        public? false
        accept [:consumed_delivery_id, :consumed_at]
        require_attributes [:consumed_delivery_id, :consumed_at]
        argument :cycle, :uuid, allow_nil?: false

        change filter(
                 expr(
                   component == :assessment and state == :held_unconsumed and
                     claim_id == ^arg(:cycle) and
                     is_nil(consumed_delivery_id)
                 )
               )

        change atomic_update(:state, :consumed)
      end

      update :release do
        public? false
        accept []
        argument :cycle, :uuid, allow_nil?: false

        change filter(
                 expr(
                   component == :assessment and claim_id == ^arg(:cycle) and state != :ended and
                     is_nil(consumed_delivery_id)
                 )
               )

        change atomic_update(:claim_id, nil)
      end

      update :suspend_component do
        public? false
        accept []
        change filter(expr(state in [:held_unconsumed, :consumed]))
        change atomic_update(:state, :suspended)
      end

      update :restore_component do
        public? false
        accept []
        change filter(expr(state == :suspended and is_nil(consumed_delivery_id)))
        change atomic_update(:state, :held_unconsumed)
      end
    end

    if Mix.env() in [:dev, :test] do
      update :end_paystack_dispute do
        public? false
        accept []
        change atomic_update(:state, :ended)
      end

      update :suspend_paystack_dispute do
        public? false
        accept []
        change filter(expr(state in [:held_unconsumed, :consumed]))
        change atomic_update(:state, :suspended)
      end

      update :restore_consumed_paystack_dispute do
        public? false
        accept []
        change filter(expr(state == :suspended and not is_nil(consumed_delivery_id)))
        change atomic_update(:state, :consumed)
      end

      update :restore_paystack_dispute do
        public? false
        accept []
        change filter(expr(state == :suspended and is_nil(consumed_delivery_id)))
        change atomic_update(:state, :held_unconsumed)
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :claim_id, :uuid
    attribute :consumed_delivery_id, :uuid
    attribute :consumed_at, AshPostgres.TimestamptzUsec
    attribute :purchase_id, :uuid, allow_nil?: false
    attribute :payment_id, :uuid, allow_nil?: false
    attribute :recipient_id, :uuid, allow_nil?: false

    attribute :component, :atom,
      allow_nil?: false,
      default: :plan,
      constraints: [one_of: [:assessment, :plan]]

    attribute :state, :atom,
      default: :held_unconsumed,
      allow_nil?: false,
      constraints: [one_of: [:held_unconsumed, :suspended, :ended, :consumed]]

    create_timestamp :granted_at
  end

  identities do
    identity :purchase_component, [:purchase_id, :component]
  end
end
