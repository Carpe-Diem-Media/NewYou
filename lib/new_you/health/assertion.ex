defmodule NewYou.Health.Assertion do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Health,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "health_assertions"
    repo NewYou.Repo

    references do
      reference :parent,
        match_with: [
          recipient_id: :recipient_id,
          purchase_id: :purchase_id,
          right_id: :right_id,
          payment_id: :payment_id
        ],
        on_delete: :delete
    end

    check_constraints do
      check_constraint [:kind, :value, :parent_id], "health_assertion_shape",
        check: """
        (kind = 'observation' AND value IS NOT NULL AND value IN ('fixture_a', 'fixture_b') AND parent_id IS NULL) OR
        (kind = 'correction' AND value IS NOT NULL AND value IN ('fixture_a', 'fixture_b') AND parent_id IS NOT NULL) OR
        (kind = 'retraction' AND value IS NULL AND parent_id IS NOT NULL)
        """

      check_constraint [:origin, :version], "health_assertion_provenance",
        check: "origin = 'member_reported' AND version > 0"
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
          :recipient_id,
          :purchase_id,
          :right_id,
          :payment_id,
          :operation_id,
          :kind,
          :value,
          :parent_id,
          :effective_at,
          :version
        ]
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
    attribute :recipient_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :purchase_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :right_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :payment_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :operation_id, :uuid, allow_nil?: false, sensitive?: true

    attribute :kind, :atom,
      allow_nil?: false,
      constraints: [one_of: [:observation, :correction, :retraction]],
      sensitive?: true

    attribute :origin, :atom,
      allow_nil?: false,
      default: :member_reported,
      constraints: [one_of: [:member_reported]],
      sensitive?: true

    attribute :value, :atom,
      constraints: [one_of: [:fixture_a, :fixture_b]],
      sensitive?: true

    attribute :parent_id, :uuid, sensitive?: true
    attribute :effective_at, :utc_datetime_usec, allow_nil?: false, sensitive?: true
    attribute :version, :integer, allow_nil?: false, constraints: [min: 1]
    create_timestamp :known_at, type: :utc_datetime_usec
  end

  relationships do
    belongs_to :parent, __MODULE__ do
      allow_nil? true
      define_attribute? false
      attribute_writable? true
    end
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
    identity :subject_version, [:recipient_id, :version]
    identity :exact_owner, [:id, :recipient_id, :purchase_id, :right_id, :payment_id]
    identity :lineage_child, [:parent_id], nils_distinct?: true
  end
end
