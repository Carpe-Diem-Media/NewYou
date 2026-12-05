if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackRefundSource do
    @moduledoc false

    alias NewYou.Commerce.{
      HostedDispatch,
      HostedPaymentReceipt,
      OfferAdmission,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.Identity

    require Ash.Query

    @unavailable {:error, :refund_source_unavailable}

    # Resolve admission inputs under the Purchase lock. An exact source and
    # authenticated payer do not establish that a correction is owed.
    def locked(credentials, payment_id, component)
        when component in [:plan, :assessment, :excess] do
      with {:ok, %{payer_id: payer_id} = source, purchase} <- bound_locked(payment_id, component),
           {:ok, %{account_id: ^payer_id}} <- Identity.authorize_canonical_session(credentials),
           :ok <- current_privacy(purchase) do
        {:ok, source}
      else
        _ -> @unavailable
      end
    end

    def locked(_, _, _), do: @unavailable

    def bound_locked(payment_id, :excess),
      do: NewYou.Commerce.PaystackExcess.source_locked(payment_id)

    def bound_locked(payment_id, component) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, payment_id} <- Ecto.UUID.cast(payment_id),
           {:ok,
            %VerifiedPayment{
              collection_kind: :primary,
              provider_receipt_id: receipt_id,
              provider_transaction_id: transaction_id,
              purchase_id: purchase_id
            }}
           when not is_nil(receipt_id) and is_binary(transaction_id) <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, %Purchase{currency: "ZAR"} = purchase} <- lock_purchase(purchase_id),
           %{terms: terms} = snapshot <- accepted_snapshot(purchase),
           {:ok, receipt} <- qualified_receipt(receipt_id, transaction_id, purchase),
           :ok <- bound_dispatch(purchase, receipt.reference, snapshot),
           amount when is_integer(amount) and amount > 0 <-
             OfferAdmission.accepted_component_minor(terms, component) do
        {:ok,
         %{
           purchase_id: purchase_id,
           quote_id: purchase.quote_id,
           payment_id: payment_id,
           payer_id: purchase.payer_id,
           recipient_id: purchase.recipient_id,
           transaction_id: transaction_id,
           allocation: component,
           amount_minor: amount,
           currency: "ZAR"
         }, purchase}
      else
        _ -> @unavailable
      end
    end

    defp lock_purchase(id) do
      Purchase
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    defp qualified_receipt(id, transaction_id, purchase) do
      with {:ok,
            %HostedPaymentReceipt{
              provider: :paystack,
              integration: :voelgoedwinkel,
              environment: :test,
              outcome: :succeeded,
              state: :qualified,
              transaction_id: ^transaction_id,
              currency: "ZAR",
              amount_minor: amount
            } = receipt}
           when amount == purchase.amount_minor <-
             Ash.get(HostedPaymentReceipt, id, authorize?: false),
           true <- bound_receipt_reference?(receipt) do
        {:ok, receipt}
      else
        _ -> @unavailable
      end
    end

    defp bound_receipt_reference?(%{
           source: :verify,
           requested_reference: reference,
           reference: reference
         })
         when is_binary(reference),
         do: true

    defp bound_receipt_reference?(%{
           source: :webhook,
           requested_reference: nil,
           reference: reference
         })
         when is_binary(reference),
         do: true

    defp bound_receipt_reference?(_), do: false

    defp bound_dispatch(purchase, reference, snapshot) do
      digest = HostedDispatch.source_digest(snapshot)

      case paystack_card_dispatch()
           |> Ash.Query.filter(
             attempt_id == ^purchase.attempt_id and reference == ^reference and
               source_digest == ^digest and not is_nil(claim_id)
           )
           |> Ash.exists(authorize?: false) do
        {:ok, true} -> :ok
        _ -> @unavailable
      end
    end

    defp paystack_card_dispatch do
      Ash.Query.filter(
        HostedDispatch,
        provider == :paystack and integration == :voelgoedwinkel and environment == :test and
          channel == :card
      )
    end

    if Mix.env() == :dev do
      defp accepted_snapshot(purchase), do: OfferAdmission.bound_reconciliation_snapshot(purchase)
      defp current_privacy(purchase), do: OfferAdmission.current_reconciliation_privacy(purchase)
    else
      defp accepted_snapshot(purchase), do: OfferAdmission.bound_snapshot(purchase)
      defp current_privacy(purchase), do: OfferAdmission.current_parties_privacy(purchase)
    end
  end
end
