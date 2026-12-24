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

  def with_paid_bundle(fun), do: paid_bundle(fun, fn -> publish!(:bundle) end)

  def with_paid_bundle(fun, recipient),
    do: paid_bundle(fun, fn -> publish!(:bundle) end, recipient)

  # The status endpoint admits only the exact approved S2 disclosure IDs, which
  # publish!/1 does not supply.
  def with_approved_paid_bundle(fun), do: paid_bundle(fun, &publish_approved_bundle/0)

  defp paid_bundle(fun, publish), do: paid_bundle(fun, publish, nil)

  defp paid_bundle(fun, publish, recipient) do
    payer = verified_party()
    recipient = recipient || verified_party()
    establish_clear_eligibility(recipient)
    transaction = large_provider_id()
    publish.()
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

  defp publish_approved_bundle do
    {:ok, offer} = draft_offer(:bundle)

    {:ok, published} =
      Commerce.OfferCatalogue.approve(
        approval(offer, %{
          disclosure_en_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "en"),
          disclosure_af_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "af")
        })
      )

    published
  end

  def with_checkout_bundle(locale, fun) do
    payer = verified_party()
    establish_clear_eligibility(payer)
    {:ok, offer} = draft_offer(:bundle)

    {:ok, _} =
      Commerce.OfferCatalogue.approve(
        approval(offer, %{
          disclosure_en_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "en"),
          disclosure_af_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "af")
        })
      )

    _ = Plug.CSRFProtection.get_csrf_token()
    csrf_state = Plug.CSRFProtection.dump_state()
    offers = checkout_request(payer, :get, "/checkout/#{locale}", %{}, csrf_state)
    assert offers.status == 200
    [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, offers.resp_body)
    [_, operation] = Regex.run(~r/name="operation" value="([^"]+)"/, offers.resp_body)
    NewYou.Proof.P805.track_operation(operation)

    review =
      checkout_request(
        payer,
        :post,
        "/checkout/#{locale}/review",
        %{
          "operation" => operation,
          "product" => "bundle",
          "_csrf_token" => csrf
        },
        csrf_state
      )

    assert review.status == 200
    separator = if locale == "af", do: ",", else: "."

    for amount <- ["200", "349", "549"],
        do: assert(review.resp_body =~ "ZAR #{amount}#{separator}00")

    [_, token] = Regex.run(~r/name="review" value="([^"]+)"/, review.resp_body)

    accepted_response =
      checkout_request(
        payer,
        :post,
        "/checkout/#{locale}/accept",
        %{
          "review" => token,
          "_csrf_token" => csrf
        },
        csrf_state
      )

    assert accepted_response.status == 302
    [path] = Plug.Conn.get_resp_header(accepted_response, "location")
    purchase_id = Path.basename(path)
    assert {:ok, accepted} = OfferAdmission.snapshot(payer.credentials, purchase_id)
    transaction = large_provider_id()

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
          HostedCheckoutReceiver.success(conn, fields)

        %{method: "GET", path_info: ["transaction", "verify", reference]} = conn, _ ->
          HostedCheckoutReceiver.json(conn, 200, %{
            status: true,
            data: %{
              reference: reference,
              id: transaction,
              amount: 54_900,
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
        previous = Application.fetch_env(:new_you, :s2_checkout_fixture_listener)
        Application.put_env(:new_you, :s2_checkout_fixture_listener, listener)

        try do
          launch =
            checkout_request(
              payer,
              :post,
              path <> "/handoff",
              %{"_csrf_token" => csrf},
              csrf_state
            )

          assert {303, headers, ""} = Plug.Test.sent_resp(launch)
          {"location", url} = List.keyfind(headers, "location", 0)
          assert URI.parse(url).host == "checkout.paystack.invalid"
          assert_receive {^tag, "POST", "/transaction/initialize", _, payload}
          assert payload["amount"] == 54_900
          refute_receive {^tag, "POST", "/transaction/initialize", _, _}, 0
          assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
          verify = "/transaction/verify/" <> payload["reference"]
          assert_receive {^tag, "GET", ^verify, _, _}

          assert [payment] =
                   VerifiedPayment
                   |> Ash.Query.filter(purchase_id == ^purchase_id)
                   |> Ash.read!(authorize?: false)

          assert {:ok, consequence} =
                   Commerce.AssessmentAdmissions.open_credit_consequence(purchase_id)

          assert :ok = Commerce.deliver_fixture_components(consequence)

          fun.(%{
            accepted: accepted,
            payment: payment,
            payer: payer,
            recipient: payer,
            consequence: consequence,
            tag: tag,
            path: path,
            locale: locale
          })
        after
          case previous do
            {:ok, value} -> Application.put_env(:new_you, :s2_checkout_fixture_listener, value)
            :error -> Application.delete_env(:new_you, :s2_checkout_fixture_listener)
          end
        end
      end
    )
  end

  defp checkout_request(party, method, path, params, csrf_state) do
    method
    |> Plug.Test.conn(path, params)
    |> Plug.Test.init_test_session(%{
      "_csrf_token" => csrf_state,
      identity_session_id: party.credentials.session_id,
      identity_token: party.credentials.token
    })
    |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
    |> NewYouWeb.Endpoint.call([])
  end

  def grant_unrelated_plan!(payer) do
    publish!(:plan)
    authority = parties(payer, payer)

    assert {:ok, accepted} =
             OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    transaction = large_provider_id()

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
      end,
      fn listener, _ ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)

        assert {:ok, [consequence]} =
                 Commerce.open_plan_payment_consequences(accepted.purchase_id)

        assert {:ok, %{id: right_id}} = Commerce.deliver_plan_payment_consequence(consequence)
        Ash.get!(NewYou.Entitlements.PlanRight, right_id, authorize?: false)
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
