defmodule NewYou.Commerce.AssessmentAdmission do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_assessment_admissions"
    repo NewYou.Repo

    references do
      reference :purchase, on_delete: :restrict
    end

    custom_indexes do
      index [:recipient_id],
        unique: true,
        where: "state IN ('pending', 'paid')",
        name: "commerce_assessment_admissions_active_recipient"
    end

    # Preserve WELL-197 historical lifecycle exactly, extending only the
    # Admission table with the single authentic write-once accepted cutoff.
    # Other offer, quote and purchase history triggers are unchanged.
    custom_statements do
      statement :assessment_ordinary_cutoff_guard_function do
        after_tables ["temperament_attempts"]

        up """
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
        """

        down "DROP FUNCTION assessment_ordinary_cutoff_immutable();"
      end

      statement :assessment_admission_previous_guard do
        up "DROP TRIGGER well197_guard_update ON commerce_assessment_admissions;"

        down "CREATE TRIGGER well197_guard_update BEFORE UPDATE ON commerce_assessment_admissions FOR EACH ROW EXECUTE FUNCTION public.well197_guard_update();"
      end

      statement :assessment_ordinary_cutoff_guard_trigger do
        after_tables ["temperament_attempts"]

        up "CREATE TRIGGER well197_guard_update BEFORE UPDATE ON commerce_assessment_admissions FOR EACH ROW EXECUTE FUNCTION assessment_ordinary_cutoff_immutable();"

        down "DROP TRIGGER well197_guard_update ON commerce_assessment_admissions;"
      end
    end

    check_constraints do
      check_constraint [:state, :resolved_at], "commerce_assessment_admissions_lifecycle",
        check: """
        (state IN ('pending', 'paid') AND resolved_at IS NULL AND resolution_id IS NULL) OR
        (state IN ('nonpayable', 'reconciled') AND resolved_at IS NOT NULL AND resolution_id IS NOT NULL)
        """

      check_constraint :ordinary_refund_cutoff_at, "assessment_admission_ordinary_cutoff",
        check:
          "(ordinary_refund_cutoff_at IS NULL OR (state = 'reconciled' AND resolution_id IS NOT NULL AND ordinary_refund_cutoff_at >= resolved_at)) IS TRUE"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :admit do
      public? false
      accept [:purchase_id, :recipient_id]
    end

    update :record_payment do
      public? false
      accept []
      change set_attribute(:state, :paid)
      change filter expr(state == :pending)
    end

    update :confirm_nonpayable do
      public? false
      accept [:resolved_at, :resolution_id]
      change set_attribute(:state, :nonpayable)
      change filter expr(state == :pending)
    end

    if Mix.env() == :test do
      update :record_ordinary_cutoff do
        public? false
        accept [:ordinary_refund_cutoff_at]
        require_attributes [:ordinary_refund_cutoff_at]
        change filter(expr(state == :reconciled and is_nil(ordinary_refund_cutoff_at)))
      end
    end

    update :acknowledge_credit do
      public? false
      accept [:resolved_at, :resolution_id]
      change set_attribute(:state, :reconciled)
      change filter expr(state == :paid)
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :purchase_id, :uuid, primary_key?: true, allow_nil?: false
    attribute :recipient_id, :uuid, allow_nil?: false

    attribute :state, :atom,
      default: :pending,
      allow_nil?: false,
      constraints: [one_of: [:pending, :paid, :nonpayable, :reconciled]]

    attribute :resolved_at, AshPostgres.TimestamptzUsec
    # Minimum financial evidence of the owner's accepted original component;
    # never stores an answer, score, result or participant submission ID.
    attribute :ordinary_refund_cutoff_at, AshPostgres.TimestamptzUsec, sensitive?: true
    attribute :resolution_id, :uuid
    create_timestamp :admitted_at
  end

  relationships do
    belongs_to :purchase, NewYou.Commerce.Purchase do
      define_attribute? false
      allow_nil? false
    end
  end
end
