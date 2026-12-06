defmodule NewYou.Commerce.PaystackDisputeCase do
  @moduledoc """
  Durable Paystack TEST dispute reconciliation state. Provider fields are evidence,
  not a sequence; the versions below are local reconciliation and delivery fences.
  """

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  postgres do
    table "commerce_paystack_dispute_cases"
    repo NewYou.Repo

    references do
      reference :payment, on_delete: :restrict
      reference :last_receipt, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:dispute_id, :state], "paystack_dispute_case_shape",
        check: """
        dispute_id ~ '^[1-9][0-9]{0,19}$' AND integration = 'voelgoedwinkel' AND
        environment = 'test' AND state IN ('unresolved', 'conflict', 'contested', 'restored', 'lost') AND
        reconcile_version >= 0 AND effect_version >= 0 AND
        acknowledged_version BETWEEN 0 AND effect_version AND read_round BETWEEN 0 AND 6 AND
        cardinality(read_tokens) <= 6 AND array_position(read_tokens, NULL) IS NULL AND
        (read_round < 6 OR read_after IS NULL) AND
        (provider_status IS NULL OR octet_length(provider_status) BETWEEN 1 AND 64) AND
        (resolution IS NULL OR octet_length(resolution) BETWEEN 1 AND 256) AND
        (refund_amount_minor IS NULL OR refund_amount_minor >= 0) AND
        (dispute_currency IS NULL OR octet_length(dispute_currency) = 3) AND
        (due_at IS NULL OR octet_length(due_at) BETWEEN 1 AND 256) AND
        qualified_effect IN ('none', 'suspend', 'restore', 'end')
        """
    end

    custom_indexes do
      index [:read_after], where: "read_after IS NOT NULL", name: "paystack_dispute_case_read_due"

      index [:id],
        where: "acknowledged_version < effect_version",
        name: "paystack_dispute_effect_due"

      index [:payment_id]
    end
  end

  if Mix.env() in [:dev, :test] do
    @queue if Mix.env() == :test, do: :commerce_paystack_refund, else: :commerce
    oban do
      triggers do
        if Mix.env() in [:dev, :test] do
          trigger :deliver do
            action :deliver
            where expr(acknowledged_version < effect_version)
            scheduler_cron "* * * * *"
            queue @queue
            max_attempts 1
            log_errors? false
            log_final_error? false
            worker_module_name NewYou.Commerce.Workers.DeliverPaystackDisputeCase
            scheduler_module_name NewYou.Commerce.Schedulers.DeliverPaystackDisputeCase
          end
        end

        trigger :read_due do
          action :read_due
          where expr(read_after <= now())
          scheduler_cron "* * * * *"
          queue @queue
          max_attempts 1
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.ReadPaystackDisputeCase
          scheduler_module_name NewYou.Commerce.Schedulers.ReadPaystackDisputeCase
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
      create :bind do
        public? false
        accept []
        argument :receipt_id, :uuid, allow_nil?: false
        change &bind_receipt/2
        upsert? true
        upsert_identity :provider_dispute
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true
      end

      create :bind_known do
        public? false
        accept []
        argument :payment_id, :uuid, allow_nil?: false
        argument :dispute_id, :string, allow_nil?: false
        change &bind_known/2
        upsert? true
        upsert_identity :provider_dispute
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true
      end

      update :reserve_read do
        public? false
        accept []
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &reserve_read/1)
        end
      end

      update :flag_superseded_read do
        public? false
        accept []
        argument :receipt_id, :uuid, allow_nil?: false
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &flag_superseded_read/1)
        end
      end

      update :flag_terminal_disagreement do
        public? false
        accept []
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &flag_terminal_disagreement/1)
        end
      end

      update :apply_receipt do
        public? false
        accept []
        argument :receipt_id, :uuid, allow_nil?: false
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &apply_receipt/1)
        end
      end

      update :acknowledge do
        public? false
        accept []
        argument :version, :integer, allow_nil?: false, constraints: [min: 0]
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &acknowledge/1)
        end
      end

      update :refresh_effect do
        public? false
        accept []
        require_atomic? false

        change fn changeset, _ ->
          Ash.Changeset.before_action(changeset, &refresh_effect/1)
        end
      end

      if Mix.env() == :test do
        update :qualify_test_outcome do
          public? false
          accept []
          argument :outcome, :atom, allow_nil?: false, constraints: [one_of: [:restored, :lost]]
          argument :evidence_receipt_id, :uuid, allow_nil?: false
          argument :component_scope, :atom, allow_nil?: false, constraints: [one_of: [:payment]]
          argument :terminal_evidence, :map, allow_nil?: false
          require_atomic? false

          change fn changeset, _ ->
            Ash.Changeset.before_action(changeset, &qualify_test_outcome/1)
          end
        end

        update :expire_read_backoff_for_test do
          public? false
          accept []
          require_atomic? false

          change fn changeset, _ ->
            Ash.Changeset.before_action(changeset, &expire_read_backoff_for_test/1)
          end
        end
      end

      action :read_due do
        public? false
        argument :primary_key, :map, allow_nil?: false

        run fn input, _ ->
          NewYou.Commerce.PaystackDisputeReconciliation.read_due(
            input.arguments.primary_key["id"]
          )
        end
      end

      if Mix.env() in [:dev, :test] do
        action :deliver do
          public? false
          argument :primary_key, :map, allow_nil?: false

          run fn input, _ ->
            NewYou.Commerce.PaystackDisputeReconciliation.deliver(
              input.arguments.primary_key["id"]
            )
          end
        end
      end
    end
  end

  policies do
    if Mix.env() in [:dev, :test] do
      policy action([:read, :read_due]) do
        authorize_if AshOban.Checks.AshObanInteraction
      end

      if Mix.env() in [:dev, :test] do
        policy action(:deliver) do
          authorize_if AshOban.Checks.AshObanInteraction
        end
      end
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :dispute_id, :string, allow_nil?: false, sensitive?: true
    attribute :integration, :atom, allow_nil?: false, default: :voelgoedwinkel
    attribute :environment, :atom, allow_nil?: false, default: :test
    attribute :provider_status, :string
    attribute :resolution, :string
    attribute :due_at, :string
    attribute :refund_amount_minor, :integer
    attribute :dispute_currency, :string
    attribute :last_receipt_id, :uuid, sensitive?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :unresolved,
      constraints: [one_of: [:unresolved, :conflict, :contested, :restored, :lost]]

    attribute :qualified_effect, :atom,
      allow_nil?: false,
      default: :none,
      constraints: [one_of: [:none, :suspend, :restore, :end]]

    attribute :reconcile_version, :integer, allow_nil?: false, default: 0
    attribute :effect_version, :integer, allow_nil?: false, default: 0
    attribute :acknowledged_version, :integer, allow_nil?: false, default: 0
    attribute :read_round, :integer, allow_nil?: false, default: 0
    attribute :read_after, :utc_datetime_usec
    attribute :read_token, :uuid, sensitive?: true
    attribute :read_tokens, {:array, :uuid}, allow_nil?: false, default: [], sensitive?: true
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :payment, NewYou.Commerce.VerifiedPayment,
      allow_nil?: false,
      attribute_writable?: true

    belongs_to :last_receipt, NewYou.Commerce.PaystackDisputeReceipt,
      allow_nil?: true,
      attribute_writable?: true
  end

  identities do
    identity :provider_dispute, [:integration, :environment, :dispute_id]
  end

  if Mix.env() in [:dev, :test] do
    require Ash.Query

    alias NewYou.Commerce.{
      HostedPaymentReceipt,
      PaystackDisputeReceipt,
      Purchase,
      VerifiedPayment
    }

    defp bind_known(changeset, _) do
      payment_id = Ash.Changeset.get_argument(changeset, :payment_id)
      dispute_id = Ash.Changeset.get_argument(changeset, :dispute_id)

      with true <- is_binary(dispute_id) and Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, dispute_id),
           {:ok, %VerifiedPayment{provider_receipt_id: receipt_id}} when not is_nil(receipt_id) <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok,
            %{
              provider: :paystack,
              integration: :voelgoedwinkel,
              environment: :test,
              state: :qualified,
              outcome: :succeeded
            }} <-
             Ash.get(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false) do
        changeset
        |> Ash.Changeset.force_change_attribute(:payment_id, payment_id)
        |> Ash.Changeset.force_change_attribute(:dispute_id, dispute_id)
        |> Ash.Changeset.force_change_attribute(:read_after, DateTime.utc_now())
      else
        _ -> Ash.Changeset.add_error(changeset, field: :payment_id, message: "is unavailable")
      end
    end

    defp bind_receipt(changeset, _) do
      case Ash.get(PaystackDisputeReceipt, Ash.Changeset.get_argument(changeset, :receipt_id),
             authorize?: false
           ) do
        {:ok, %PaystackDisputeReceipt{source: :webhook} = receipt} ->
          changeset
          |> Ash.Changeset.force_change_attribute(:payment_id, receipt.payment_id)
          |> Ash.Changeset.force_change_attribute(:dispute_id, receipt.dispute_id)
          |> Ash.Changeset.force_change_attribute(:read_after, DateTime.utc_now())

        _ ->
          Ash.Changeset.add_error(changeset, field: :receipt_id, message: "is unavailable")
      end
    end

    defp locked(changeset) do
      id = changeset.data.id

      if Ash.DataLayer.in_transaction?(__MODULE__) do
        __MODULE__
        |> Ash.Query.filter(id == ^id)
        |> Ash.Query.lock(:for_update)
        |> Ash.read_one(authorize?: false)
      else
        {:error, :transaction_required}
      end
    end

    defp flag_superseded_read(changeset) do
      receipt_id = Ash.Changeset.get_argument(changeset, :receipt_id)

      case locked(changeset) do
        {:ok, %__MODULE__{} = current} ->
          case Ash.get(PaystackDisputeReceipt, receipt_id, authorize?: false) do
            {:ok, %PaystackDisputeReceipt{} = receipt}
            when receipt.payment_id == current.payment_id and
                   receipt.dispute_id == current.dispute_id ->
              changeset
              |> maybe_schedule_superseded_read(current)
              |> maybe_advance_superseded_effect(current, receipt)

            _ ->
              Ash.Changeset.add_error(changeset, field: :receipt_id, message: "is unavailable")
          end

        _ ->
          Ash.Changeset.add_error(changeset, field: :id, message: "is unavailable")
      end
    end

    defp maybe_schedule_superseded_read(changeset, %{
           read_token: nil,
           read_after: nil,
           read_round: round
         })
         when round < 6,
         do: Ash.Changeset.force_change_attribute(changeset, :read_after, DateTime.utc_now())

    defp maybe_schedule_superseded_read(changeset, _), do: changeset

    defp maybe_advance_superseded_effect(changeset, current, receipt) do
      conflict? =
        Enum.any?(
          [:provider_status, :resolution, :refund_amount_minor, :dispute_currency],
          fn field ->
            value = Map.get(receipt, field)
            value == "unknown" or Map.get(current, field) != value
          end
        )

      if current.state in [:restored, :lost] and conflict? do
        Ash.Changeset.force_change_attribute(
          changeset,
          :effect_version,
          current.effect_version + 1
        )
      else
        changeset
      end
    end

    defp flag_terminal_disagreement(changeset) do
      case locked(changeset) do
        {:ok, %__MODULE__{state: state, read_round: round, read_after: due}}
        when state in [:restored, :lost] ->
          changeset
          |> Ash.Changeset.force_change_attribute(:read_token, nil)
          |> Ash.Changeset.force_change_attribute(
            :effect_version,
            changeset.data.effect_version + 1
          )
          |> Ash.Changeset.force_change_attribute(
            :read_after,
            if(round < 6, do: due || DateTime.utc_now())
          )

        _ ->
          Ash.Changeset.add_error(changeset, field: :id, message: "is unavailable")
      end
    end

    defp reserve_read(changeset) do
      now = DateTime.utc_now()

      with {:ok, %__MODULE__{read_after: %DateTime{} = due, read_round: round} = current}
           when round < 6 <-
             locked(changeset),
           true <- DateTime.compare(due, now) != :gt do
        next_round = round + 1
        next_due = if next_round < 6, do: DateTime.add(now, 90 * Integer.pow(2, next_round - 1))

        token = Ash.UUID.generate()

        changeset
        |> Ash.Changeset.force_change_attribute(:read_token, token)
        |> Ash.Changeset.force_change_attribute(:read_tokens, current.read_tokens ++ [token])
        |> Ash.Changeset.force_change_attribute(:read_round, next_round)
        |> Ash.Changeset.force_change_attribute(:read_after, next_due)
      else
        _ -> Ash.Changeset.add_error(changeset, field: :read_after, message: "is not due")
      end
    end

    defp apply_receipt(changeset) do
      with {:ok, %__MODULE__{} = current} <- locked(changeset),
           {:ok, %PaystackDisputeReceipt{} = receipt} <-
             Ash.get(PaystackDisputeReceipt, Ash.Changeset.get_argument(changeset, :receipt_id),
               authorize?: false
             ),
           true <-
             receipt.payment_id == current.payment_id and receipt.dispute_id == current.dispute_id and
               receipt.integration == current.integration and
               receipt.environment == current.environment,
           true <-
             receipt.source == :webhook or
               (receipt.source == :read and receipt.read_token in current.read_tokens) do
        if receipt.applied_version do
          Ash.Changeset.add_error(changeset, field: :receipt_id, message: "was already applied")
        else
          apply_observation(changeset, current, receipt)
        end
      else
        _ -> Ash.Changeset.add_error(changeset, field: :receipt_id, message: "is unavailable")
      end
    end

    defp apply_observation(changeset, %{last_receipt_id: id}, %{id: id}), do: changeset

    defp apply_observation(changeset, current, receipt) do
      same_financial_observation? = same_financial_observation?(current, receipt)
      authoritative_read? = receipt.source == :read and receipt.read_token == current.read_token
      terminal_conflict? = current.state in [:restored, :lost] and not same_financial_observation?

      state =
        observation_state(
          current,
          receipt,
          same_financial_observation?,
          authoritative_read?,
          terminal_conflict?
        )

      qualified_effect = observation_effect(current, state, terminal_conflict?)

      attrs = %{
        last_receipt_id: receipt.id,
        reconcile_version: current.reconcile_version + 1,
        state: state,
        read_token:
          observation_read_token(
            current,
            state,
            authoritative_read?,
            terminal_conflict?,
            same_financial_observation?
          ),
        read_after:
          observation_read_after(current, state, authoritative_read?, terminal_conflict?),
        qualified_effect: qualified_effect
      }

      attrs = observation_evidence(attrs, receipt, state, terminal_conflict?, authoritative_read?)

      effect =
        if qualified_effect != current.qualified_effect,
          do: current.effect_version + 1,
          else: current.effect_version

      changeset
      |> Ash.Changeset.force_change_attributes(Map.put(attrs, :effect_version, effect))
    end

    defp observation_read_token(current, state, authoritative?, terminal_conflict?, same?) do
      if authoritative? or state == :conflict or terminal_conflict? or not same?,
        do: nil,
        else: current.read_token
    end

    defp observation_read_after(current, state, authoritative?, terminal_conflict?) do
      cond do
        terminal_conflict? and current.read_round < 6 -> DateTime.utc_now()
        state in [:restored, :lost] and authoritative? -> nil
        state == :conflict and current.read_round < 6 -> DateTime.utc_now()
        true -> current.read_after
      end
    end

    defp same_financial_observation?(current, receipt) do
      current.provider_status != "unknown" and receipt.provider_status != "unknown" and
        current.resolution != "unknown" and receipt.resolution != "unknown" and
        current.provider_status == receipt.provider_status and
        current.resolution == receipt.resolution and
        current.refund_amount_minor == receipt.refund_amount_minor and
        current.dispute_currency == receipt.dispute_currency
    end

    defp observation_state(current, receipt, same?, authoritative?, terminal_conflict?) do
      cond do
        terminal_conflict? -> :conflict
        current.state in [:restored, :lost] -> current.state
        authoritative? -> classify_observation(receipt)
        current.state == :conflict -> :conflict
        is_nil(current.provider_status) -> classify_observation(receipt)
        same? -> current.state
        true -> :conflict
      end
    end

    defp classify_observation(receipt) do
      classify(
        receipt.provider_status,
        receipt.resolution,
        receipt.refund_amount_minor,
        receipt.transaction_amount_minor,
        receipt.dispute_currency,
        receipt.transaction_currency
      )
    end

    defp observation_effect(current, state, terminal_conflict?) do
      cond do
        terminal_conflict? and current.qualified_effect == :restore -> :suspend
        current.qualified_effect in [:end, :restore] -> current.qualified_effect
        state == :contested -> :suspend
        true -> current.qualified_effect
      end
    end

    defp observation_evidence(attrs, receipt, state, terminal_conflict?, authoritative?) do
      if (state == :conflict or terminal_conflict?) and not authoritative? do
        attrs
      else
        Map.merge(attrs, %{
          provider_status: receipt.provider_status,
          resolution: receipt.resolution,
          due_at: receipt.due_at,
          refund_amount_minor: receipt.refund_amount_minor,
          dispute_currency: receipt.dispute_currency
        })
      end
    end

    @doc false
    def classify(status, resolution), do: classify(status, resolution, nil, nil, nil, nil)

    def classify(status, nil, refund, transaction, dispute_currency, transaction_currency)
        when status in ["awaiting-merchant-feedback", "awaiting-bank-feedback", "pending"] do
      amount_matches? = is_integer(refund) and refund == transaction
      currency_matches? = is_binary(dispute_currency) and dispute_currency == transaction_currency

      if amount_matches? and currency_matches?, do: :contested, else: :unresolved
    end

    def classify(_, _, _, _, _, _), do: :unresolved

    defp acknowledge(changeset) do
      version = Ash.Changeset.get_argument(changeset, :version)

      with {:ok, %__MODULE__{} = current} <- locked(changeset),
           true <- version == current.effect_version and version >= current.acknowledged_version do
        Ash.Changeset.force_change_attribute(changeset, :acknowledged_version, version)
      else
        _ -> Ash.Changeset.add_error(changeset, field: :version, message: "is stale")
      end
    end

    if Mix.env() == :test do
      defp expire_read_backoff_for_test(changeset) do
        case locked(changeset) do
          {:ok, %__MODULE__{read_round: round, read_after: %DateTime{}}} when round > 0 ->
            Ash.Changeset.force_change_attribute(
              changeset,
              :read_after,
              DateTime.add(DateTime.utc_now(), -1)
            )

          _ ->
            Ash.Changeset.add_error(changeset, field: :read_after, message: "is unavailable")
        end
      end

      defp qualify_test_outcome(changeset) do
        outcome = Ash.Changeset.get_argument(changeset, :outcome)
        evidence_receipt_id = Ash.Changeset.get_argument(changeset, :evidence_receipt_id)
        component_scope = Ash.Changeset.get_argument(changeset, :component_scope)
        terminal_evidence = Ash.Changeset.get_argument(changeset, :terminal_evidence)

        with {:ok, %__MODULE__{state: state} = current}
             when state in [:unresolved, :conflict, :contested, :restored, :lost] <-
               locked(changeset),
             true <- outcome in [:restored, :lost],
             true <- state in [:unresolved, :conflict, :contested] or state == outcome,
             :ok <-
               validate_test_terminal_evidence(
                 current,
                 evidence_receipt_id,
                 component_scope,
                 outcome,
                 terminal_evidence
               ),
             :ok <- quarantine_pending_test_evidence(current) do
          effect = if outcome == :lost, do: :end, else: :restore

          changeset
          |> Ash.Changeset.force_change_attribute(:state, outcome)
          |> Ash.Changeset.force_change_attribute(:qualified_effect, effect)
          |> Ash.Changeset.force_change_attribute(:effect_version, current.effect_version + 1)
          |> Ash.Changeset.force_change_attribute(
            :reconcile_version,
            current.reconcile_version + 1
          )
          |> Ash.Changeset.force_change_attribute(:read_after, nil)
          |> Ash.Changeset.force_change_attribute(:read_token, nil)
        else
          _ -> Ash.Changeset.add_error(changeset, field: :outcome, message: "is unavailable")
        end
      end

      defp validate_test_terminal_evidence(
             current,
             receipt_id,
             :payment,
             outcome,
             %{fields: proof_fields, signature: proof_signature}
           )
           when is_map(proof_fields) and is_binary(proof_signature) do
        proof = %NewYou.Proof.PlanPaymentObservation{
          fields: proof_fields,
          signature: proof_signature
        }

        with {:ok,
              %PaystackDisputeReceipt{
                payment_id: payment_id,
                dispute_id: dispute_id,
                transaction_id: transaction_id,
                transaction_amount_minor: amount,
                transaction_currency: currency,
                refund_amount_minor: amount,
                dispute_currency: currency,
                integration: :voelgoedwinkel,
                environment: :test,
                provider_domain: "test",
                source: source,
                provider_status: provider_status,
                resolution: resolution,
                state: :qualified
              }}
             when source in [:webhook, :read] <-
               Ash.get(PaystackDisputeReceipt, receipt_id, authorize?: false),
             true <-
               provider_status == "resolved" and not is_nil(resolution) and
                 resolution != "unknown",
             true <- payment_id == current.payment_id and dispute_id == current.dispute_id,
             {:ok, verified_fields} <- NewYou.Proof.PlanPaymentObservation.verify(proof),
             true <-
               verified_fields ==
                 test_terminal_evidence_fields(
                   current,
                   receipt_id,
                   source,
                   provider_status,
                   resolution,
                   outcome,
                   :payment
                 ),
             true <- amount > 0,
             {:ok, %VerifiedPayment{provider_transaction_id: ^transaction_id} = payment} <-
               Ash.get(VerifiedPayment, payment_id, authorize?: false),
             {:ok,
              %HostedPaymentReceipt{
                provider: :paystack,
                integration: :voelgoedwinkel,
                environment: :test,
                transaction_id: ^transaction_id,
                amount_minor: ^amount,
                currency: ^currency,
                outcome: :succeeded
              }} <- Ash.get(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false) do
          :ok
        else
          _ -> {:error, :dispute_unavailable}
        end
      end

      defp validate_test_terminal_evidence(_, _, _, _, _), do: {:error, :dispute_unavailable}

      defp test_terminal_evidence_fields(
             current,
             receipt_id,
             source,
             provider_status,
             resolution,
             outcome,
             component_scope
           ) do
        %{
          scope: :paystack_dispute_terminal_qualification,
          qualification: :controlled_terminal_fixture,
          outcome: outcome,
          payment_id: current.payment_id,
          dispute_id: current.dispute_id,
          receipt_id: receipt_id,
          source: source,
          provider_status: provider_status,
          resolution: resolution,
          component_scope: component_scope,
          effect_version: current.effect_version,
          reconcile_version: current.reconcile_version
        }
      end

      defp quarantine_pending_test_evidence(current) do
        with {:ok, receipts} <-
               PaystackDisputeReceipt
               |> Ash.Query.filter(
                 payment_id == ^current.payment_id and dispute_id == ^current.dispute_id and
                   state == :pending
               )
               |> Ash.read(authorize?: false) do
          Enum.reduce_while(receipts, :ok, &quarantine_test_receipt/2)
        end
      end

      defp quarantine_test_receipt(receipt, :ok) do
        case Ash.update(receipt, %{}, action: :quarantine_pending, authorize?: false) do
          {:ok, _} -> {:cont, :ok}
          _ -> {:halt, {:error, :dispute_unavailable}}
        end
      end
    end

    defp refresh_effect(changeset) do
      case locked(changeset) do
        {:ok, %__MODULE__{} = current} ->
          Ash.Changeset.force_change_attribute(
            changeset,
            :effect_version,
            current.effect_version + 1
          )

        _ ->
          Ash.Changeset.add_error(changeset, field: :id, message: "is unavailable")
      end
    end

    @doc false
    def locked_effect(id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %__MODULE__{payment_id: payment_id}} <-
             Ash.get(__MODULE__, id, authorize?: false),
           {:ok, %VerifiedPayment{purchase_id: purchase_id}} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, %Purchase{recipient_id: recipient_id}} <- lock_purchase(purchase_id),
           {:ok, %__MODULE__{} = current} <-
             __MODULE__
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- current.effect_version > current.acknowledged_version,
           {:ok, effect} <- right_effect_locked(payment_id) do
        {:ok, %{payment_id: payment_id, purchase_id: purchase_id, recipient_id: recipient_id},
         effect, current.effect_version}
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    @doc false
    def right_effect_locked(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, payment} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false, error?: false) do
        case payment do
          nil ->
            {:ok, :available}

          %VerifiedPayment{purchase_id: purchase_id} ->
            paystack_effect_for_payment(payment_id, purchase_id)
        end
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    defp paystack_effect_for_payment(payment_id, purchase_id) do
      with {:ok, %Purchase{}} <- lock_purchase(purchase_id),
           {:ok, effect, pending?} <- observed_effect(payment_id) do
        if effect == :restore and pending?, do: {:ok, :suspend}, else: {:ok, effect}
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    @doc false
    def visibility_effect(payment_id) do
      with {:ok, effect, pending?} <- observed_effect(payment_id) do
        if effect == :restore and pending?, do: {:ok, :suspend}, else: {:ok, effect}
      end
    end

    @doc false
    def restored_lineage?(payment_id) do
      __MODULE__
      |> Ash.Query.filter(payment_id == ^payment_id and qualified_effect == :restore)
      |> Ash.exists(authorize?: false)
    end

    defp observed_effect(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, cases} <-
             __MODULE__
             |> Ash.Query.filter(payment_id == ^payment_id)
             |> Ash.Query.select([:qualified_effect])
             |> Ash.unpaginated_read(authorize?: false) do
        observed_case_effect(payment_id, cases)
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    # Receipts and their case are committed together, so a payment without a
    # case has no dispute evidence or dispute-specific correction to inspect.
    defp observed_case_effect(_payment_id, []), do: {:ok, :available, false}

    defp observed_case_effect(payment_id, cases) do
      with {:ok, correction_in_progress?} <-
             NewYou.Commerce.PaystackDisputeFence.correction_in_progress_locked?(payment_id),
           {:ok, pending?} <-
             PaystackDisputeReceipt
             |> Ash.Query.filter(payment_id == ^payment_id and state == :pending)
             |> Ash.exists(authorize?: false) do
        {:ok, right_effect(cases, correction_in_progress?, pending?), pending?}
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    defp right_effect(cases, correction_in_progress?, pending?) do
      cond do
        Enum.any?(cases, &(&1.qualified_effect == :end)) -> :end
        Enum.any?(cases, &(&1.qualified_effect == :suspend)) -> :suspend
        pending? and Enum.any?(cases, &(&1.qualified_effect == :restore)) -> :suspend
        Enum.any?(cases, &(&1.qualified_effect == :none)) -> :withhold
        correction_in_progress? -> :withhold
        Enum.any?(cases, &(&1.qualified_effect == :restore)) -> :restore
        true -> :withhold
      end
    end

    @doc false
    def refresh_effect_locked(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, cases} <-
             __MODULE__
             |> Ash.Query.filter(payment_id == ^payment_id)
             |> Ash.unpaginated_read(authorize?: false) do
        Enum.reduce_while(cases, :ok, &refresh_case_effect/2)
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    defp refresh_case_effect(current, :ok) do
      case Ash.update(current, %{}, action: :refresh_effect, authorize?: false) do
        {:ok, _} -> {:cont, :ok}
        _ -> {:halt, {:error, :dispute_unavailable}}
      end
    end

    defp lock_purchase(id) do
      Purchase
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end
  end
end
