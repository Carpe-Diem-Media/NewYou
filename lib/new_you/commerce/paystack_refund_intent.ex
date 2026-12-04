defmodule NewYou.Commerce.PaystackRefundIntent do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_refund_intents"
    repo NewYou.Repo

    references do
      reference :purchase, on_delete: :restrict
      reference :quote, on_delete: :restrict
      reference :payment, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:reference, :transaction_id, :authority_digest, :request_digest],
                       "paystack_refund_intent_binding",
                       check: """
                       reference ~ '^[0-9a-f]{32}$' AND transaction_id ~ '^[1-9][0-9]{0,19}$'
                         AND octet_length(authority_digest) = 32 AND octet_length(request_digest) = 32
                         AND amount_minor > 0 AND currency = 'ZAR'
                         AND allocation IN ('plan', 'assessment', 'excess')
                       """

      check_constraint [:state, :claim_id], "paystack_refund_intent_claim",
        check: """
        (state = 'owed' AND claim_id IS NULL) OR
          (state = 'unresolved' AND claim_id IS NOT NULL)
        """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    # Digest-only obligations exist solely for the loopback proof. Genuine
    # dispatch requires an independently retained Commerce correction.
    if Mix.env() == :test do
      create :record_obligation do
        public? false

        accept [
          :purchase_id,
          :quote_id,
          :payment_id,
          :payer_id,
          :recipient_id,
          :transaction_id,
          :reference,
          :authority_digest,
          :request_digest,
          :amount_minor,
          :currency,
          :allocation
        ]

        upsert? true
        upsert_identity :allocation
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &validate_reservation/1)
        end
      end

      update :claim do
        public? false
        accept []
        require_atomic? true

        argument :claim_id, :uuid, allow_nil?: false

        change filter(expr(state == :owed and is_nil(claim_id)))
        change set_attribute(:claim_id, arg(:claim_id))
        change set_attribute(:state, :unresolved)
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
    attribute :payer_id, :uuid, allow_nil?: false
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :transaction_id, :string, allow_nil?: false, sensitive?: true
    attribute :reference, :string, allow_nil?: false, sensitive?: true
    attribute :authority_digest, :binary, allow_nil?: false, sensitive?: true
    attribute :request_digest, :binary, allow_nil?: false, sensitive?: true
    attribute :amount_minor, :integer, allow_nil?: false, constraints: [min: 1]
    attribute :currency, :string, allow_nil?: false, constraints: [match: ~r/\AZAR\z/]

    attribute :allocation, :atom,
      allow_nil?: false,
      constraints: [one_of: [:plan, :assessment, :excess]]

    attribute :claim_id, :uuid

    attribute :state, :atom,
      allow_nil?: false,
      default: :owed,
      constraints: [one_of: [:owed, :unresolved]]

    create_timestamp :established_at
  end

  relationships do
    belongs_to :purchase, NewYou.Commerce.Purchase do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :quote, NewYou.Commerce.PurchaseQuote do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :payment, NewYou.Commerce.VerifiedPayment do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :allocation, [:payment_id, :allocation]
    identity :reference, [:reference]
  end

  if Mix.env() == :test do
    require Ash.Query

    defp validate_reservation(changeset) do
      id = Ash.Changeset.get_attribute(changeset, :payment_id)
      allocation = Ash.Changeset.get_attribute(changeset, :allocation)

      with {:ok, source, purchase} <-
             NewYou.Commerce.PaystackRefundSource.bound_locked(id, allocation),
           true <-
             Enum.all?(source, fn {key, value} ->
               Ash.Changeset.get_attribute(changeset, key) == value
             end),
           reference <- Ash.Changeset.get_attribute(changeset, :reference),
           {:ok, body} <-
             NewYou.Commerce.PaystackCheckout.refund_request_body(
               Map.put(source, :reference, reference)
             ),
           true <-
             :crypto.hash(:sha256, body) ==
               Ash.Changeset.get_attribute(changeset, :request_digest),
           true <- reserve_or_replay?(changeset, source, purchase.amount_minor) do
        changeset
      else
        _ -> Ash.Changeset.add_error(changeset, field: :allocation, message: "is unavailable")
      end
    end

    defp reserve_or_replay?(changeset, source, paid_minor) do
      %{payment_id: payment, allocation: allocation} = source
      payment_claims = Ash.Query.filter(__MODULE__, payment_id == ^payment)

      case payment_claims
           |> Ash.Query.filter(allocation == ^allocation)
           |> Ash.read_one(authorize?: false) do
        {:ok, nil} ->
          case Ash.sum(payment_claims, :amount_minor, authorize?: false, default: 0) do
            {:ok, reserved} -> reserved + source.amount_minor <= paid_minor
            _ -> false
          end

        {:ok, intent} ->
          binding_fields = [:reference, :authority_digest, :request_digest | Map.keys(source)]

          Enum.all?(binding_fields, fn field ->
            Map.fetch!(intent, field) == Ash.Changeset.get_attribute(changeset, field)
          end)

        _ ->
          false
      end
    end
  end
end
