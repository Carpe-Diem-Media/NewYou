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
        change filter(expr(state == :active and not recovery_required))
      end

      update :preserve do
        public? false
        accept []
        change filter(expr(state == :active))
        change atomic_update(:recovery_required, true)
      end

      update :close_obligation do
        public? false
        accept []
        change filter(expr(state == :active and recovery_required))
        change atomic_update(:state, :closed)
        change atomic_update(:recovery_required, false)
      end

      update :expire do
        public? false
        accept []
        change filter(expr(state == :active and not recovery_required))
        change atomic_update(:state, :expired)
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

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :expired, :closed]]
  end

  relationships do
    has_one :reminder, NewYou.Communications.AssessmentReminder do
      destination_attribute :attempt_id
    end
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
  end
end
