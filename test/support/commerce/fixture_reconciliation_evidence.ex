defmodule NewYou.Commerce.FixtureReconciliationEvidence do
  @moduledoc false

  alias NewYou.Commerce

  alias NewYou.Commerce.{
    FixtureDisputeEvidence,
    FixtureDisputes,
    FixtureDisputeReceipt,
    FixtureRefund,
    FixtureRefundEvidence,
    FixtureRefundReceipt,
    HostedDispatch,
    HostedPaymentEvidence,
    HostedPaymentReceipt,
    VerifiedPayment
  }

  require Ash.Query

  # Keep only fields already validated by the Commerce fixture parsers. In
  # particular, unrecognized data never becomes a persisted raw body.
  def normalize(:payment, data) do
    case HostedPaymentEvidence.normalize_discovery(data) do
      %{outcome: outcome, reference: _, currency: "ZAR"} = payload
      when outcome in [:succeeded, :pending, :failed, :abandoned, :unknown] ->
        {:ok, payload}

      _ ->
        :error
    end
  end

  def normalize(:refund, data) do
    case FixtureRefundEvidence.normalize_discovery(data) do
      %{outcome: :unqualified, provider_refund_id: _} = payload ->
        {:ok, %{payload | outcome: :unknown}}

      %{outcome: :unqualified} ->
        :error

      payload ->
        {:ok, payload}
    end
  end

  def normalize(:dispute, data), do: FixtureDisputeEvidence.normalize_discovery(data)

  def apply(:payment, observation) do
    attrs = evidence_attrs(observation)

    if attrs.outcome == :unknown do
      confirmed_payment(attrs)
    else
      apply_payment(attrs)
    end
  end

  def apply(:refund, observation) do
    attrs = evidence_attrs(observation)

    if attrs.outcome == :unknown do
      confirmed_refund(attrs)
    else
      apply_refund(attrs)
    end
  end

  def apply(:dispute, observation) do
    attrs = payload(observation)

    if attrs.outcome == :unknown do
      FixtureDisputeEvidence.confirm_discovery(attrs)
    else
      apply_dispute(observation.digest, attrs)
    end
  end

  defp apply_dispute(digest, attrs) do
    with {:ok, %FixtureDisputeReceipt{} = receipt} <-
           FixtureDisputeEvidence.record_discovery(digest, attrs),
         :ok <- Commerce.apply_fixture_dispute_receipt(receipt.id),
         {:ok, current} <- Ash.get(FixtureDisputeReceipt, receipt.id, authorize?: false) do
      dispute_disposition(current)
    end
  end

  defp apply_payment(attrs) do
    with {:ok, true} <- claimed_attempt?(attrs.reference),
         {:ok, receipt} <-
           Ash.create(HostedPaymentReceipt, attrs, action: :receive_evidence, authorize?: false),
         :ok <- Commerce.apply_hosted_payment_evidence(receipt.id),
         {:ok, current} <- Ash.get(HostedPaymentReceipt, receipt.id, authorize?: false) do
      payment_disposition(current)
    else
      {:ok, false} -> {:ok, :awaiting_source}
      error -> error
    end
  end

  defp apply_refund(attrs) do
    with {:ok, true} <- claimed_refund?(attrs.reference),
         {:ok, receipt} <-
           Ash.create(FixtureRefundReceipt, attrs, action: :receive, authorize?: false),
         :ok <- Commerce.apply_fixture_refund_receipt(receipt.id),
         {:ok, current} <- Ash.get(FixtureRefundReceipt, receipt.id, authorize?: false) do
      disposition(current.state, [:applied, :stale])
    else
      {:ok, false} -> {:ok, :awaiting_source}
      error -> error
    end
  end

  defp confirmed_refund(attrs) do
    with {:ok, confirmed?} <-
           FixtureRefund
           |> Ash.Query.filter(
             reference == ^attrs.reference and transaction_id == ^attrs.transaction_id and
               amount_minor == ^attrs.amount_minor and currency == ^attrs.currency and
               provider_refund_id == ^attrs.provider_refund_id and not is_nil(claim_id) and
               state == :processed
           )
           |> Ash.exists(authorize?: false) do
      disposition(confirmed?, [true])
    end
  end

  defp claimed_attempt?(reference) do
    HostedDispatch
    |> Ash.Query.filter(
      reference == ^reference and integration == :local_fixture and not is_nil(claim_id)
    )
    |> Ash.exists(authorize?: false)
  end

  defp claimed_refund?(reference) do
    FixtureRefund
    |> Ash.Query.filter(reference == ^reference and not is_nil(claim_id))
    |> Ash.exists(authorize?: false)
  end

  defp payment_disposition(%{state: :unresolved} = receipt), do: confirmed_payment(receipt)
  defp payment_disposition(receipt), do: disposition(receipt.state, [:qualified])

  defp confirmed_payment(receipt) do
    # Later qualifying evidence can settle the original observation without
    # mutating the historical receipt or changing the accepted attempt.
    with {:ok, %VerifiedPayment{} = payment} <-
           VerifiedPayment
           |> Ash.Query.filter(fixture_transaction_id == ^receipt.transaction_id)
           |> Ash.read_one(authorize?: false),
         {:ok, source} <-
           Ash.get(HostedPaymentReceipt, payment.fixture_receipt_id, authorize?: false) do
      if {source.reference, source.amount_minor, source.currency} ==
           {receipt.reference, receipt.amount_minor, receipt.currency} do
        {:ok, :resolved}
      else
        {:ok, :owner_unresolved}
      end
    else
      {:ok, nil} -> {:ok, :owner_unresolved}
      error -> error
    end
  end

  defp dispute_disposition(%{state: :conflict} = receipt) do
    case FixtureDisputes.read_identity(receipt.dispute_id) do
      {:ok, %{payment_id: payment, amount_minor: amount, conflict?: false, revision: revision}}
      when payment == receipt.payment_id and amount == receipt.amount_minor and
             revision > receipt.revision ->
        {:ok, :resolved}

      {:ok, _} ->
        {:ok, :owner_unresolved}

      error ->
        error
    end
  end

  defp dispute_disposition(receipt), do: disposition(receipt.state, [:applied, :stale])

  defp evidence_attrs(observation) do
    Map.merge(payload(observation), %{source: :discovery, digest: observation.digest})
  end

  # AshPostgres decodes JSON map keys to strings on read. Only normalize keys
  # previously admitted by the three strict fixture parsers.
  defp payload(%{payload: payload}) do
    attrs =
      Map.new(payload, fn {key, value} ->
        {if(is_binary(key), do: String.to_existing_atom(key), else: key), value}
      end)

    Map.update!(attrs, :outcome, fn
      outcome when is_atom(outcome) -> outcome
      outcome -> String.to_existing_atom(outcome)
    end)
  end

  defp disposition(state, resolved_states) do
    if state in resolved_states, do: {:ok, :resolved}, else: {:ok, :owner_unresolved}
  end
end
