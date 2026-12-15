defmodule NewYou.Commerce.PaystackRefundReceipt do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_refund_receipts"
    repo NewYou.Repo

    references do
      reference :intent, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:digest, :provider_refund_id, :status], "paystack_refund_receipt_shape",
        check: """
        octet_length(digest) = 32 AND provider_refund_id ~ '^[1-9][0-9]{0,19}$'
          AND status IN ('pending', 'processing', 'needs_attention', 'failed', 'processed')
        """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() in [:dev, :test] do
      create :receive_evidence do
        public? false
        accept [:intent_id, :digest, :provider_refund_id, :status, :source]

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
    attribute :provider_refund_id, :string, allow_nil?: false, sensitive?: true

    attribute :source, :atom,
      allow_nil?: false,
      default: :webhook,
      constraints: [one_of: [:webhook, :reconciliation]]

    attribute :status, :atom,
      allow_nil?: false,
      constraints: [one_of: [:pending, :processing, :needs_attention, :failed, :processed]]

    create_timestamp :received_at
  end

  relationships do
    belongs_to :intent, NewYou.Commerce.PaystackRefundIntent do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :body, [:intent_id, :digest]
  end
end
