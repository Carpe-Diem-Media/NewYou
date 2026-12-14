defmodule NewYou.Commerce.PaystackDisputeException do
  @moduledoc """
  Unbound webhook evidence for restricted reconciliation. It cannot authorize
  a payment correction, case transition or entitlement effect.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_dispute_exceptions"
    repo NewYou.Repo

    check_constraints do
      check_constraint :digest, "paystack_dispute_exception_shape",
        check: """
        octet_length(digest) = 32 AND integration = 'voelgoedwinkel' AND environment = 'test'
        AND reason IN ('unexpected', 'unmatched')
        AND (dispute_id IS NULL OR dispute_id ~ '^[1-9][0-9]{0,19}$')
        """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :retain do
        public? false
        accept [:digest, :reason, :dispute_id, :due_at]
        upsert? true
        upsert_identity :body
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
    attribute :digest, :binary, allow_nil?: false, sensitive?: true
    attribute :integration, :atom, allow_nil?: false, default: :voelgoedwinkel
    attribute :environment, :atom, allow_nil?: false, default: :test
    attribute :reason, :atom, allow_nil?: false, constraints: [one_of: [:unexpected, :unmatched]]
    attribute :dispute_id, :string, sensitive?: true
    attribute :due_at, :string
    create_timestamp :received_at
  end

  identities do
    identity :body, [:integration, :environment, :digest]
  end
end
