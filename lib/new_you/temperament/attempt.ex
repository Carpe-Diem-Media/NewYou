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
      index [:warning_at, :id], where: "warning = 'pending'"
      index [:deadline, :id], where: "state = 'active'"
    end

    check_constraints do
      check_constraint [:started_at, :deadline, :warning_at], "attempt_elapsed_clock",
        check:
          "deadline = started_at + interval '720 hours' AND warning_at = deadline - interval '48 hours'"

      check_constraint [:state, :warning, :locale], "attempt_unclaimed",
        check:
          "state IN ('active','expired') AND warning IN ('pending','posted','suppressed') AND locale IN ('en','af')"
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

      update :expire do
        public? false
        accept []
        change atomic_update(:state, :expired)
        change atomic_update(:warning, :suppressed)
      end

      update :resolve_warning do
        public? false
        accept [:warning]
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

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :expired]]

    attribute :warning, :atom,
      allow_nil?: false,
      default: :pending,
      constraints: [one_of: [:pending, :posted, :suppressed]]
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
  end
end
