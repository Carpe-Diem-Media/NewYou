if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackDisputeEvidence do
    @moduledoc false

    alias NewYou.Commerce.{
      HostedPaymentReceipt,
      PaystackDisputeCase,
      PaystackDisputeObservation,
      PaystackDisputeReceipt,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.Repo

    require Ash.Query

    @unavailable {:error, :dispute_unavailable}

    @doc false
    @spec receive_webhook(binary(), map()) :: :ok | {:error, :unsupported | :unavailable}
    def receive_webhook(raw, event) when is_binary(raw) and is_map(event) do
      with {:ok, observation} <- PaystackDisputeObservation.webhook(event) do
        commit_observation(raw, observation)
      end
    end

    def receive_webhook(_, _), do: {:error, :unsupported}

    defp commit_observation(raw, observation) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %PaystackDisputeReceipt{} = receipt} <-
             transact(fn -> persist_locked(raw, observation) end),
           :ok <- webhook_committed_checkpoint(),
           true <- independently_visible?(receipt.id) do
        :ok
      else
        {:ok, :unsupported} -> {:error, :unsupported}
        _ -> @unavailable
      end
    end

    if Mix.env() == :test do
      alias NewYou.Commerce.{PaystackDisputeException, PaystackResponse}

      @doc false
      def receive_authenticated(raw, integration) do
        with false <- Ash.DataLayer.in_transaction?(Purchase),
             {:ok, envelope} <- PaystackResponse.decode_unique(raw),
             {:ok, data} <- PaystackDisputeObservation.scoped_data(envelope, "test", integration) do
          receive_scoped(raw, data, PaystackDisputeObservation.webhook(envelope))
        else
          _ -> {:error, :unsupported}
        end
      end

      defp receive_scoped(raw, data, {:ok, observation}) do
        case commit_observation(raw, observation) do
          {:error, :unsupported} -> retain(raw, data, :unmatched)
          {:error, :dispute_unavailable} -> {:error, :unavailable}
          :ok -> :ok
        end
      end

      defp receive_scoped(raw, data, {:error, :unsupported}), do: retain(raw, data, :unexpected)

      defp retain(raw, data, reason) do
        attrs = %{
          digest: :crypto.hash(:sha256, raw),
          dispute_id: PaystackDisputeObservation.safe_id(data["id"]),
          due_at: PaystackDisputeObservation.safe_deadline(data["dueAt"]),
          reason: reason
        }

        with {:ok, exception} <-
               Repo.without_query_telemetry(fn ->
                 Ash.create(PaystackDisputeException, attrs, action: :retain, authorize?: false)
               end),
             :ok <- webhook_committed_checkpoint(),
             true <- independently_visible?(exception.id, PaystackDisputeException) do
          :ok
        else
          _ -> {:error, :unavailable}
        end
      end

      defp webhook_committed_checkpoint do
        :telemetry.execute([:new_you, :commerce, :paystack_dispute, :webhook_committed], %{}, %{})
      end
    else
      defp webhook_committed_checkpoint, do: :ok
    end

    @doc false
    @spec receive_read(binary(), binary(), binary(), map()) :: :ok | {:error, :unavailable}
    def receive_read(case_id, token, raw, %{"status" => true, "data" => data})
        when is_binary(case_id) and is_binary(token) and is_binary(raw) and is_map(data) do
      with {:ok, observation} <- PaystackDisputeObservation.api_read(data),
           {:ok, receipt_id} <-
             transact(fn -> persist_read_locked(case_id, token, raw, observation) end),
           true <- independently_visible?(receipt_id) do
        :ok
      else
        _ -> {:error, :unavailable}
      end
    end

    def receive_read(_, _, _, _), do: {:error, :unavailable}

    defp persist_locked(raw, observation) do
      with {:ok, %VerifiedPayment{} = payment} <- payment_for(observation.transaction_id),
           {:ok, %Purchase{} = purchase} <- lock_purchase(payment.purchase_id),
           {:ok, %HostedPaymentReceipt{} = source} <- source_receipt(payment),
           :ok <- source_matches(source, purchase, payment, observation),
           {:ok, false} <- bound_elsewhere?(payment.id, observation.dispute_id),
           {:ok, existing?} <- webhook_receipt_exists?(raw),
           {:ok, receipt} <- create_receipt(raw, observation, payment.id, :webhook, nil),
           {:ok, receipt} <- apply_webhook_once(receipt, existing?) do
        receipt
      else
        {:ok, true} -> :unsupported
        {:error, :unsupported} -> :unsupported
        _ -> @unavailable
      end
    end

    # Do not insert a payment-bound receipt for a conflicting provider identity.
    # The unique case bind below still arbitrates concurrent first deliveries.
    defp bound_elsewhere?(payment_id, dispute_id) do
      PaystackDisputeCase
      |> Ash.Query.filter(
        integration == :voelgoedwinkel and environment == :test and
          dispute_id == ^dispute_id and payment_id != ^payment_id
      )
      |> Ash.exists(authorize?: false)
    end

    defp webhook_receipt_exists?(raw) do
      digest = :crypto.hash(:sha256, raw)

      PaystackDisputeReceipt
      |> Ash.Query.filter(
        integration == :voelgoedwinkel and environment == :test and source == :webhook and
          digest == ^digest
      )
      |> Ash.exists(authorize?: false)
    end

    defp apply_webhook_once(receipt, true), do: {:ok, receipt}
    defp apply_webhook_once(receipt, false), do: apply_webhook_receipt(receipt)

    defp persist_read_locked(case_id, token, raw, observation) do
      with {:ok, %PaystackDisputeCase{} = initial_case} <-
             Ash.get(PaystackDisputeCase, case_id, authorize?: false),
           {:ok, %VerifiedPayment{} = payment} <-
             Ash.get(VerifiedPayment, initial_case.payment_id, authorize?: false),
           {:ok, %Purchase{} = purchase} <- lock_purchase(payment.purchase_id),
           {:ok, %PaystackDisputeCase{} = current_case} <-
             PaystackDisputeCase
             |> Ash.Query.filter(id == ^case_id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- token in current_case.read_tokens,
           true <- current_case.dispute_id == observation.dispute_id,
           {:ok, %HostedPaymentReceipt{} = source} <- source_receipt(payment),
           :ok <- source_matches(source, purchase, payment, observation),
           {:ok, existing?} <- read_receipt_exists?(token, raw),
           {:ok, receipt} <- create_receipt(raw, observation, payment.id, :read, token),
           :ok <- apply_current_read(current_case, receipt, token, not existing?) do
        receipt.id
      else
        _ -> {:error, :unavailable}
      end
    end

    defp apply_current_read(_current_case, %{applied_version: version}, _token, _new?)
         when is_integer(version), do: :ok

    defp apply_current_read(_current_case, %{state: :quarantined}, _token, _new?), do: :ok

    # A superseded read is retained as pending evidence. It cannot advance or
    # replace the current case, and the pending receipt keeps the refund fence.
    defp apply_current_read(%{read_token: current} = dispute, receipt, token, new?)
         when current != token do
      if new? do
        case Ash.update(dispute, %{receipt_id: receipt.id},
               action: :flag_superseded_read,
               authorize?: false
             ) do
          {:ok, _} -> refresh_pending_effect_locked(dispute.payment_id, receipt.id)
          _ -> @unavailable
        end
      else
        :ok
      end
    end

    defp apply_current_read(current_case, receipt, _token, _new?) do
      if terminal_disagreement?(current_case, receipt) do
        record_terminal_disagreement(current_case)
      else
        apply_authoritative_read(current_case, receipt)
      end
    end

    defp read_receipt_exists?(token, raw) do
      digest = :crypto.hash(:sha256, raw)

      PaystackDisputeReceipt
      |> Ash.Query.filter(
        integration == :voelgoedwinkel and environment == :test and source == :read and
          read_token == ^token and digest == ^digest
      )
      |> Ash.exists(authorize?: false)
    end

    defp apply_authoritative_read(current_case, receipt) do
      with {:ok, %{reconcile_version: version}} <-
             Ash.update(current_case, %{receipt_id: receipt.id},
               action: :apply_receipt,
               authorize?: false
             ),
           {:ok, _} <- mark_applied(receipt, version),
           :ok <- quarantine_superseded_reads(current_case, receipt.id) do
        refresh_terminal_effect(current_case)
      end
    end

    defp refresh_terminal_effect(%{state: state, payment_id: payment_id})
         when state in [:restored, :lost],
         do: NewYou.Commerce.paystack_dispute_refresh_effect_locked(payment_id)

    defp refresh_terminal_effect(_), do: :ok

    defp quarantine_superseded_reads(dispute, current_id) do
      with {:ok, receipts} <-
             PaystackDisputeReceipt
             |> Ash.Query.filter(
               payment_id == ^dispute.payment_id and dispute_id == ^dispute.dispute_id and
                 state == :pending and id != ^current_id
             )
             |> Ash.read(authorize?: false) do
        Enum.reduce_while(receipts, :ok, &quarantine_one/2)
      end
    end

    defp quarantine_one(receipt, :ok) do
      case Ash.update(receipt, %{}, action: :quarantine_pending, authorize?: false) do
        {:ok, _} -> {:cont, :ok}
        _ -> {:halt, @unavailable}
      end
    end

    defp apply_webhook_receipt(%PaystackDisputeReceipt{applied_version: version} = receipt)
         when is_integer(version),
         do: {:ok, receipt}

    defp apply_webhook_receipt(%PaystackDisputeReceipt{state: :quarantined} = receipt),
      do: {:ok, receipt}

    defp apply_webhook_receipt(receipt) do
      with {:ok, dispute} <-
             Ash.create(PaystackDisputeCase, %{receipt_id: receipt.id},
               action: :bind,
               authorize?: false
             ),
           true <-
             dispute.payment_id == receipt.payment_id and
               dispute.dispute_id == receipt.dispute_id and
               dispute.integration == receipt.integration and
               dispute.environment == receipt.environment do
        apply_bound_webhook(dispute, receipt)
      else
        _ -> @unavailable
      end
    end

    defp apply_bound_webhook(dispute, receipt) do
      if terminal_disagreement?(dispute, receipt) do
        with :ok <- record_terminal_disagreement(dispute), do: {:ok, receipt}
      else
        apply_qualified_webhook(dispute, receipt)
      end
    end

    defp apply_qualified_webhook(dispute, receipt) do
      with {:ok, %{reconcile_version: version}} <-
             Ash.update(dispute, %{receipt_id: receipt.id},
               action: :apply_receipt,
               authorize?: false
             ),
           {:ok, _} <- mark_applied(receipt, version),
           :ok <- refresh_pending_effect_locked(dispute.payment_id, receipt.id) do
        {:ok, receipt}
      end
    end

    defp refresh_pending_effect_locked(payment_id, receipt_id) do
      with {:ok, true} <- PaystackDisputeCase.restored_lineage?(payment_id),
           {:ok, other_pending?} <-
             PaystackDisputeReceipt
             |> Ash.Query.filter(
               payment_id == ^payment_id and state == :pending and id != ^receipt_id
             )
             |> Ash.exists(authorize?: false) do
        if other_pending? do
          # A prior pending receipt already schedules the same payment-wide suspension.
          :ok
        else
          NewYou.Commerce.paystack_dispute_refresh_effect_locked(payment_id)
        end
      else
        {:ok, false} -> :ok
        _ -> @unavailable
      end
    end

    defp terminal_disagreement?(%{state: state}, %{source: :read})
         when state in [:restored, :lost],
         do: true

    defp terminal_disagreement?(%{state: state} = dispute, receipt)
         when state in [:restored, :lost] do
      Enum.any?(
        [:provider_status, :resolution, :refund_amount_minor, :dispute_currency],
        fn field ->
          value = Map.get(receipt, field)
          value == "unknown" or Map.get(dispute, field) != value
        end
      )
    end

    defp terminal_disagreement?(_, _), do: false

    defp record_terminal_disagreement(dispute) do
      case Ash.update(dispute, %{}, action: :flag_terminal_disagreement, authorize?: false) do
        {:ok, _} -> :ok
        _ -> @unavailable
      end
    end

    defp mark_applied(receipt, version) do
      Ash.update(receipt, %{applied_version: version},
        action: :mark_applied,
        authorize?: false
      )
    end

    defp payment_for(transaction_id) do
      VerifiedPayment
      |> Ash.Query.filter(
        provider_transaction_id == ^transaction_id and not is_nil(provider_receipt_id)
      )
      |> Ash.Query.limit(2)
      |> Ash.read(authorize?: false)
      |> case do
        {:ok, [%VerifiedPayment{} = payment]} -> {:ok, payment}
        {:ok, _} -> {:error, :unsupported}
        _ -> @unavailable
      end
    end

    defp lock_purchase(id) do
      Purchase
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    defp source_receipt(%VerifiedPayment{provider_receipt_id: id}) do
      case Ash.get(HostedPaymentReceipt, id, authorize?: false) do
        {:ok,
         %HostedPaymentReceipt{
           provider: :paystack,
           integration: :voelgoedwinkel,
           environment: :test,
           state: :qualified,
           outcome: :succeeded
         } = receipt} ->
          {:ok, receipt}

        _ ->
          {:error, :unsupported}
      end
    end

    defp transact(fun), do: Repo.without_query_telemetry(fn -> Ash.transact(Purchase, fun) end)

    defp source_matches(source, purchase, payment, observation) do
      with true <- payment.provider_transaction_id == observation.transaction_id,
           true <- payment.purchase_id == purchase.id,
           true <- source.transaction_id == observation.transaction_id,
           true <- source.reference == observation.reference,
           true <- source.amount_minor == observation.transaction_amount_minor,
           true <- source.currency == observation.transaction_currency,
           true <- purchase.currency == observation.transaction_currency do
        :ok
      else
        _ -> {:error, :unsupported}
      end
    end

    defp create_receipt(raw, observation, payment_id, source, read_token) do
      Ash.create(
        PaystackDisputeReceipt,
        Map.merge(Map.drop(observation, [:event]), %{
          payment_id: payment_id,
          digest: :crypto.hash(:sha256, raw),
          source: source,
          read_token: read_token,
          event: if(source == :webhook, do: observation.event, else: "api_read")
        }),
        action: :receive,
        authorize?: false
      )
    end

    defp independently_visible?(id, resource \\ PaystackDisputeReceipt) do
      match?(
        {:ok, %{id: ^id}},
        independently(fn ->
          Repo.without_query_telemetry(fn ->
            Ash.get(resource, id, authorize?: false, error?: false, timeout: 1_000)
          end)
        end)
      )
    end

    defp independently(fun) do
      if Mix.env() == :test do
        Task.async(fn -> Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fun) end)
        |> Task.await(2_000)
      else
        fun.()
      end
    rescue
      _ -> :error
    end
  end
end
