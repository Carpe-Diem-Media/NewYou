defmodule NewYou.Commerce.FixtureDisputeCustody do
  @moduledoc """
  TEST-only positive custody provenance for one acknowledged initial contested
  payment observation. This reader never dispatches, restores, closes or
  grants exercise authority.
  """
  alias NewYou.Commerce.{
    FixtureCorrectionSource,
    FixtureDispute,
    FixtureRefund,
    HostedPaymentReceipt,
    OfferAdmission,
    PaystackDisputeCase,
    PaystackDisputeException,
    PaystackDisputeReceipt,
    PaystackRefundIntent,
    Purchase,
    SyntheticCorrection,
    VerifiedPayment
  }

  require Ash.Query
  @denied {:error, :dispute_unavailable}

  @doc "Read the unique actual initial acknowledged contested source under its Purchase lock."
  @spec acknowledged_assessment_locked(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :dispute_unavailable}
  def acknowledged_assessment_locked(purchase_id, payment_id, case_id, receipt_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, purchase} <- FixtureCorrectionSource.lock_purchase(purchase_id),
         {:ok, payment, collection} <- collection_source(purchase, payment_id),
         {:ok, case_row} <- unique_contested(payment_id, case_id, receipt_id),
         {:ok, receipt} <- unique_observation(payment_id, receipt_id),
         true <- exact_observation?(case_row, receipt, payment, collection),
         :ok <- uncontested_scope(purchase_id, payment_id, case_row.dispute_id),
         {:ok, :suspend} <- PaystackDisputeCase.right_effect_locked(payment_id) do
      {:ok,
       %{
         case_id: case_row.id,
         receipt_id: receipt.id,
         digest: receipt.digest,
         reconcile_version: case_row.reconcile_version,
         effect_version: case_row.effect_version
       }}
    else
      _ -> @denied
    end
  end

  defp collection_source(purchase, payment_id) do
    with {:ok, %{product: :assessment, amount_minor: amount, currency: currency} = terms} <-
           OfferAdmission.accepted_terms(purchase),
         true <- OfferAdmission.accepted_component_minor(terms, :assessment) == amount,
         {:ok,
          [
            %VerifiedPayment{
              id: ^payment_id,
              collection_kind: :primary,
              fixture_receipt_id: nil,
              provider_receipt_id: source_id,
              provider_transaction_id: transaction
            } = payment
          ]} <-
           VerifiedPayment
           |> Ash.Query.filter(purchase_id == ^purchase.id)
           |> Ash.Query.limit(2)
           |> Ash.read(authorize?: false),
         {:ok,
          %HostedPaymentReceipt{
            provider: :paystack,
            integration: :voelgoedwinkel,
            environment: :test,
            state: :qualified,
            classification: :applied,
            outcome: :succeeded,
            transaction_id: ^transaction,
            amount_minor: ^amount,
            currency: ^currency
          } = collection} <-
           Ash.get(HostedPaymentReceipt, source_id, authorize?: false),
         true <-
           is_binary(transaction) and is_binary(collection.reference) and
             collection.requested_reference == collection.reference do
      {:ok, payment, collection}
    else
      _ -> @denied
    end
  end

  defp unique_contested(payment_id, case_id, receipt_id) do
    case PaystackDisputeCase
         |> Ash.Query.filter(payment_id == ^payment_id)
         |> Ash.Query.limit(2)
         |> Ash.read(authorize?: false) do
      {:ok,
       [
         %PaystackDisputeCase{
           id: ^case_id,
           last_receipt_id: ^receipt_id,
           integration: :voelgoedwinkel,
           environment: :test,
           state: :contested,
           qualified_effect: :suspend,
           provider_status: "pending",
           resolution: nil,
           reconcile_version: 1,
           effect_version: 1,
           acknowledged_version: 1,
           read_round: 0,
           read_token: nil,
           read_tokens: []
         } = row
       ]} ->
        {:ok, row}

      _ ->
        @denied
    end
  end

  defp unique_observation(payment_id, receipt_id) do
    case PaystackDisputeReceipt
         |> Ash.Query.filter(payment_id == ^payment_id)
         |> Ash.Query.limit(2)
         |> Ash.read(authorize?: false) do
      {:ok,
       [
         %PaystackDisputeReceipt{
           id: ^receipt_id,
           integration: :voelgoedwinkel,
           environment: :test,
           provider_domain: "test",
           source: :webhook,
           event: "charge.dispute.create",
           provider_status: "pending",
           resolution: nil,
           state: :qualified,
           applied_version: 1,
           read_token: nil
         } = receipt
       ]} ->
        {:ok, receipt}

      _ ->
        @denied
    end
  end

  defp exact_observation?(case_row, receipt, payment, collection) do
    identity = {receipt.dispute_id, receipt.transaction_id, receipt.reference}

    expected_identity =
      {case_row.dispute_id, payment.provider_transaction_id, collection.reference}

    amounts =
      {receipt.transaction_amount_minor, receipt.refund_amount_minor,
       case_row.refund_amount_minor}

    currencies =
      {receipt.transaction_currency, receipt.dispute_currency, case_row.dispute_currency}

    identity == expected_identity and
      amounts == {collection.amount_minor, collection.amount_minor, collection.amount_minor} and
      currencies == {collection.currency, collection.currency, collection.currency} and
      is_binary(receipt.digest) and byte_size(receipt.digest) == 32
  end

  defp uncontested_scope(purchase_id, payment_id, dispute_id) do
    with {:ok, false} <-
           SyntheticCorrection
           |> Ash.Query.filter(source_id == ^purchase_id)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           FixtureRefund
           |> Ash.Query.filter(purchase_id == ^purchase_id)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           FixtureDispute
           |> Ash.Query.filter(payment_id == ^payment_id)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           PaystackRefundIntent
           |> Ash.Query.filter(payment_id == ^payment_id)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           PaystackDisputeException
           |> Ash.Query.filter(dispute_id == ^dispute_id)
           |> Ash.exists(authorize?: false) do
      :ok
    else
      _ -> @denied
    end
  end
end
