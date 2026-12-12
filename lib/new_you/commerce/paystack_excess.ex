if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackExcess do
    @moduledoc false

    alias NewYou.Commerce.{
      FixtureRefund,
      FixtureDispute,
      HostedDispatch,
      HostedPaymentEvidence,
      HostedPaymentReceipt,
      OfferAdmission,
      PaystackExcessBinding,
      PaystackExcessVerifyClaim,
      PaystackRefundIntent,
      PaystackRefundReceipt,
      PaystackRefundUnresolvedObservation,
      PaystackRefundSource,
      Purchase,
      VerifiedPayment
    }

    require Ash.Query

    @unavailable {:error, :excess_unavailable}

    def new_reference, do: "excess-" <> Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

    # Only reserve a distinct reference for an existing, qualified primary.
    # This creates no checkout and grants no provider-operation authority.
    def validate_binding(changeset) do
      id = Ash.Changeset.get_attribute(changeset, :primary_payment_id)

      case primary_scope_locked(id) do
        {:ok, _, _} ->
          changeset

        _ ->
          Ash.Changeset.add_error(changeset,
            field: :primary_payment_id,
            message: "is unavailable"
          )
      end
    end

    def qualify_locked(id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %HostedPaymentReceipt{} = receipt} <-
             HostedPaymentReceipt
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false) do
        qualify_receipt(receipt, receipt.requested_reference || receipt.reference)
      else
        _ -> @unavailable
      end
    end

    defp qualify_receipt(%{state: state}, "excess-" <> _)
         when state in [:qualified, :quarantined, :unresolved],
         do: state

    defp qualify_receipt(%{state: :pending, outcome: outcome} = receipt, "excess-" <> _)
         when outcome in [:not_found, :timeout, :rate_limited, :unavailable, :api_error, :pending],
         do: classify(receipt, :unresolved, outcome)

    defp qualify_receipt(%{state: :pending} = receipt, "excess-" <> _) do
      case bound_receipt_locked(receipt) do
        {:ok, primary, purchase} -> settle_collection(receipt, primary, purchase)
        {:error, :source_mismatch} -> classify(receipt, :quarantined, :source_mismatch)
        _ -> @unavailable
      end
    end

    defp qualify_receipt(_, _), do: @unavailable

    def reserve_verify(binding_id, operation_id) do
      with {:ok, reference} <- verify_reference_locked(binding_id),
           {:ok, %PaystackExcessVerifyClaim{}} <-
             Ash.create(PaystackExcessVerifyClaim, %{id: operation_id, binding_id: binding_id},
               action: :claim,
               authorize?: false
             ) do
        {:ok, reference}
      else
        _ -> @unavailable
      end
    end

    def verify_reference_locked(binding_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %PaystackExcessBinding{initialize_operation_id: operation_id} = binding}
           when is_binary(operation_id) <-
             Ash.get(PaystackExcessBinding, binding_id, authorize?: false),
           {:ok, _, _} <- primary_scope_locked(binding.primary_payment_id) do
        {:ok, binding.reference}
      else
        _ -> @unavailable
      end
    end

    def initialize_source_locked(binding_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %PaystackExcessBinding{primary_payment_id: payment_id}} <-
             Ash.get(PaystackExcessBinding, binding_id, authorize?: false),
           {:ok, _, purchase} <- primary_scope_locked(payment_id),
           {:ok, %PaystackExcessBinding{} = binding} <-
             PaystackExcessBinding
             |> Ash.Query.filter(id == ^binding_id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false) do
        {:ok, binding, purchase}
      else
        _ -> @unavailable
      end
    end

    def secondary_observed?(reference) do
      HostedPaymentReceipt
      |> Ash.Query.filter(requested_reference == ^reference and outcome == :succeeded)
      |> Ash.exists(authorize?: false)
    end

    defp settle_collection(receipt, primary, purchase) do
      case known_collection(purchase.id, receipt.transaction_id) do
        {:ok, []} ->
          record_collection(receipt, purchase)

        {:ok,
         [
           %VerifiedPayment{
             purchase_id: id,
             collection_kind: :excess,
             provider_transaction_id: txn
           }
         ]}
        when id == primary.purchase_id and txn == receipt.transaction_id ->
          classify(receipt, :qualified, :replayed)

        {:ok, _} ->
          classify(receipt, :quarantined, :collection_identity_conflict)

        _ ->
          @unavailable
      end
    end

    defp known_collection(purchase_id, transaction_id) do
      VerifiedPayment
      |> Ash.Query.filter(
        provider_transaction_id == ^transaction_id or
          (purchase_id == ^purchase_id and collection_kind == :excess and
             not is_nil(provider_receipt_id))
      )
      |> Ash.Query.limit(2)
      |> Ash.read(authorize?: false)
    end

    defp record_collection(receipt, purchase) do
      with {:ok, payment} <-
             Ash.create(
               VerifiedPayment,
               %{
                 purchase_id: purchase.id,
                 provider_receipt_id: receipt.id,
                 provider_transaction_id: receipt.transaction_id
               },
               action: :record_paystack_excess,
               authorize?: false
             ),
           :qualified <- classify(receipt, :qualified, :excess_recorded),
           {:ok, %FixtureRefund{}} <-
             Ash.create(FixtureRefund, %{payment_id: payment.id},
               action: :establish_paystack_excess,
               authorize?: false
             ) do
        :qualified
      else
        _ -> @unavailable
      end
    end

    def owned_refund_locked(source) do
      fingerprint = HostedDispatch.source_digest({:verified_paystack_excess, source})

      case FixtureRefund
           |> Ash.Query.filter(payment_id == ^source.payment_id and allocation == :excess)
           |> Ash.read_one(authorize?: false) do
        {:ok,
         %FixtureRefund{purchase_id: id, fingerprint: ^fingerprint, dispatchable?: false} = refund}
        when id == source.purchase_id ->
          {:ok, refund, fingerprint}

        _ ->
          @unavailable
      end
    end

    def settle_locked(source, evidence_id) do
      with {:ok, refund, _} <- owned_refund_locked(source),
           {:ok, true} <- FixtureDispute.refund_clear_locked?(source.payment_id),
           {:ok, true} <-
             NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(source.payment_id) do
        settle_debt(refund, evidence_id)
      else
        {:ok, false} -> {:blocked, :competing_dispute}
        _ -> @unavailable
      end
    end

    defp settle_debt(%FixtureRefund{state: :processed}, _), do: :ok

    defp settle_debt(%FixtureRefund{state: :owed} = refund, evidence_id) do
      with {:ok, _} <-
             Ash.update(refund, %{evidence_id: evidence_id},
               action: :satisfy_paystack_excess,
               authorize?: false
             ) do
        :ok
      end
    end

    def bind_settlement(changeset) do
      evidence_id = Ash.Changeset.get_argument(changeset, :evidence_id)
      debt_id = changeset.data.id

      with {:ok, source, _} <- source_locked(changeset.data.payment_id),
           {:ok, :clear} <- reconciliation_locked(source),
           {:ok, %FixtureRefund{id: ^debt_id, reference: reference}, authority} <-
             owned_refund_locked(source),
           {:ok, true} <- FixtureDispute.refund_clear_locked?(source.payment_id),
           {:ok, true} <-
             NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(source.payment_id),
           {:ok, %PaystackRefundReceipt{status: :processed, source: :reconciliation} = evidence} <-
             Ash.get(PaystackRefundReceipt, evidence_id, authorize?: false),
           {:ok, %PaystackRefundIntent{} = intent} <-
             PaystackRefundIntent
             |> Ash.Query.filter(
               id == ^evidence.intent_id and reference == ^reference and
                 authority_digest == ^authority and not is_nil(claim_id)
             )
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- Map.take(intent, Map.keys(source)) == source,
           {:ok, false} <- contradictory_refund?(intent.id, evidence.provider_refund_id) do
        Ash.Changeset.force_change_attributes(changeset, %{
          state: :processed,
          processed_at: DateTime.utc_now(),
          paystack_processed_receipt_id: evidence.id
        })
      else
        _ -> Ash.Changeset.add_error(changeset, field: :evidence_id, message: "is unavailable")
      end
    end

    defp contradictory_refund?(intent_id, provider_id) do
      with {:ok, known?} <-
             PaystackRefundReceipt
             |> Ash.Query.filter(
               intent_id == ^intent_id and
                 (provider_refund_id != ^provider_id or status == :failed)
             )
             |> Ash.exists(authorize?: false),
           {:ok, unknown?} <-
             PaystackRefundUnresolvedObservation.conflicting_identity?(intent_id, provider_id) do
        {:ok, known? or unknown?}
      end
    end

    def bind_transport(changeset) do
      id = Ash.Changeset.get_attribute(changeset, :payment_id)

      with {:ok, source, _} <- source_locked(id),
           {:ok, %FixtureRefund{reference: reference}, authority} <- owned_refund_locked(source),
           {:ok, body} <-
             NewYou.Commerce.PaystackCheckout.refund_request_body(
               Map.put(source, :reference, reference)
             ) do
        attributes =
          Map.merge(source, %{
            reference: reference,
            authority_digest: authority,
            request_digest: :crypto.hash(:sha256, body)
          })

        Ash.Changeset.force_change_attributes(changeset, attributes)
      else
        _ ->
          Ash.Changeset.add_error(changeset,
            field: :payment_id,
            message: "has no retained refund obligation"
          )
      end
    end

    def bind_obligation(changeset) do
      payment_id = Ash.Changeset.get_attribute(changeset, :payment_id)

      case source_locked(payment_id) do
        {:ok, source, _purchase} ->
          attributes =
            source
            |> Map.drop([:recipient_id])
            |> Map.merge(%{
              reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
              fingerprint: HostedDispatch.source_digest({:verified_paystack_excess, source}),
              dispatchable?: false
            })

          Ash.Changeset.force_change_attributes(changeset, attributes)

        _ ->
          Ash.Changeset.add_error(changeset,
            field: :payment_id,
            message: "has no verified excess"
          )
      end
    end

    def source_locked(payment_id) do
      with {:ok, payment, receipt, _primary, purchase} <- source_evidence_locked(payment_id) do
        {:ok,
         %{
           purchase_id: purchase.id,
           quote_id: purchase.quote_id,
           payment_id: payment.id,
           payer_id: purchase.payer_id,
           recipient_id: purchase.recipient_id,
           transaction_id: receipt.transaction_id,
           amount_minor: receipt.amount_minor,
           currency: purchase.currency,
           allocation: :excess
         }, purchase}
      end
    end

    # Consult retained Verify evidence under the purchase lock. A valid
    # observation can have committed before its classification job starts.
    def reconciliation_locked(%{allocation: :excess, payment_id: payment_id}) do
      with {:ok, _, receipt, primary, _} <- source_evidence_locked(payment_id),
           {:ok, candidates} <-
             HostedPaymentReceipt
             |> Ash.Query.filter(
               provider: :paystack,
               integration: :voelgoedwinkel,
               environment: :test,
               source: :verify,
               outcome: :succeeded,
               reference: receipt.reference,
               requested_reference: receipt.reference,
               currency: receipt.currency,
               amount_minor: receipt.amount_minor
             )
             |> Ash.Query.filter(
               transaction_id not in ^[receipt.transaction_id, primary.provider_transaction_id] and
                 excess_verify_operation.binding.reference == ^receipt.reference and
                 not is_nil(excess_verify_operation.binding.initialize_operation_id)
             )
             |> Ash.Query.select([:transaction_id])
             |> Ash.read(authorize?: false) do
        if Enum.any?(candidates, &valid_transaction?(&1.transaction_id)),
          do: {:ok, :collection_identity_unresolved},
          else: {:ok, :clear}
      end
    end

    def reconciliation_locked(_source), do: {:ok, :clear}

    defp source_evidence_locked(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %VerifiedPayment{collection_kind: :excess} = payment} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok,
            %HostedPaymentReceipt{state: :qualified, classification: :excess_recorded} = receipt} <-
             Ash.get(HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false),
           {:ok, primary, purchase} <- bound_receipt_locked(receipt),
           true <-
             payment.purchase_id == purchase.id and
               payment.provider_transaction_id == receipt.transaction_id do
        {:ok, payment, receipt, primary, purchase}
      else
        _ -> @unavailable
      end
    end

    defp bound_receipt_locked(
           %HostedPaymentReceipt{
             reference: reference,
             source: :verify,
             requested_reference: reference,
             provider: :paystack,
             integration: :voelgoedwinkel,
             environment: :test,
             outcome: :succeeded,
             transaction_id: transaction,
             currency: "ZAR"
           } = receipt
         )
         when is_binary(transaction) do
      with {:ok, %PaystackExcessBinding{} = binding} <-
             PaystackExcessBinding
             |> Ash.Query.filter(reference == ^reference)
             |> Ash.read_one(authorize?: false),
           true <- is_binary(binding.initialize_operation_id),
           {:ok, %PaystackExcessVerifyClaim{binding_id: binding_id}} <-
             read_verify_claim(receipt.excess_verify_operation_id),
           true <- binding_id == binding.id,
           {:ok, primary, purchase} <- primary_scope_locked(binding.primary_payment_id),
           true <-
             valid_transaction?(transaction) and primary.provider_transaction_id != transaction and
               purchase.amount_minor == receipt.amount_minor do
        {:ok, primary, purchase}
      else
        {:error, _} = error -> error
        _ -> {:error, :source_mismatch}
      end
    end

    defp bound_receipt_locked(_), do: {:error, :source_mismatch}

    defp read_verify_claim(nil), do: {:ok, nil}

    defp read_verify_claim(id),
      do: Ash.get(PaystackExcessVerifyClaim, id, authorize?: false, error?: false)

    defp valid_transaction?(id), do: match?({:ok, ^id}, HostedPaymentEvidence.lossless_id(id))

    defp primary_scope_locked(id) do
      with {:ok, _, purchase} <- PaystackRefundSource.bound_locked(id, :plan),
           :ok <- current_privacy(purchase),
           {:ok, %VerifiedPayment{} = payment} <- Ash.get(VerifiedPayment, id, authorize?: false) do
        {:ok, payment, purchase}
      else
        _ -> @unavailable
      end
    end

    if Mix.env() == :dev do
      defp current_privacy(purchase), do: OfferAdmission.current_reconciliation_privacy(purchase)
    else
      defp current_privacy(purchase), do: OfferAdmission.current_parties_privacy(purchase)
    end

    defp classify(receipt, state, classification) do
      with {:ok, _} <-
             Ash.update(receipt, %{state: state, classification: classification},
               action: :classify,
               authorize?: false
             ) do
        state
      end
    end
  end
end
