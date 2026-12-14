defmodule NewYou.Audit.PricingAttempt do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_pricing_attempts"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :admit do
      public? false

      accept [
        :request_id,
        :actor_id,
        :grant_id,
        :grant_version,
        :operation,
        :target_id,
        :expected_id,
        :changes
      ]
    end

    update :complete do
      public? false
      require_atomic? false
      accept [:result_id]
      change set_attribute(:completed, true)
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :purpose, :string, allow_nil?: false, default: "pricing_management"
    attribute :request_id, :uuid, allow_nil?: false
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false

    attribute :operation, :atom,
      allow_nil?: false,
      constraints: [one_of: [:read, :draft, :allocation_approve, :approve, :withdraw]]

    attribute :target_id, :uuid
    attribute :expected_id, :uuid
    attribute :changes, :map, allow_nil?: false, default: %{}
    attribute :completed, :boolean, allow_nil?: false, default: false
    attribute :result_id, :uuid
    create_timestamp :created_at
  end

  identities do
    identity :request, [:request_id]
  end
end
