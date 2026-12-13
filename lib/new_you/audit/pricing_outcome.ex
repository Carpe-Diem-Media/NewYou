defmodule NewYou.Audit.PricingOutcome do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_pricing_outcomes"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:attempt_id, :outcome]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :attempt_id, :uuid, allow_nil?: false
    attribute :outcome, :atom, allow_nil?: false, constraints: [one_of: [:failed, :succeeded]]
    create_timestamp :created_at
  end

  identities do
    identity :attempt, [:attempt_id]
  end
end
