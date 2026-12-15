defmodule NewYou.Commerce.FixtureCommercialDecision do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_fixture_commercial_decisions"
    repo NewYou.Repo

    references do
      reference :purchase, on_delete: :delete
    end

    check_constraints do
      check_constraint [:state, :review, :approved_at, :expires_at, :refund_id, :closed_at],
                       "fixture_commercial_decision_state",
                       check: """
                       amount_minor > 0 AND octet_length(binding) = 32 AND
                       (review IS NULL) = (approved_at IS NULL) AND
                       (review IS NULL OR (expires_at > approved_at AND expires_at <= approved_at + interval '24 hours')) AND
                       (closed_at IS NULL OR state = 'applied') AND (
                       (state IN ('proposed', 'rejected') AND review IS NULL AND expires_at IS NULL AND refund_id IS NULL) OR
                       (state = 'withdrawn' AND (review IS NULL) = (expires_at IS NULL) AND refund_id IS NULL) OR
                         (state IN ('approved', 'expired', 'invalidated') AND review IS NOT NULL AND expires_at IS NOT NULL AND refund_id IS NULL) OR
                         (state = 'applied' AND review IS NOT NULL AND expires_at IS NOT NULL AND refund_id IS NOT NULL)
                       )
                       """
    end
  end

  actions do
    if Mix.env() == :test do
      read :read do
        primary? true
        public? false
      end

      create :propose do
        public? false

        accept [
          :purchase_id,
          :payment_id,
          :maker_id,
          :allocation,
          :amount_minor,
          :reason,
          :binding,
          :operation_id
        ]
      end

      update :approve do
        public? false
        accept [:review, :approved_at, :expires_at]
        change filter(expr(state == :proposed))
        change set_attribute(:state, :approved)
      end

      update :reject do
        public? false
        accept []
        change filter(expr(state == :proposed))
        change set_attribute(:state, :rejected)
      end

      update :withdraw do
        public? false
        accept []
        change filter(expr(state in [:proposed, :approved]))
        change set_attribute(:state, :withdrawn)
      end

      update :invalidate do
        public? false
        accept [:state]
        validate one_of(:state, [:expired, :invalidated])
        change filter(expr(state == :approved))
      end

      update :consume do
        public? false
        accept [:refund_id]
        change filter(expr(state == :approved))
        change set_attribute(:state, :applied)
      end

      update :close do
        public? false
        accept [:closed_at]
        change filter(expr(state == :applied and is_nil(closed_at)))
        validate present(:closed_at)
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
    create_timestamp :created_at
    attribute :payment_id, :uuid, allow_nil?: false
    attribute :maker_id, :uuid, allow_nil?: false

    attribute :allocation, :atom,
      allow_nil?: false,
      constraints: [one_of: [:plan, :assessment, :excess]]

    attribute :amount_minor, :integer, allow_nil?: false, constraints: [min: 1]

    attribute :reason, :atom,
      allow_nil?: false,
      constraints: [one_of: [:unused_component, :verified_excess]]

    attribute :binding, :binary, allow_nil?: false, sensitive?: true
    # Optional maker-supplied submission identity. A replayed proposal page
    # resolves to its original decision instead of minting a competitor.
    attribute :operation_id, :uuid
    attribute :review, :map, sensitive?: true
    attribute :approved_at, :utc_datetime_usec
    attribute :expires_at, :utc_datetime_usec
    attribute :refund_id, :uuid
    attribute :closed_at, :utc_datetime_usec

    attribute :state, :atom do
      allow_nil? false
      default :proposed

      constraints one_of: [
                    :proposed,
                    :approved,
                    :rejected,
                    :withdrawn,
                    :expired,
                    :invalidated,
                    :applied
                  ]
    end
  end

  relationships do
    belongs_to :purchase, NewYou.Commerce.Purchase do
      allow_nil? false
      attribute_writable? true
      public? false
    end
  end

  identities do
    identity :unique_operation, [:purchase_id, :operation_id]
  end
end
