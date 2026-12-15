defmodule NewYou.Commerce.AllocationApproval do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_allocation_approvals"
    repo NewYou.Repo
  end

  actions do
    defaults [:read]

    create :approve do
      public? false
      accept [:offer_id, :id]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    create_timestamp :created_at
  end

  relationships do
    belongs_to :offer, NewYou.Commerce.OfferVersion do
      allow_nil? false
    end
  end

  identities do
    identity :offer, [:offer_id]
  end
end
