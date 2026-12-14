defmodule NewYou.Audit.PricingDenial do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_pricing_denials"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:operation, :target_id, :actor_id]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :operation, :atom,
      allow_nil?: false,
      constraints: [one_of: [:read, :draft, :allocation_approve, :approve, :withdraw]]

    attribute :target_id, :uuid
    attribute :actor_id, :uuid
    create_timestamp :created_at
  end
end
