defmodule NewYou.Commerce.PaidFixtureBundle do
  @moduledoc false

  # A delivered, locally verified bundle case for browser composition proofs.
  # The owner matrix stays in HostedRefundTest; this only arranges one case.

  import ExUnit.Assertions
  import NewYou.Commerce.OfferFixtures

  alias NewYou.Commerce
  alias NewYou.Commerce.{HostedCheckout, HostedCheckoutReceiver, HostedPaymentEvidence}
  alias NewYou.Commerce.{OfferAdmission, VerifiedPayment}

  require Ash.Query

  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}

  def with_paid_bundle(fun) do
    payer = verified_party()
    recipient = verified_party()
    establish_clear_eligibility(recipient)
    transaction = large_provider_id()
    publish!(:bundle)
    authority = parties(payer, recipient)

    assert {:ok, accepted} =
             OfferAdmission.accept(authority, acceptance(quote!(authority, :bundle)))

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
          HostedCheckoutReceiver.success(conn, fields)

        %{method: "GET", path_info: ["transaction", "verify", ^reference]} = conn, _ ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: reference,
              id: transaction,
              amount: accepted.terms.amount_minor,
              currency: "ZAR",
              status: "success",
              provider: "paystack",
              integration: "local_fixture",
              environment: "test"
            }
          })

        conn, _ ->
          Plug.Conn.send_resp(conn, 409, "")
      end,
      fn listener, tag ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)

        assert [payment] =
                 VerifiedPayment
                 |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                 |> Ash.read!(authorize?: false)

        assert {:ok, consequence} =
                 Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

        assert :ok = Commerce.deliver_fixture_components(consequence)

        fun.(%{
          accepted: accepted,
          payment: payment,
          payer: payer,
          recipient: recipient,
          consequence: consequence,
          tag: tag
        })
      end
    )
  end

  @doc "Settle one applied component refund through the local receipt path."
  def settle!(paid, refund) do
    process!(paid, refund)
    assert :ok = Commerce.deliver_fixture_refund(refund.id)
    :ok
  end

  # Records the refund as processed without delivering its entitlement
  # consequence, leaving the refund unacknowledged.
  def process!(%{accepted: accepted, payment: payment}, refund) do
    assert {:ok, receipt} =
             Commerce.receive_fixture_commercial_settlement(
               proof(%{
                 scope: :s3_commercial_settlement,
                 refund_id: refund.id,
                 purchase_id: accepted.purchase_id,
                 payment_id: payment.id,
                 amount_minor: refund.amount_minor,
                 currency: refund.currency,
                 allocation: refund.allocation,
                 outcome: :processed
               })
             )

    assert :ok = Commerce.apply_fixture_refund_receipt(receipt)
    :ok
  end
end
