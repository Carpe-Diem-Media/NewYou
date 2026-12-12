defmodule NewYou.Commerce.PaystackRefundIntent do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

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

      check_constraint [:fixture_port, :fixture_certificate, :reconcile_after, :reconcile_round],
                       "paystack_refund_schedule_shape",
                       check: """
                       reconcile_round BETWEEN 0 AND 6 AND
                         ((fixture_port IS NULL AND fixture_certificate IS NULL AND
                           ((reconcile_after IS NULL AND reconcile_round = 0) OR
                            (allocation = 'excess' AND claim_id IS NOT NULL AND
                             (reconcile_round < 6 OR reconcile_after IS NULL)))) OR
                          (claim_id IS NOT NULL AND fixture_port BETWEEN 1 AND 65535
                           AND fixture_port IS NOT NULL AND fixture_certificate IS NOT NULL
                           AND octet_length(fixture_certificate) BETWEEN 1 AND 8192
                           AND (reconcile_round < 6 OR reconcile_after IS NULL)))
                       """
    end

    custom_indexes do
      index [:reconcile_after],
        where: "reconcile_after IS NOT NULL",
        name: "paystack_refund_read_due"
    end
  end

  if Mix.env() in [:dev, :test] do
    @read_queue if Mix.env() == :test, do: :commerce_paystack_refund, else: :commerce

    oban do
      triggers do
        trigger :read_due do
          action :read_due
          where expr(reconcile_after <= now())
          scheduler_cron "* * * * *"
          queue @read_queue
          max_attempts 1
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.ReadPaystackRefund
          scheduler_module_name NewYou.Commerce.Schedulers.ReadPaystackRefund
        end
      end
    end
  end

  actions do
    read :read do
      primary? true
      public? false
      pagination keyset?: true, required?: false
    end

    if Mix.env() in [:dev, :test] do
      create :record_owned_excess do
        public? false
        accept [:payment_id]
        upsert? true
        upsert_identity :allocation
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &NewYou.Commerce.PaystackExcess.bind_transport/1)
        end
      end

      update :complete_reconciliation do
        public? false
        accept []
        change set_attribute(:reconcile_after, nil)
      end

      update :reserve_reconciliation do
        public? false
        accept []
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &reserve_due_round/1)
        end
      end

      action :read_due do
        public? false
        argument :primary_key, :map, allow_nil?: false

        run fn input, _ ->
          NewYou.Commerce.PaystackRefundDispatch.read_due(input.arguments.primary_key["id"])
        end
      end
    end

    if Mix.env() in [:dev, :test] do
      update :claim_owned_excess do
        public? false
        accept []
        require_atomic? true

        change filter(expr(allocation == :excess and state == :owed and is_nil(claim_id)))
        argument :claim_id, :uuid, allow_nil?: false
        argument :reconcile_after, AshPostgres.TimestamptzUsec

        if Mix.env() == :test do
          argument :fixture_port, :integer, allow_nil?: false, constraints: [min: 1, max: 65_535]
          argument :fixture_certificate, :binary, allow_nil?: false
          change set_attribute(:fixture_port, arg(:fixture_port))
          change set_attribute(:fixture_certificate, arg(:fixture_certificate))
        end

        change set_attribute(:claim_id, arg(:claim_id))
        change set_attribute(:state, :unresolved)
        change set_attribute(:reconcile_after, arg(:reconcile_after))
      end
    end

    # Digest-only obligations exist solely for the loopback proof. Genuine
    # dispatch requires an independently retained Commerce correction.
    if Mix.env() == :test do
      update :resume_discovered_read do
        public? false
        accept []

        change filter(
                 expr(
                   state == :unresolved and not is_nil(claim_id) and
                     not is_nil(fixture_port) and not is_nil(fixture_certificate) and
                     is_nil(reconcile_after) and reconcile_round < 6
                 )
               )

        change set_attribute(:reconcile_after, &__MODULE__.recovery_now/0)
      end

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
        argument :fixture_port, :integer, allow_nil?: false, constraints: [min: 1, max: 65_535]
        argument :fixture_certificate, :binary, allow_nil?: false
        argument :reconcile_after, AshPostgres.TimestamptzUsec, allow_nil?: false

        change filter(expr(state == :owed and is_nil(claim_id)))
        change set_attribute(:claim_id, arg(:claim_id))
        change set_attribute(:state, :unresolved)
        change set_attribute(:fixture_port, arg(:fixture_port))
        change set_attribute(:fixture_certificate, arg(:fixture_certificate))
        change set_attribute(:reconcile_after, arg(:reconcile_after))
      end
    end
  end

  policies do
    if Mix.env() in [:dev, :test] do
      policy action([:read, :read_due]) do
        authorize_if AshOban.Checks.AshObanInteraction
      end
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
    attribute :fixture_port, :integer, constraints: [min: 1, max: 65_535]
    attribute :fixture_certificate, :binary, sensitive?: true
    attribute :reconcile_after, AshPostgres.TimestamptzUsec

    attribute :reconcile_round, :integer,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0, max: 6]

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

  if Mix.env() in [:dev, :test] do
    require Ash.Query

    if Mix.env() == :test do
      def recovery_now, do: Process.get({__MODULE__, :recovery_clock}, DateTime.utc_now())
    else
      def recovery_now, do: DateTime.utc_now()
    end

    defp reserve_due_round(changeset) do
      id = changeset.data.id
      now = recovery_now()

      with true <- Ash.DataLayer.in_transaction?(__MODULE__),
           {:ok, %__MODULE__{reconcile_round: current}} <-
             __MODULE__
             |> Ash.Query.filter(id == ^id and reconcile_after <= ^now and reconcile_round < 6)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false) do
        round = current + 1
        next = if round < 6, do: DateTime.add(now, 90 * Integer.pow(2, round - 1))

        changeset
        |> Ash.Changeset.force_change_attribute(:reconcile_round, round)
        |> Ash.Changeset.force_change_attribute(:reconcile_after, next)
      else
        _ -> Ash.Changeset.add_error(changeset, field: :reconcile_after, message: "is not due")
      end
    end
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
