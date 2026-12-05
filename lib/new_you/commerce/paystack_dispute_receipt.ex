defmodule NewYou.Commerce.PaystackDisputeReceipt do
  @moduledoc """
  Minimized Paystack TEST dispute evidence linked to a verified payment.

  Receipt storage does not qualify the source or establish a dispute outcome.
  Reconciliation versions are internal and do not order provider observations.
  Receipt writes require the verified Paystack TEST payment source.
  """

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_dispute_receipts"
    repo NewYou.Repo

    references do
      reference :payment, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:digest, :provider_domain], "paystack_dispute_receipt_shape",
        check: """
        octet_length(digest) = 32 AND provider_domain = 'test' AND
        (applied_version IS NULL OR applied_version > 0) AND
        integration = 'voelgoedwinkel' AND environment = 'test' AND
        ((source = 'webhook' AND read_token IS NULL AND event IN ('charge.dispute.create', 'charge.dispute.remind', 'charge.dispute.resolve')) OR
         (source = 'read' AND read_token IS NOT NULL AND event = 'api_read')) AND
        state IN ('pending', 'qualified', 'unresolved', 'quarantined') AND
        dispute_id ~ '^[1-9][0-9]{0,19}$' AND
        transaction_id ~ '^[1-9][0-9]{0,19}$' AND
        octet_length(reference) BETWEEN 1 AND 128 AND
        transaction_amount_minor > 0 AND octet_length(transaction_currency) = 3 AND
        (refund_amount_minor IS NULL OR refund_amount_minor >= 0) AND
        (dispute_currency IS NULL OR octet_length(dispute_currency) = 3) AND
        octet_length(provider_status) BETWEEN 1 AND 64 AND
        (resolution IS NULL OR octet_length(resolution) BETWEEN 1 AND 256) AND
        (due_at IS NULL OR octet_length(due_at) BETWEEN 1 AND 256)
        """
    end

    custom_indexes do
      index [:payment_id]
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() in [:dev, :test] do
      create :receive do
        public? false

        accept [
          :payment_id,
          :digest,
          :dispute_id,
          :transaction_id,
          :reference,
          :transaction_amount_minor,
          :transaction_currency,
          :refund_amount_minor,
          :dispute_currency,
          :provider_domain,
          :provider_status,
          :resolution,
          :due_at,
          :source,
          :read_token,
          :event
        ]

        change &validate_source/2
        upsert? true
        upsert_identity :evidence
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true
      end

      update :mark_applied do
        public? false
        accept [:applied_version]
        change filter(expr(is_nil(applied_version)))
        change set_attribute(:state, :qualified)
      end

      update :quarantine_pending do
        public? false
        accept []
        change filter(expr(state == :pending))
        change set_attribute(:state, :quarantined)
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
    attribute :dispute_id, :string, allow_nil?: false, sensitive?: true
    attribute :transaction_id, :string, allow_nil?: false, sensitive?: true
    attribute :reference, :string, allow_nil?: false, sensitive?: true
    attribute :transaction_amount_minor, :integer, allow_nil?: false
    attribute :transaction_currency, :string, allow_nil?: false
    attribute :refund_amount_minor, :integer
    attribute :dispute_currency, :string
    attribute :provider_domain, :string, allow_nil?: false
    attribute :provider_status, :string, allow_nil?: false
    attribute :resolution, :string
    attribute :due_at, :string
    attribute :integration, :atom, allow_nil?: false, default: :voelgoedwinkel
    attribute :environment, :atom, allow_nil?: false, default: :test
    attribute :source, :atom, allow_nil?: false, constraints: [one_of: [:webhook, :read]]
    attribute :read_token, :uuid
    # This is an internal receipt-application checkpoint, not provider ordering.
    attribute :applied_version, :integer, constraints: [min: 1]
    attribute :event, :string, allow_nil?: false

    attribute :state, :atom,
      allow_nil?: false,
      default: :pending,
      constraints: [one_of: [:pending, :qualified, :unresolved, :quarantined]]

    create_timestamp :received_at
  end

  if Mix.env() in [:dev, :test] do
    defp validate_source(changeset, _) do
      payment_id = Ash.Changeset.get_attribute(changeset, :payment_id)
      transaction_id = Ash.Changeset.get_attribute(changeset, :transaction_id)

      with {:ok, %{provider_receipt_id: receipt_id, provider_transaction_id: ^transaction_id}}
           when not is_nil(receipt_id) and not is_nil(transaction_id) <-
             Ash.get(NewYou.Commerce.VerifiedPayment, payment_id, authorize?: false),
           {:ok, %{integration: :voelgoedwinkel, environment: :test}} <-
             Ash.get(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false) do
        changeset
      else
        _ -> Ash.Changeset.add_error(changeset, field: :payment_id, message: "is unavailable")
      end
    end
  end

  relationships do
    belongs_to :payment, NewYou.Commerce.VerifiedPayment do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :evidence, [:integration, :environment, :source, :read_token, :digest],
      nils_distinct?: false
  end
end
