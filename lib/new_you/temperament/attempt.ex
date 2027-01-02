defmodule NewYou.Temperament.Attempt do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_attempts"
    repo NewYou.Repo

    custom_indexes do
      index [:recipient_id], unique: true, where: "state = 'active'"
      index [:warning_at, :id], where: "state = 'active'"
      index [:deadline, :id], where: "state = 'active'"

      index [:recipient_id, :submission_operation_id],
        unique: true,
        where: "submission_operation_id IS NOT NULL"

      index [:claim_id], unique: true, where: "accepted_at IS NOT NULL"
    end

    # Match the original immutable candidate when writing a frozen tuple. The
    # relation is for lookup only and adds no new deletion/FK side effect.
    references do
      reference :frozen_candidate, ignore?: true
    end

    # Accepted input and its provenance are immutable even beneath Ash actions.
    # Ordinary old edits remain allowed; erasure still destroys the same row.
    custom_statements do
      statement :delivered_attempt_guard_function do
        after_tables [
          "temperament_assessment_availabilities",
          "temperament_assessment_delivery_history",
          "entitlements_plan_rights"
        ]

        up """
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
        """

        down "DROP FUNCTION assessment_delivered_attempt_guard();"
      end

      statement :delivered_attempt_guard_trigger do
        after_tables [
          "temperament_assessment_availabilities",
          "temperament_assessment_delivery_history",
          "entitlements_plan_rights"
        ]

        up "CREATE TRIGGER assessment_delivered_attempt_guard BEFORE INSERT OR UPDATE ON temperament_attempts FOR EACH ROW EXECUTE FUNCTION assessment_delivered_attempt_guard();"

        down "DROP TRIGGER assessment_delivered_attempt_guard ON temperament_attempts;"
      end

      statement :attempt_frozen_immutable_function do
        up """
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
        """

        down "DROP FUNCTION temperament_attempt_frozen_immutable();"
      end

      statement :attempt_frozen_immutable_trigger do
        up "CREATE TRIGGER temperament_attempt_frozen_immutable BEFORE UPDATE ON temperament_attempts FOR EACH ROW EXECUTE FUNCTION temperament_attempt_frozen_immutable();"
        down "DROP TRIGGER temperament_attempt_frozen_immutable ON temperament_attempts;"
      end
    end

    check_constraints do
      check_constraint [:started_at, :deadline, :warning_at], "attempt_elapsed_clock",
        check:
          "deadline = started_at + interval '720 hours' AND warning_at = deadline - interval '48 hours'"

      check_constraint [:claim_id, :started_scoring_at, :answers], "attempt_starter",
        check:
          "jsonb_typeof(answers) = 'object' AND ((claim_id IS NULL AND started_scoring_at IS NULL AND answers = '{}'::jsonb) OR (claim_id IS NOT NULL AND started_scoring_at IS NOT NULL AND answers <> '{}'::jsonb))"

      check_constraint [:state, :locale], "attempt_unclaimed",
        check: "state IN ('active','expired','closed','delivered') AND locale IN ('en','af')"

      check_constraint [
                         :accepted_at,
                         :frozen_revision,
                         :submission_operation_id,
                         :frozen_candidate_digest
                       ],
                       "attempt_frozen_submission",
                       check: """
                       ((accepted_at IS NULL AND frozen_revision IS NULL AND submission_operation_id IS NULL
                         AND frozen_candidate_digest IS NULL) OR
                        (accepted_at IS NOT NULL AND frozen_revision IS NOT NULL AND submission_operation_id IS NOT NULL
                         AND frozen_candidate_digest IS NOT NULL AND frozen_candidate_digest ~ '^[a-f0-9]{64}$'
                         AND state IN ('active','delivered') AND NOT recovery_required AND claim_id IS NOT NULL
                         AND frozen_revision >= 0 AND frozen_revision = revision AND accepted_at >= started_scoring_at AND accepted_at < deadline)) IS TRUE
                       """

      check_constraint [:delivery_id, :state], "attempt_delivered_receipt",
        check: """
        ((delivery_id IS NULL AND state<>'delivered') OR
          (delivery_id IS NOT NULL AND state='delivered' AND accepted_at IS NOT NULL
            AND frozen_method_id IS NOT NULL AND NOT recovery_required)) IS TRUE
        """

      check_constraint [
                         :frozen_method_id,
                         :frozen_method_version,
                         :frozen_method_digest,
                         :frozen_source_digest
                       ],
                       "attempt_frozen_method",
                       check: """
                       ((frozen_method_id IS NULL AND frozen_method_version IS NULL AND frozen_method_digest IS NULL
                         AND frozen_source_digest IS NULL) OR
                        (accepted_at IS NOT NULL AND frozen_method_id IS NOT NULL AND length(frozen_method_id) BETWEEN 1 AND 48
                         AND frozen_method_version IS NOT NULL AND frozen_method_version > 0
                         AND frozen_method_digest IS NOT NULL AND frozen_method_digest ~ '^[a-f0-9]{64}$'
                         AND frozen_source_digest IS NOT NULL AND frozen_source_digest ~ '^[a-f0-9]{64}$')) IS TRUE
                       """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :start do
        public? false

        accept [
          :recipient_id,
          :purchase_id,
          :right_id,
          :operation_id,
          :author_id,
          :candidate_id,
          :locale,
          :started_at,
          :warning_at,
          :deadline
        ]
      end

      update :save_progress do
        public? false
        accept [:answers, :feedback, :last_edit, :revision, :claim_id, :started_scoring_at]
        change filter(expr(state == :active and not recovery_required and is_nil(accepted_at)))
      end

      update :preserve do
        public? false
        accept []
        change filter(expr(state == :active and is_nil(accepted_at)))
        change atomic_update(:recovery_required, true)
      end

      update :close_obligation do
        public? false
        accept []
        change filter(expr(state == :active and recovery_required and is_nil(accepted_at)))
        change atomic_update(:state, :closed)
        change atomic_update(:recovery_required, false)
      end

      update :expire do
        public? false
        accept []
        change filter(expr(state == :active and not recovery_required and is_nil(accepted_at)))
        change atomic_update(:state, :expired)
      end

      # Storage substrate only. No Domain delegate or participant/worker caller.
      # Full T02 must acquire current owner guards and validate the pinned source,
      # completeness and method before invoking a future acceptance boundary.
      update :freeze_storage do
        public? false
        accept [:accepted_at, :submission_operation_id]
        require_attributes [:accepted_at, :submission_operation_id]

        argument :expected_revision, :integer, allow_nil?: false
        argument :expected_claim_id, :uuid, allow_nil?: false
        argument :expected_candidate_id, :uuid, allow_nil?: false
        argument :expected_candidate_digest, :string, allow_nil?: false, sensitive?: true

        change filter(
                 expr(
                   state == :active and not recovery_required and is_nil(accepted_at) and
                     claim_id == ^arg(:expected_claim_id) and revision == ^arg(:expected_revision) and
                     candidate_id == ^arg(:expected_candidate_id) and
                     exists(frozen_candidate, digest == ^arg(:expected_candidate_digest))
                 )
               )

        change atomic_update(:frozen_revision, expr(revision))
        change set_attribute(:frozen_candidate_digest, arg(:expected_candidate_digest))
      end

      # Full owner-validated acceptance is the only path to a method-pinned
      # pending fulfilment. The earlier storage fixture lacks method provenance.
      update :freeze_submission do
        public? false

        accept [
          :accepted_at,
          :submission_operation_id,
          :frozen_method_id,
          :frozen_method_version,
          :frozen_method_digest,
          :frozen_source_digest
        ]

        require_attributes [
          :accepted_at,
          :submission_operation_id,
          :frozen_method_id,
          :frozen_method_version,
          :frozen_method_digest,
          :frozen_source_digest
        ]

        argument :expected_revision, :integer, allow_nil?: false
        argument :expected_claim_id, :uuid, allow_nil?: false
        argument :expected_candidate_id, :uuid, allow_nil?: false
        argument :expected_candidate_digest, :string, allow_nil?: false, sensitive?: true

        change filter(
                 expr(
                   state == :active and not recovery_required and is_nil(accepted_at) and
                     claim_id == ^arg(:expected_claim_id) and revision == ^arg(:expected_revision) and
                     candidate_id == ^arg(:expected_candidate_id) and
                     exists(frozen_candidate, digest == ^arg(:expected_candidate_digest))
                 )
               )

        change atomic_update(:frozen_revision, expr(revision))
        change set_attribute(:frozen_candidate_digest, arg(:expected_candidate_digest))
      end

      update :mark_delivered do
        public? false
        accept [:delivery_id]
        require_attributes [:delivery_id]

        change filter(
                 expr(
                   state == :active and not is_nil(accepted_at) and not is_nil(frozen_method_id) and
                     is_nil(delivery_id) and not recovery_required
                 )
               )

        change atomic_update(:state, :delivered)
      end

      destroy :erase do
        public? false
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
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :purchase_id, :uuid, allow_nil?: false
    attribute :right_id, :uuid, allow_nil?: false
    attribute :operation_id, :uuid, allow_nil?: false
    attribute :author_id, :uuid, allow_nil?: false
    attribute :candidate_id, :uuid, allow_nil?: false
    attribute :locale, :string, allow_nil?: false
    attribute :started_at, AshPostgres.TimestamptzUsec, allow_nil?: false
    attribute :warning_at, AshPostgres.TimestamptzUsec, allow_nil?: false
    attribute :deadline, AshPostgres.TimestamptzUsec, allow_nil?: false

    attribute :answers, :map, allow_nil?: false, default: %{}, sensitive?: true
    attribute :feedback, :boolean, sensitive?: true
    attribute :last_edit, :string, sensitive?: true
    attribute :revision, :integer, allow_nil?: false, default: 0
    attribute :claim_id, :uuid
    attribute :started_scoring_at, AshPostgres.TimestamptzUsec
    attribute :recovery_required, :boolean, allow_nil?: false, default: false

    # All-null is an ordinary attempt. All-present is the distinct inert pending
    # submission tuple; it must never be interpreted as technical recovery,
    # scoring/result completion, paid availability or consumed credit.
    attribute :accepted_at, AshPostgres.TimestamptzUsec
    attribute :delivery_id, :uuid
    attribute :submission_operation_id, :uuid
    attribute :frozen_revision, :integer
    attribute :frozen_candidate_digest, :string, sensitive?: true
    attribute :frozen_method_id, :string
    attribute :frozen_method_version, :integer
    attribute :frozen_method_digest, :string, sensitive?: true
    attribute :frozen_source_digest, :string, sensitive?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :expired, :closed, :delivered]]
  end

  relationships do
    belongs_to :frozen_candidate, NewYou.Temperament.Candidate do
      define_attribute? false
      source_attribute :candidate_id
      allow_nil? false
      public? false
    end

    has_one :reminder, NewYou.Communications.AssessmentReminder do
      destination_attribute :attempt_id
    end
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
  end
end
