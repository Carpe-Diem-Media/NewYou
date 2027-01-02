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

    check_constraints do
      check_constraint [:started_at, :deadline, :warning_at], "attempt_elapsed_clock",
        check:
          "deadline = started_at + interval '720 hours' AND warning_at = deadline - interval '48 hours'"

      check_constraint [:claim_id, :started_scoring_at, :answers], "attempt_starter",
        check:
          "jsonb_typeof(answers) = 'object' AND ((claim_id IS NULL AND started_scoring_at IS NULL AND answers = '{}'::jsonb) OR (claim_id IS NOT NULL AND started_scoring_at IS NOT NULL AND answers <> '{}'::jsonb))"

      check_constraint [:state, :locale], "attempt_unclaimed",
        check: "state IN ('active','expired','closed') AND locale IN ('en','af')"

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
                         AND state = 'active' AND NOT recovery_required AND claim_id IS NOT NULL
                         AND frozen_revision >= 0 AND frozen_revision = revision AND accepted_at >= started_scoring_at AND accepted_at < deadline)) IS TRUE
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
    attribute :submission_operation_id, :uuid
    attribute :frozen_revision, :integer
    attribute :frozen_candidate_digest, :string, sensitive?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :expired, :closed]]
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
