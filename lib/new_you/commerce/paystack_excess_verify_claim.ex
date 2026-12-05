defmodule NewYou.Commerce.PaystackExcessVerifyClaim do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_excess_verify_claims"
    repo NewYou.Repo

    references do
      reference :binding, on_delete: :restrict
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() in [:dev, :test] do
      create :claim do
        public? false
        accept [:id, :binding_id]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    create_timestamp :claimed_at
  end

  relationships do
    belongs_to :binding, NewYou.Commerce.PaystackExcessBinding,
      allow_nil?: false,
      attribute_writable?: true
  end
end
