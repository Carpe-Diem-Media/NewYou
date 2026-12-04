defmodule NewYou.Commerce.PaystackExcessBinding do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_excess_bindings"
    repo NewYou.Repo

    references do
      reference :primary_payment, on_delete: :restrict
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() in [:dev, :test] do
      create :bind do
        public? false
        accept [:primary_payment_id]
        change set_attribute(:reference, &NewYou.Commerce.PaystackExcess.new_reference/0)

        change fn changeset, _ ->
          Ash.Changeset.before_action(
            changeset,
            &NewYou.Commerce.PaystackExcess.validate_binding/1
          )
        end

        upsert? true
        upsert_identity :primary_payment
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true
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
    attribute :reference, :string, allow_nil?: false, sensitive?: true
    create_timestamp :bound_at
  end

  relationships do
    belongs_to :primary_payment, NewYou.Commerce.VerifiedPayment do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :primary_payment, [:primary_payment_id]
    identity :reference, [:reference]
  end
end
