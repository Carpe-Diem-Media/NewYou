defmodule NewYou.Commerce.HostedPaymentEvidenceTest do
  use ExUnit.Case, async: false
  use AshOban.Test, repo: NewYou.Repo

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Entitlements, Repo}

  alias NewYou.Commerce.{
    HostedCheckout,
    HostedDispatch,
    HostedPaymentEvidence,
    HostedPaymentReceipt
  }

  alias NewYou.Commerce.{
    HostedCheckoutReceiver,
    OfferAdmission,
    PaymentConsequence,
    VerifiedPayment
  }

  alias NewYou.Commerce.Schedulers.VerifyFixtureReference, as: VerifyFixtureScheduler
  alias NewYou.Commerce.Workers.{ProcessFixtureReceipt, VerifyFixtureReference}
  alias NewYou.Proof.{CommerceRecovery, FreshMix, P805, P815Port}

  import Ecto.Query, only: [from: 2]
  import NewYou.Commerce.OfferFixtures

  require Ash.Query

  @path "/__test/commerce/fixture-webhook"
  @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
  @amount 47_500
  @transaction 18_446_744_073_709_551_614

  setup do
    key = :crypto.strong_rand_bytes(32)
    previous = Application.get_env(:new_you, :fixture_webhook_key)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:new_you, :fixture_webhook_key, previous),
        else: Application.delete_env(:new_you, :fixture_webhook_key)
    end)

    %{key: key}
  end

  test "Assessment-bearing checkout prepares only the original fixture attempt" do
    P805.with_fixture(fn ->
      for product <- [:assessment, :bundle] do
        payer = verified_party()
        recipient = verified_party()
        establish_clear_eligibility(recipient)
        publish!(product)
        authority = parties(payer, recipient)
        quote = quote!(authority, product, :af)
        assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

        assert {:ok, :accepted} =
                 Commerce.fixture_purchase_payment_status(payer.credentials, accepted.purchase_id)

        assert {:ok, %{status: :prepared, attempt_id: attempt_id} = prepared} =
                 HostedCheckout.prepare(payer.credentials, accepted, @scope)

        assert attempt_id == accepted.attempt_id

        assert {:ok, :prepared} =
                 Commerce.fixture_purchase_payment_status(payer.credentials, accepted.purchase_id)

        assert {:error, :purchase_unavailable} =
                 Commerce.fixture_purchase_payment_status(
                   recipient.credentials,
                   accepted.purchase_id
                 )

        assert {:ok, ^prepared} = HostedCheckout.prepare(payer.credentials, accepted, @scope)

        assert {:error, :checkout_unavailable} =
                 HostedCheckout.prepare(recipient.credentials, accepted, @scope)
      end
    end)
  end

  test "fixture status reports only qualified primary payment", %{key: key} do
    P805.with_fixture(fn ->
      payer = verified_party()
      publish_browser_offer!(:plan)
      authority = parties(payer, payer)
      quote = quote!(authority, :plan)
      assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

      assert {:ok, %{reference: reference}} =
               HostedCheckout.prepare(payer.credentials, accepted, @scope)

      verify_reads = :counters.new(1, [])

      HostedCheckoutReceiver.with_bound_receiver(
        fn
          %{method: "POST"} = conn, payload ->
            HostedCheckoutReceiver.success(conn, payload)

          %{method: "GET"} = conn, _ ->
            :counters.add(verify_reads, 1, 1)

            case :counters.get(verify_reads, 1) do
              round when round in [1, 3] ->
                verify_reply(conn, %{data(reference) | "status" => "failed", "amount" => 39_900})

              2 ->
                Plug.Conn.send_resp(conn, 429, "")

              4 ->
                verify_reply(
                  conn,
                  Map.merge(data(reference), %{
                    "status" => "failed",
                    "response_code" => "51",
                    "amount" => 39_900
                  })
                )
            end
        end,
        fn listener, observed ->
          assert {:ok, %{status: :retained}} =
                   HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

          send_webhook(key, data(reference))
          process_receipts(reference)

          assert {:ok, :unresolved} =
                   Commerce.fixture_purchase_payment_status(
                     payer.credentials,
                     accepted.purchase_id
                   )

          assert_status_copy(payer, accepted, ["commerce.payment.pending.do_not_pay_again"])

          for reason <- [
                "commerce.payment.reason.payment_failed",
                "commerce.checkout.status.degraded",
                "commerce.payment.reason.payment_failed"
              ] do
            make_due(accepted)
            assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
            assert_verify(observed, reference)

            assert_status_copy(payer, accepted, [
              reason,
              "commerce.payment.pending.do_not_pay_again"
            ])

            assert [] = payments(accepted)
          end

          assert Enum.count(evidence(reference), &(&1.source == :verify)) == 2

          make_due(accepted)
          verify_while_status_is_active(accepted, payer)

          assert {:ok, :insufficient_funds} =
                   Commerce.fixture_purchase_payment_status(
                     payer.credentials,
                     accepted.purchase_id
                   )

          assert_status_copy(payer, accepted, [
            "commerce.payment.reason.insufficient_funds",
            "commerce.payment.pending.do_not_pay_again"
          ])

          send_webhook(key, %{data(reference) | "amount" => 39_900})
          process_receipts(reference)

          assert {:ok, :verified_grant_pending} =
                   Commerce.fixture_purchase_payment_status(
                     payer.credentials,
                     accepted.purchase_id
                   )
        end
      )
    end)
  end

  test "interrupted and stale Verify workers cannot project a historical receipt" do
    for completion <- [:interrupted, :stale] do
      P805.with_fixture(fn ->
        payer = verified_party()
        publish_browser_offer!(:plan)
        authority = parties(payer, payer)

        assert {:ok, accepted} =
                 OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

        assert {:ok, %{reference: reference}} =
                 HostedCheckout.prepare(payer.credentials, accepted, @scope)

        reads = :counters.new(1, [])

        HostedCheckoutReceiver.with_bound_receiver(
          fn
            %{method: "POST"} = conn, payload ->
              HostedCheckoutReceiver.success(conn, payload)

            %{method: "GET"} = conn, _ ->
              :counters.add(reads, 1, 1)

              if :counters.get(reads, 1) == 1 do
                verify_reply(
                  conn,
                  Map.merge(data(reference), %{
                    "status" => "failed",
                    "response_code" => "51",
                    "amount" => 39_900
                  })
                )
              else
                Plug.Conn.send_resp(conn, 429, "")
              end
          end,
          fn listener, observed ->
            assert {:ok, %{status: :retained}} =
                     HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

            make_due(accepted)

            with_paused_verify(accepted, fn worker, checkpoint ->
              assert_verify(observed, reference)
              assert [%{id: receipt_id, state: :pending}] = evidence(reference)

              assert {:ok, :verifying} =
                       Commerce.fixture_purchase_payment_status(
                         payer.credentials,
                         accepted.purchase_id
                       )

              if completion == :interrupted,
                do: assert(Task.shutdown(worker, :brutal_kill) == nil)

              make_due(accepted)

              assert {:ok, :unresolved} =
                       Commerce.fixture_purchase_payment_status(
                         payer.credentials,
                         accepted.purchase_id
                       )

              assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
              assert_verify(observed, reference)

              if completion == :stale do
                send(worker.pid, {:apply_verify, checkpoint})
                assert {:ok, _, :ok} = Task.await(worker)
              else
                assert :ok = Commerce.apply_hosted_payment_evidence(receipt_id)
              end

              assert {:ok, :verification_unavailable} =
                       Commerce.fixture_purchase_payment_status(
                         payer.credentials,
                         accepted.purchase_id
                       )

              assert [] = payments(accepted)
            end)
          end
        )
      end)
    end
  end

  test "qualified fixture collections recover the exact accepted components", %{key: key} do
    P805.with_fixture(fn ->
      for product <- [:assessment, :plan, :bundle] do
        payer = verified_party()
        establish_clear_eligibility(payer)
        publish_browser_offer!(product)
        authority = parties(payer, payer)
        quote = quote!(authority, product)
        assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

        settle_fixture_purchase(payer, accepted, key)

        assert [payment] = payments(accepted)

        assert [consequence] =
                 PaymentConsequence
                 |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
                 |> Ash.read!(authorize?: false)

        assert {:ok, %{}} ==
                 Entitlements.fixture_purchase_rights(
                   payer.credentials,
                   accepted.purchase_id
                 )

        assert_would_schedule(consequence, :deliver_plan_payment)

        worker = fn ->
          NewYou.Commerce.DeliverPlanPayment.run(
            %{arguments: %{primary_key: %{id: consequence.id}}},
            [],
            %{}
          )
        end

        if product == :bundle do
          P805.with_rejected_insert(
            "entitlements_plan_rights",
            fn reached? ->
              assert {:error, _} = worker.()
              assert reached?.()

              assert {:ok, %{}} =
                       Entitlements.fixture_purchase_rights(
                         payer.credentials,
                         accepted.purchase_id
                       )

              assert %{fulfilled_at: nil} =
                       Ash.get!(PaymentConsequence, consequence.id, authorize?: false)
            end,
            2
          )
        end

        recoveries = [independent(worker), independent(worker)]

        assert [{:ok, backend_one, :ok}, {:ok, backend_two, :ok}] =
                 Enum.map(recoveries, &Task.await/1)

        assert backend_one != backend_two

        expected =
          Map.take(
            %{assessment: :available_unused, plan: :held_unconsumed},
            Map.keys(quote.components)
          )

        assert {:ok, ^expected} =
                 Entitlements.fixture_purchase_rights(payer.credentials, accepted.purchase_id)

        # A bundle status read also runs the WELL-277 payer refund-history read:
        # its locked qualification and committed disclosure evidence add 12, the
        # access reads that bracket it for settlement revalidation add 24, and the
        # post-observation snapshot re-read, which authenticates the session and
        # applies current party Privacy, adds 12 in place of the earlier 7-statement
        # session recheck.
        statement_budget = %{assessment: 55, plan: 56, bundle: 105}[product]

        for locale <- ["en", "af"] do
          {conn, statements} =
            count_status_statements(fn ->
              browser_status(payer.credentials, accepted.purchase_id, locale)
            end)

          assert statements in 1..statement_budget
          assert conn.status == 200
          assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]
          assert conn.resp_body =~ ~s(lang="#{locale}")

          {:ok, verified_copy} =
            NewYouWeb.CheckoutCopy.fetch("commerce.payment.reason.verified", locale)

          assert conn.resp_body =~ verified_copy
        end

        foreign = verified_party()

        assert {:error, :rights_unavailable} =
                 Entitlements.fixture_purchase_rights(foreign.credentials, accepted.purchase_id)

        assert browser_status(foreign.credentials, accepted.purchase_id, "en").status == 404

        rights =
          Entitlements.PlanRight
          |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
          |> Ash.read!(authorize?: false)

        assert Enum.sort(Enum.map(rights, & &1.component)) ==
                 Enum.sort(Map.keys(quote.components))

        assert Enum.all?(
                 rights,
                 &(&1.payment_id == payment.id and
                     &1.recipient_id == payer.account_id and &1.state == :held_unconsumed)
               )

        assert %DateTime{} =
                 Ash.get!(PaymentConsequence, consequence.id, authorize?: false).fulfilled_at
      end
    end)
  end

  test "deletion after hosted bundle payment prevents recipient access and late grants", %{
    key: key
  } do
    P805.with_fixture(fn ->
      payer = verified_party()
      recipient = verified_party()
      establish_clear_eligibility(recipient)
      publish!(:bundle)
      authority = parties(payer, recipient)
      quote = quote!(authority, :bundle)
      assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))
      settle_fixture_purchase(payer, accepted, key)
      assert [_] = payments(accepted)

      assert {:error, :rights_unavailable} =
               Entitlements.fixture_purchase_rights(payer.credentials, accepted.purchase_id)

      assert {:ok, id} =
               Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

      deletion = proof(%{scope: :completed_deletion, subject_id: recipient.account_id})
      assert :ok = NewYou.Privacy.SyntheticSuppression.suppress(deletion)
      assert {:error, :delivery_unavailable} = Commerce.deliver_fixture_components(id)

      assert {:error, :rights_unavailable} =
               Entitlements.fixture_purchase_rights(recipient.credentials, accepted.purchase_id)

      assert {:ok, false} =
               Ash.exists(
                 Ash.Query.filter(Entitlements.PlanRight, purchase_id == ^accepted.purchase_id),
                 authorize?: false
               )
    end)
  end

  test "bundle recovery racing a qualified component refund cannot resurrect the credit", %{
    key: key
  } do
    P805.with_fixture(fn ->
      payer = verified_party()
      establish_clear_eligibility(payer)
      publish!(:bundle)
      authority = parties(payer, payer)
      quote = quote!(authority, :bundle)
      assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

      settle_fixture_purchase(payer, accepted, key, fn ->
        assert [payment] = payments(accepted)

        assert {:ok, consequence} =
                 Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

        refund = reserve_assessment_refund(payer, accepted, payment)
        receipt = assessment_refund_receipt(refund, key)

        correction = independent(fn -> Commerce.apply_fixture_refund_receipt(receipt.id) end)
        grant = independent(fn -> Commerce.deliver_fixture_components(consequence) end)
        assert {:ok, correction_backend, :ok} = Task.await(correction)
        assert {:ok, grant_backend, :ok} = Task.await(grant)
        assert correction_backend != grant_backend
        assert :ok = Commerce.deliver_fixture_refund(refund.id)
        assert :ok = Commerce.deliver_fixture_components(consequence)

        assert {:ok, %{plan: :held_unconsumed} = rights} =
                 Entitlements.fixture_purchase_rights(payer.credentials, accepted.purchase_id)

        assert Map.get(rights, :assessment) in [nil, :ended]
        assert [^payment] = payments(accepted)
      end)
    end)
  end

  test "hosted bundle recovery rechecks current recipient authority", %{key: key} do
    P805.with_fixture(fn ->
      payer = verified_party()
      recipient = verified_party()
      establish_clear_eligibility(recipient)
      publish!(:bundle)
      authority = parties(payer, recipient)
      quote = quote!(authority, :bundle)
      assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))
      settle_fixture_purchase(payer, accepted, key)

      assert {:ok, %{rights: %{}, outstanding?: true}} =
               Entitlements.fixture_purchase_access(recipient.credentials, accepted.purchase_id)

      assert {:error, :rights_unavailable} =
               Entitlements.fixture_purchase_access(payer.credentials, accepted.purchase_id)

      assert {:error, :purchase_unavailable} =
               Commerce.fixture_purchase_payment_status(
                 recipient.credentials,
                 accepted.purchase_id
               )

      account = Ash.get!(NewYou.Identity.Account, recipient.account_id, authorize?: false)

      held =
        Ash.update!(account, %{expected_hold_version: account.hold_version},
          action: :place_security_hold,
          authorize?: false
        )

      assert {:ok, id} =
               Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

      assert {:error, :delivery_unavailable} = Commerce.deliver_fixture_components(id)

      assert {:ok, ^id} =
               Commerce.AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

      assert {:error, :rights_unavailable} =
               Entitlements.fixture_purchase_rights(recipient.credentials, accepted.purchase_id)

      Ash.update!(
        held,
        %{
          expected_hold_version: held.hold_version,
          hold_version: held.hold_version + 1,
          security_version: held.security_version + 1
        },
        action: :release_security_hold,
        authorize?: false
      )

      assert :ok = Commerce.deliver_fixture_components(id)
      assert :ok = Commerce.deliver_fixture_components(id)
      assert [payment] = payments(accepted)

      assert 2 ==
               Entitlements.PlanRight
               |> Ash.Query.filter(payment_id == ^payment.id)
               |> Ash.count!(authorize?: false)
    end)
  end

  test "bilingual bundle review accepts and dispatches exactly one durable order through Phoenix",
       %{key: key} do
    P805.with_fixture(fn ->
      payer_input = P805.request()
      assert {:ok, registration} = NewYou.Identity.register(payer_input)
      assert {:ok, :verified} = NewYou.Identity.verify_email(registration.verification_proof)

      assert {:ok, credentials} =
               NewYou.Identity.authenticate_password(payer_input.email, payer_input.password)

      :ok = NewYou.Privacy.SyntheticSuppression.register(credentials)
      payer = %{account_id: registration.account_id, credentials: credentials}
      foreign = verified_party()
      establish_clear_eligibility(payer)
      publish_browser_offer!(:bundle)
      publish_browser_offer!(:assessment)
      plan_offer = publish_browser_offer!(:plan)

      _ = Plug.CSRFProtection.get_csrf_token()
      csrf_state = Plug.CSRFProtection.dump_state()
      offers = checkout_request(payer, :get, "/checkout/af", %{}, csrf_state)
      assert offers.status == 200

      offer_document = LazyHTML.from_document(offers.resp_body)

      assert offer_document
             |> LazyHTML.query("main form[data-checkout-offer] input[name=product]")
             |> LazyHTML.attribute("value") == ["bundle", "plan", "assessment"]

      assert_no_comparative_saving(offers.resp_body)

      [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, offers.resp_body)
      [_, operation] = Regex.run(~r/name="operation" value="([^"]+)"/, offers.resp_body)
      P805.track_operation(operation)

      review =
        checkout_request(
          payer,
          :post,
          "/checkout/af/review",
          %{"operation" => operation, "product" => "bundle", "_csrf_token" => csrf},
          csrf_state
        )

      assert review.status == 200
      assert review.resp_body =~ "ZAR 200,00"
      assert review.resp_body =~ "ZAR 349,00"
      assert review.resp_body =~ "ZAR 549,00"
      assert review.resp_body =~ "Betaler: Jy"
      assert review.resp_body =~ "Aankoop vir: Jy"
      [_, token] = Regex.run(~r/name="review" value="([^"]+)"/, review.resp_body)
      params = %{"review" => token, "_csrf_token" => csrf}

      assert checkout_request(foreign, :post, "/checkout/af/accept", params, csrf_state).status ==
               404

      assert checkout_request(
               payer,
               :post,
               "/checkout/af/accept",
               %{"review" => token},
               csrf_state
             ).status == 403

      assert {:ok, review_binding} =
               Phoenix.Token.verify(NewYouWeb.Endpoint, "checkout review", token, max_age: 900)

      expired =
        Phoenix.Token.sign(NewYouWeb.Endpoint, "checkout review", review_binding,
          signed_at: System.os_time(:second) - 901
        )

      assert checkout_request(
               payer,
               :post,
               "/checkout/af/accept",
               %{params | "review" => expired},
               csrf_state
             ).status == 404

      submit = fn -> checkout_request(payer, :post, "/checkout/af/accept", params, csrf_state) end
      tasks = [independent(submit), independent(submit)]

      assert [{:ok, first_backend, first}, {:ok, second_backend, replay}] =
               Enum.map(tasks, &Task.await/1)

      assert first_backend != second_backend
      assert first.status == 302
      assert replay.status == 302
      assert [path] = Plug.Conn.get_resp_header(first, "location")
      assert [^path] = Plug.Conn.get_resp_header(replay, "location")
      assert checkout_request(payer, :get, path, %{}, csrf_state).status == 200

      HostedCheckoutReceiver.with_bound_receiver(
        &HostedCheckoutReceiver.success/2,
        fn listener, observed ->
          Application.put_env(:new_you, :s2_checkout_fixture_listener, listener)

          try do
            handoff = path <> "/handoff"
            params = %{"_csrf_token" => csrf}
            denied = checkout_request(foreign, :post, handoff, params, csrf_state)
            assert denied.status == 302
            assert {302, denied_headers, _} = Plug.Test.sent_resp(denied)
            assert {"location", ^path} = List.keyfind(denied_headers, "location", 0)
            refute_receive {^observed, "POST", "/transaction/initialize", _, _}, 0

            launch = checkout_request(payer, :post, handoff, params, csrf_state)
            assert {303, headers, ""} = Plug.Test.sent_resp(launch)
            assert {"location", provider_url} = List.keyfind(headers, "location", 0)
            assert {"cache-control", "no-store"} in headers
            assert {"referrer-policy", "no-referrer"} in headers
            assert [] == Plug.Conn.get_resp_header(launch, "location")
            assert launch.body_params == %{}
            assert launch.private == %{}
            assert launch.req_headers == []
            assert launch.req_cookies == %{}
            assert launch.resp_cookies == %{}
            assert URI.parse(provider_url).host == "checkout.paystack.invalid"
            assert_receive {^observed, "POST", "/transaction/initialize", _, payload}
            assert payload["amount"] == 54_900

            replay = checkout_request(payer, :post, handoff, params, csrf_state)
            assert {303, headers, ""} = Plug.Test.sent_resp(replay)
            assert {"location", ^provider_url} = List.keyfind(headers, "location", 0)
            refute_receive {^observed, "POST", "/transaction/initialize", _, _}, 0

            assert checkout_request(payer, :get, path, %{}, csrf_state).resp_body =~ handoff

            HostedCheckoutReceiver.with_release_slot(:primary, fn slot ->
              File.write!(slot, "already spent")
              File.chmod!(slot, 0o600)
              refute checkout_request(payer, :get, path, %{}, csrf_state).resp_body =~ handoff
              denied = checkout_request(payer, :post, handoff, params, csrf_state)
              assert {302, status_headers, _} = Plug.Test.sent_resp(denied)
              assert {"location", ^path} = List.keyfind(status_headers, "location", 0)
              refute_receive {^observed, _, _, _, _}
            end)

            id = Path.basename(path)

            assert checkout_request(payer, :get, path <> "?status=success", %{}, csrf_state).status ==
                     404

            assert {:ok, :unresolved} =
                     Commerce.fixture_purchase_payment_status(payer.credentials, id)

            send_webhook(key, %{data(payload["reference"]) | "amount" => 54_900})
            process_receipts(payload["reference"])

            assert {:ok, :verified_grant_pending} =
                     Commerce.fixture_purchase_payment_status(payer.credentials, id)

            assert {:ok, consequence} = Commerce.AssessmentAdmissions.open_credit_consequence(id)
            assert :ok = Commerce.deliver_fixture_components(consequence)

            assert {:ok, %{assessment: :available_unused, plan: :held_unconsumed}} =
                     Entitlements.fixture_purchase_rights(payer.credentials, id)

            status = checkout_request(payer, :get, path, %{}, csrf_state)
            assert status.resp_body =~ "Bedrag betaal: ZAR 549,00"

            next_offers = checkout_request(payer, :get, "/checkout/af", %{}, csrf_state)
            assert next_offers.status == 200
            assert next_offers.resp_body =~ ~s(name="product" value="plan")
            refute next_offers.resp_body =~ ~s(name="product" value="bundle")
            refute next_offers.resp_body =~ ~s(name="product" value="assessment")
            assert_no_comparative_saving(next_offers.resp_body)

            {:ok, credit_body} =
              NewYouWeb.CheckoutCopy.fetch(
                "commerce.product.eligibility.already_have_credit.body",
                "af"
              )

            assert next_offers.resp_body =~ credit_body

            assert {:ok, _} = Commerce.OfferCatalogue.withdraw(withdrawal(plan_offer))
            blocked = checkout_request(payer, :get, "/checkout/af", %{}, csrf_state)
            refute blocked.resp_body =~ credit_body
            refute blocked.resp_body =~ ~s(name="product" value="plan")

            assert {:ok, expiring} =
                     NewYou.Identity.authenticate_password(
                       payer_input.email,
                       payer_input.password
                     )

            Repo.without_query_telemetry(fn ->
              Repo.query!(
                "UPDATE sessions SET expires_at = now() - interval '1 second' WHERE id = $1",
                [
                  Ecto.UUID.dump!(expiring.session_id)
                ]
              )
            end)

            expired_party = %{payer | credentials: expiring}
            assert checkout_request(expired_party, :get, path, %{}, csrf_state).status == 401

            assert {302, expired_headers, _} =
                     Plug.Test.sent_resp(
                       checkout_request(expired_party, :post, handoff, params, csrf_state)
                     )

            assert {"location", ^path} = List.keyfind(expired_headers, "location", 0)
            refute_receive {^observed, "POST", "/transaction/initialize", _, _}, 0

            assert :ok = NewYou.Identity.revoke_session(payer.credentials)
            assert checkout_request(payer, :get, path, %{}, csrf_state).status == 401

            assert checkout_request(
                     payer,
                     :post,
                     "/checkout/af/accept",
                     %{"review" => token, "_csrf_token" => csrf},
                     csrf_state
                   ).status == 404
          after
            Application.delete_env(:new_you, :s2_checkout_fixture_listener)
          end
        end
      )
    end)
  end

  test "legacy bundle review omits unsupported savings after standalone repricing and withdrawal" do
    P805.with_fixture(fn ->
      payer = verified_party()
      establish_clear_eligibility(payer)
      publish_browser_offer!(:assessment)
      publish_browser_offer!(:plan)
      bundle = publish_browser_offer!(:bundle)

      {:ok, plan} =
        draft_offer(:plan, %{
          price_version: "pricing-" <> uuid(),
          amount_minor: 20_000,
          plan_list_minor: 20_000
        })

      {:ok, bindings} = Commerce.PricingDisclosure.approvals(plan)
      {:ok, replacement} = Commerce.OfferCatalogue.approve(approval(plan, bindings))
      _ = Plug.CSRFProtection.get_csrf_token()
      state = Plug.CSRFProtection.dump_state()

      for phase <- [:repriced, :withdrawn] do
        if phase == :withdrawn do
          assert {:ok, _} = Commerce.OfferCatalogue.withdraw(withdrawal(replacement))
        end

        for {locale, separator} <- [{"en", "."}, {"af", ","}] do
          offers = checkout_request(payer, :get, "/checkout/" <> locale, %{}, state)
          assert offers.status == 200
          assert offers.resp_body =~ ~s(name="product" value="plan") == (phase == :repriced)
          assert offers.resp_body =~ ~s(name="product" value="bundle")
          assert_no_comparative_saving(offers.resp_body)
          [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, offers.resp_body)

          review =
            checkout_request(
              payer,
              :post,
              "/checkout/" <> locale <> "/review",
              %{"operation" => operation(), "product" => "bundle", "_csrf_token" => csrf},
              state
            )

          assert review.status == 200

          for amount <- [549, 200, 349],
              do: assert(review.resp_body =~ "ZAR #{amount}#{separator}00")

          refute review.resp_body =~ "compared with buying"
          refute review.resp_body =~ "teenoor die afsonderlike"
        end
      end

      assert {:ok, %{offer_id: id, discount_minor: 9_900}} =
               Commerce.OfferCatalogue.effective(:bundle)

      assert id == bundle.id
    end)
  end

  test "variable bundle versions render exact prices and allocations in both locales" do
    P805.with_fixture(fn ->
      payer = verified_party()
      establish_clear_eligibility(payer)
      _ = Plug.CSRFProtection.get_csrf_token()
      state = Plug.CSRFProtection.dump_state()

      for {total, assessment_discount, plan_discount, expected} <- [
            {57_100, 2_800, 4_900,
             [
               {"en", "ZAR 571.00", "ZAR 221.00", "ZAR 350.00"},
               {"af", "ZAR 571,00", "ZAR 221,00", "ZAR 350,00"}
             ]},
            {55_100, 3_800, 5_900,
             [
               {"en", "ZAR 551.00", "ZAR 211.00", "ZAR 340.00"},
               {"af", "ZAR 551,00", "ZAR 211,00", "ZAR 340,00"}
             ]}
          ] do
        {:ok, draft} =
          draft_offer(:bundle, %{
            price_version: "pricing-" <> uuid(),
            amount_minor: total,
            assessment_discount_minor: assessment_discount,
            plan_discount_minor: plan_discount
          })

        {:ok, bindings} = Commerce.PricingDisclosure.approvals(draft)
        {:ok, _} = Commerce.OfferCatalogue.approve(approval(draft, bindings))

        for {locale, price, assessment, plan} <- expected do
          offers = checkout_request(payer, :get, "/checkout/" <> locale, %{}, state)
          assert offers.status == 200
          assert offers.resp_body =~ price
          assert_no_comparative_saving(offers.resp_body)
          [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, offers.resp_body)

          review =
            checkout_request(
              payer,
              :post,
              "/checkout/" <> locale <> "/review",
              %{"operation" => operation(), "product" => "bundle", "_csrf_token" => csrf},
              state
            )

          assert review.status == 200
          assert review.resp_body =~ price
          assert review.resp_body =~ assessment
          assert review.resp_body =~ plan
          refute review.resp_body =~ "compared with buying"
          refute review.resp_body =~ "teenoor die afsonderlike"
        end
      end
    end)
  end

  test "approval-bound checkout rejects a stale quote after repricing" do
    P805.with_fixture(fn ->
      payer = verified_party()
      publish_browser_offer!(:plan)
      operation = operation()
      _ = Plug.CSRFProtection.get_csrf_token()
      state = Plug.CSRFProtection.dump_state()
      offers = checkout_request(payer, :get, "/checkout/en", %{}, state)
      [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, offers.resp_body)

      review =
        checkout_request(
          payer,
          :post,
          "/checkout/en/review",
          %{"operation" => operation, "product" => "plan", "_csrf_token" => csrf},
          state
        )

      assert review.status == 200
      [_, token] = Regex.run(~r/name="review" value="([^"]+)"/, review.resp_body)
      replacement = publish_browser_offer!(:plan)

      denied =
        checkout_request(
          payer,
          :post,
          "/checkout/en/accept",
          %{"review" => token, "_csrf_token" => csrf},
          state
        )

      assert denied.status == 409
      assert denied.resp_body =~ "Please review the current offer before continuing."

      assert checkout_request(
               payer,
               :post,
               "/checkout/en/review",
               %{"operation" => operation, "product" => "unsupported", "_csrf_token" => csrf},
               state
             ).status == 404

      assert {:ok, _} = Commerce.OfferCatalogue.withdraw(withdrawal(replacement))

      after_withdrawal = checkout_request(payer, :get, "/checkout/en", %{}, state)
      refute after_withdrawal.resp_body =~ ~s(name="product" value="plan")

      assert checkout_request(
               payer,
               :post,
               "/checkout/en/accept",
               %{"review" => token, "_csrf_token" => csrf},
               state
             ).status == 409

      assert {:ok, false} =
               Ash.exists(Ash.Query.filter(Commerce.Purchase, operation_id == ^operation),
                 authorize?: false
               )
    end)
  end

  test "status and handoff deny purchases outside the approved checkout context" do
    P805.with_fixture(fn ->
      payer = verified_party()
      csrf = Plug.CSRFProtection.get_csrf_token()
      csrf_state = Plug.CSRFProtection.dump_state()

      for scenario <- [
            :unapproved_disclosure,
            :unsupported_terms,
            :foreign_source,
            :legacy_fixture
          ] do
        purchase_id =
          case scenario do
            :legacy_fixture ->
              Ash.create!(
                Commerce.Purchase,
                %{
                  operation_id: operation(),
                  payer_id: payer.account_id,
                  recipient_id: payer.account_id,
                  price_version: "synthetic-plan-v1",
                  amount_minor: 39_900,
                  currency: "ZAR"
                },
                action: :accept,
                authorize?: false
              ).id

            scenario ->
              case scenario do
                :unapproved_disclosure ->
                  publish!(:plan)

                :unsupported_terms ->
                  publish_browser_offer!(:plan, %{amount_minor: 39_901, plan_list_minor: 39_901})

                :foreign_source ->
                  publish_browser_offer!(:plan)
              end

              authority = parties(payer, payer)
              quote = quote!(authority, :plan)
              assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))
              if scenario == :foreign_source, do: bind_outside_fixture_scope(accepted)
              accepted.purchase_id
          end

        for locale <- ["en", "af"] do
          path = "/checkout/#{locale}/status/#{purchase_id}"
          status = browser_status(payer.credentials, purchase_id, locale)
          assert status.status == 404
          assert status.resp_body == ""

          handoff =
            checkout_request(
              payer,
              :post,
              path <> "/handoff",
              %{"_csrf_token" => csrf},
              csrf_state
            )

          assert {302, headers, _} = Plug.Test.sent_resp(handoff)
          assert {"location", ^path} = List.keyfind(headers, "location", 0)
        end
      end
    end)
  end

  test "ambiguous hosted handoff preserves the original attempt without a redirect" do
    P805.with_fixture(fn ->
      payer = verified_party()
      publish_browser_offer!(:plan)
      authority = parties(payer, payer)
      quote = quote!(authority, :plan)
      assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

      HostedCheckoutReceiver.with_bound_receiver(
        fn conn, _ -> Plug.Conn.send_resp(conn, 503, "") end,
        fn listener, observed ->
          Application.put_env(:new_you, :s2_checkout_fixture_listener, listener)

          try do
            csrf = Plug.CSRFProtection.get_csrf_token()
            state = Plug.CSRFProtection.dump_state()
            path = "/checkout/en/status/#{accepted.purchase_id}"

            handoff = fn ->
              checkout_request(payer, :post, path <> "/handoff", %{"_csrf_token" => csrf}, state)
            end

            assert {302, headers, _} = Plug.Test.sent_resp(handoff.())
            assert {"location", ^path} = List.keyfind(headers, "location", 0)
            assert_receive {^observed, "POST", "/transaction/initialize", _, _}

            assert_status_copy(payer, accepted, [
              "commerce.payment.reason.initialize_unresolved",
              "commerce.payment.pending.do_not_pay_again"
            ])

            status = browser_status(payer.credentials, accepted.purchase_id, "en")
            refute status.resp_body =~ path <> "/handoff"
            assert {302, replay_headers, _} = Plug.Test.sent_resp(handoff.())
            assert {"location", ^path} = List.keyfind(replay_headers, "location", 0)
            refute_receive {^observed, "POST", "/transaction/initialize", _, _}, 0
            assert [] = payments(accepted)
          after
            Application.delete_env(:new_you, :s2_checkout_fixture_listener)
          end
        end
      )
    end)
  end

  if System.get_env("WELL198_BROWSER_PROOF") == "1" do
    @tag timeout: 180_000
    test "Chromium completes all three fixture checkouts through Phoenix" do
      P805.with_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        for product <- [:assessment, :plan, :bundle], do: publish_browser_offer!(product)

        reference = make_ref()

        {:ok, server} =
          Bandit.start_link(
            plug: {__MODULE__.BrowserEndpoint, {self(), reference}},
            ip: {127, 0, 0, 1},
            port: 0
          )

        {:ok, {_, port}} = ThousandIsland.listener_info(server)

        try do
          for {product, locale} <- [assessment: "en", plan: "af", bundle: "af", bundle: "en"] do
            browser_purchase(product, locale, port)
          end
        after
          Supervisor.stop(server)
          track_browser_operations(reference)
        end
      end)
    end

    defp browser_purchase(product, locale, port) do
      input = P805.request()
      assert {:ok, registration} = NewYou.Identity.register(input)
      assert {:ok, :verified} = NewYou.Identity.verify_email(registration.verification_proof)

      assert {:ok, credentials} =
               NewYou.Identity.authenticate_password(input.email, input.password)

      payer = %{account_id: registration.account_id, credentials: credentials}
      :ok = NewYou.Privacy.SyntheticSuppression.register(credentials)
      establish_clear_eligibility(payer)

      browser_input = %{
        origin: "http://127.0.0.1:#{port}",
        locale: locale,
        product: product,
        email: input.email,
        password: input.password
      }

      assert {:ok, terms} = Commerce.OfferCatalogue.effective(product)
      transaction_id = String.to_integer(large_provider_id())

      receiver = fn
        %{method: "POST"} = conn, payload ->
          HostedCheckoutReceiver.success(conn, payload)

        %{method: "GET", path_info: ["transaction", "verify", reference]} = conn, _ ->
          verify_reply(conn, %{
            data(reference)
            | "amount" => terms.amount_minor,
              "id" => transaction_id
          })
      end

      HostedCheckoutReceiver.with_bound_receiver(receiver, fn listener, tag ->
        Application.put_env(:new_you, :s2_checkout_fixture_listener, listener)

        try do
          result = run_browser_checkout(browser_input)
          if is_binary(result["operation"]), do: P805.track_operation(result["operation"])

          assert result["passed"] == true,
                 "Chromium checkout stopped at #{result["stage"]} with duplicate response #{inspect(result["acceptStatus"])} and matching purchase #{inspect(result["samePurchase"])}"

          assert_receive {^tag, "POST", "/transaction/initialize", _, payload}
          refute_receive {^tag, "POST", "/transaction/initialize", _, _}, 0
          reference = payload["reference"]

          assert_foreign_browser_status(product, browser_input, result["path"])

          id = Path.basename(result["path"])
          assert [] == evidence(reference)
          purchase = Ash.get!(Commerce.Purchase, id, authorize?: false)
          assert {:ok, accepted} = OfferAdmission.snapshot(payer.credentials, id)
          assert Atom.to_string(accepted.terms.language) == locale
          assert accepted.terms.quote_id == purchase.quote_id

          assert accepted.terms.disclosure_id ==
                   NewYouWeb.CheckoutCopy.disclosure_id(product, locale)

          assert %{reference: ^reference, source_digest: digest} = dispatch(accepted)
          assert digest == HostedDispatch.source_digest(accepted)
          make_due(purchase)
          schedule_verify(accepted)
          assert_verify(tag, reference)
          assert [%{source: :verify, state: :qualified}] = evidence(reference)

          [consequence] =
            PaymentConsequence
            |> Ash.Query.filter(purchase_id == ^id)
            |> Ash.read!(authorize?: false)

          assert :ok =
                   NewYou.Commerce.DeliverPlanPayment.run(
                     %{arguments: %{primary_key: %{id: consequence.id}}},
                     [],
                     %{}
                   )

          assert [%{id: payment_id}] =
                   VerifiedPayment
                   |> Ash.Query.filter(purchase_id == ^id)
                   |> Ash.read!(authorize?: false)

          rights =
            Entitlements.PlanRight
            |> Ash.Query.filter(purchase_id == ^id and payment_id == ^payment_id)
            |> Ash.read!(authorize?: false)

          expected =
            case product do
              :assessment -> [:assessment]
              :plan -> [:plan]
              :bundle -> [:assessment, :plan]
            end

          assert Enum.sort(Enum.map(rights, & &1.component)) == expected
          assert Enum.all?(rights, &(&1.recipient_id == payer.account_id))

          keys =
            ["commerce.payment.reason.verified"] ++
              if(product in [:assessment, :bundle],
                do: ["commerce.entitlement.assessment.available"],
                else: []
              ) ++
              if(product in [:plan, :bundle], do: ["commerce.entitlement.plan.held"], else: [])

          messages =
            Enum.map(keys, fn key ->
              {:ok, message} = NewYouWeb.CheckoutCopy.fetch(key, locale)
              message
            end)

          assert %{"passed" => true} =
                   run_browser_checkout(
                     Map.merge(browser_input, %{path: result["path"], messages: messages})
                   )
        after
          Application.delete_env(:new_you, :s2_checkout_fixture_listener)
        end
      end)
    end

    defp assert_foreign_browser_status(:bundle, input, path) do
      foreign = P805.request()
      assert {:ok, registration} = NewYou.Identity.register(foreign)
      assert {:ok, :verified} = NewYou.Identity.verify_email(registration.verification_proof)

      assert %{"passed" => true} =
               run_browser_checkout(%{
                 origin: input.origin,
                 locale: input.locale,
                 path: path,
                 denied: true,
                 email: foreign.email,
                 password: foreign.password
               })
    end

    defp assert_foreign_browser_status(_, _, _), do: :ok

    defp track_browser_operations(reference) do
      receive do
        {^reference, :checkout_operation, id} ->
          P805.track_operation(id)
          track_browser_operations(reference)
      after
        0 -> :ok
      end
    end

    defp run_browser_checkout(input) do
      NewYou.Proof.P805Browser.run_port(
        System.find_executable("node"),
        Path.expand("../../proof/well198_checkout_browser.mjs", __DIR__),
        Jason.encode!(input)
      )
    end

    defmodule BrowserEndpoint do
      @moduledoc false
      def init(opts), do: opts

      def call(conn, {parent, reference}) do
        conn =
          Plug.Conn.register_before_send(conn, fn response ->
            with ["checkout", _, "review"] <- response.path_info,
                 %{"operation" => id} <- response.body_params,
                 {:ok, ^id} <- Ecto.UUID.cast(id) do
              send(parent, {reference, :checkout_operation, id})
            end

            response
          end)

        Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
          NewYouWeb.Endpoint.call(conn, NewYouWeb.Endpoint.init([]))
        end)
      end
    end
  end

  test "a fresh BEAM recovers Assessment-bearing sources without return or webhook" do
    P805.with_fixture(fn ->
      for product <- [:assessment, :bundle] do
        payer = verified_party()
        establish_clear_eligibility(payer)
        publish!(product)
        authority = parties(payer, payer)
        quote = quote!(authority, product)
        assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

        assert {:ok, %{reference: reference}} =
                 HostedCheckout.prepare(payer.credentials, accepted, @scope)

        transaction_id = String.to_integer(large_provider_id())

        HostedCheckoutReceiver.with_bound_receiver(
          fn
            %{method: "POST"} = conn, request ->
              HostedCheckoutReceiver.success(conn, request)

            %{method: "GET"} = conn, _ ->
              verify_reply(conn, %{
                data(reference)
                | "amount" => quote.amount_minor,
                  "id" => transaction_id
              })
          end,
          fn listener, observed ->
            assert {:ok, %{status: :retained}} =
                     HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

            assert_receive {^observed, "POST", "/transaction/initialize", _, _}
            assert [] == evidence(reference)
            make_due(accepted)

            fresh_recovery(accepted, :hosted_components)
            assert_verify(observed, reference)
            assert [%{source: :verify, state: :qualified}] = evidence(reference)
            assert [payment] = payments(accepted)

            rights =
              Entitlements.PlanRight
              |> Ash.Query.filter(
                purchase_id == ^accepted.purchase_id and payment_id == ^payment.id
              )
              |> Ash.read!(authorize?: false)

            assert Enum.sort(Enum.map(rights, & &1.component)) ==
                     Enum.sort(Map.keys(quote.components))

            refute_receive {^observed, _, _, _, _}, 0
          end
        )
      end
    end)
  end

  test "the endpoint authenticates exact raw bytes before interpreting the body", %{key: key} do
    raw = ~s({"event":"charge.success"})
    signature = signature(key, raw)
    assert post(raw, nil).status == 401
    assert post(raw, String.duplicate("0", 128)).status == 401
    assert post(raw <> " ", signature).status == 401
    assert post(raw, signature).status == 400
    assert post(String.duplicate("x", 8_193), signature).status == 413
  end

  test "a receipt commit failure returns 503 and loss after commit permits authenticated replay",
       %{key: key} do
    P805.with_fixture(fn ->
      with_checkout(fn accepted, _recipient, reference, _observed ->
        raw = webhook(reference)
        signature = signature(key, raw)

        P805.with_rejected_insert("commerce_hosted_payment_receipts", fn reached? ->
          assert post(raw, signature).status == 503
          assert reached?.()
          assert [] == evidence(reference)
        end)

        lost =
          Task.async(fn ->
            Sandbox.unboxed_run(Repo, fn ->
              conn =
                request(raw, signature)
                |> Plug.Conn.register_before_send(fn _ -> throw(:acknowledgement_lost) end)

              catch_throw(NewYouWeb.Endpoint.call(conn, []))
            end)
          end)

        assert Task.await(lost) == :acknowledgement_lost
        assert [%{state: :pending, id: id}] = evidence(reference)
        assert post(raw, signature).status == 202
        assert [%{id: ^id}] = evidence(reference)
        assert [] == payments(accepted)
      end)
    end)
  end

  test "Bandit delivers signed raw bytes to the Phoenix endpoint and receipt jobs rediscover them",
       %{key: key} do
    P805.with_credential_fixture(fn ->
      with_checkout(fn accepted, recipient, reference, _observed ->
        {:ok, listener} =
          Bandit.start_link(plug: __MODULE__, ip: {127, 0, 0, 1}, port: 0, startup_log: false)

        try do
          {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)
          url = "http://127.0.0.1:#{port}" <> @path
          raw = webhook(reference)

          assert %{status: 202} =
                   Req.post!(url,
                     body: raw,
                     headers: [
                       {"content-type", "application/json"},
                       {"x-newyou-fixture-signature", signature(key, raw)}
                     ],
                     retry: false,
                     redirect: false
                   )

          assert [%{id: receipt_id, source: :webhook, state: :pending}] = evidence(reference)
          assert [] == payments(accepted)
          assert [] == CommerceRecovery.jobs(ProcessFixtureReceipt, receipt_id)

          foreign_reference = foreign_reference(reference)
          foreign_raw = webhook(foreign_reference)
          P805.track_webhook_receipt_digest(:crypto.hash(:sha256, foreign_raw))
          assert post(foreign_raw, signature(key, foreign_raw)).status == 202
          assert [%{id: foreign_id, state: :pending}] = evidence(foreign_reference)

          CommerceRecovery.drain!({HostedPaymentReceipt, :process_fixture_receipt})

          assert [%{id: ^receipt_id, state: :qualified}] = evidence(reference)

          assert [{_, "completed"}] =
                   jobs = CommerceRecovery.jobs(ProcessFixtureReceipt, receipt_id)

          assert [{_, "completed"}] = CommerceRecovery.jobs(ProcessFixtureReceipt, foreign_id)
          assert [%{id: ^foreign_id, state: :quarantined}] = evidence(foreign_reference)

          assert [
                   %{
                     id: payment_id,
                     fixture_receipt_id: ^receipt_id,
                     fixture_transaction_id: transaction
                   }
                 ] = payments(accepted)

          assert transaction == Integer.to_string(@transaction)
          right_id = source_right(accepted, recipient, payment_id)

          assert %{id: consequence_id, payment_id: ^payment_id, fulfilled_at: %DateTime{}} =
                   fulfilled = payment_consequence(accepted)

          assert %{state: :held_unconsumed, payment_id: ^payment_id} =
                   right = Ash.get!(Entitlements.PlanRight, right_id, authorize?: false)

          assert post(raw, signature(key, raw)).status == 202
          CommerceRecovery.drain!({HostedPaymentReceipt, :process_fixture_receipt})
          assert [%{id: ^receipt_id, state: :qualified}] = evidence(reference)
          assert ^jobs = CommerceRecovery.jobs(ProcessFixtureReceipt, receipt_id)
          assert [%{id: ^payment_id}] = payments(accepted)
          assert ^fulfilled = payment_consequence(accepted)
          assert ^right = Ash.get!(Entitlements.PlanRight, right_id, authorize?: false)

          assert {:ok, [%{id: ^right_id, payment_id: ^payment_id}]} =
                   Entitlements.plan_rights(recipient.credentials)

          assert {:ok, %{id: ^right_id, state: :held_unconsumed}} =
                   Commerce.deliver_plan_payment_consequence(consequence_id)
        after
          Supervisor.stop(listener)
        end
      end)
    end)
  end

  def init(opts), do: opts

  def call(conn, _opts) do
    Sandbox.unboxed_run(Repo, fn -> NewYouWeb.Endpoint.call(conn, []) end)
  end

  test "signed mismatches and reordered stale evidence cannot pay or replace the attempt", %{
    key: key
  } do
    P805.with_fixture(fn ->
      with_checkout(fn accepted, recipient, reference, _observed ->
        assert accepted.terms.amount_minor == 47_500
        base = data(reference)

        for wrong <- [
              %{"amount" => 39_900},
              %{"currency" => "USD"},
              %{"environment" => "production"},
              %{"provider" => "elsewhere"},
              %{"integration" => "active"},
              %{"status" => "unknown_future_status"}
            ] do
          send_webhook(key, Map.merge(base, wrong))
        end

        send_webhook(key, %{base | "status" => "pending"}, "charge.pending")
        process_receipts(reference)
        assert length(evidence(reference)) == 7

        assert Enum.frequencies_by(evidence(reference), & &1.state) == %{
                 quarantined: 6,
                 unresolved: 1
               }

        assert Enum.any?(evidence(reference), fn receipt ->
                 receipt.amount_minor == 39_900 and receipt.classification == :source_mismatch
               end)

        assert [] == payments(accepted)
        assert {:ok, []} == Entitlements.plan_rights(recipient.credentials)

        assert {:error, :payment_unavailable} ==
                 Commerce.apply_payment_observation(payment(accepted))

        send_webhook(key, base)
        process_receipts(reference)
        [payment] = payments(accepted)
        assert payment.fixture_transaction_id == Integer.to_string(@transaction)
        assert source_right(accepted, recipient, payment.id)
        send_webhook(key, %{base | "id" => @transaction - 1})

        send_webhook(
          key,
          %{base | "status" => "pending", "id" => @transaction - 1},
          "charge.pending"
        )

        process_receipts(reference)
        assert Enum.any?(evidence(reference), &(&1.classification == :payment_conflict))
        assert [%{id: id}] = payments(accepted)
        assert id == payment.id
        assert %{reference: ^reference, verify_after: nil} = dispatch(accepted)
      end)
    end)
  end

  test "signed pending evidence qualifies the original reference and immutable money", %{key: key} do
    P805.with_fixture(fn ->
      with_checkout(fn accepted, recipient, reference, _observed ->
        matching = %{data(reference) | "status" => "pending"}

        for {payload, state, reason} <- [
              {matching, :unresolved, :pending},
              {%{matching | "amount" => 39_900}, :quarantined, :source_mismatch},
              {%{matching | "currency" => "USD"}, :quarantined, :source_mismatch}
            ] do
          prior_ids = MapSet.new(evidence(payload["reference"]), & &1.id)
          send_webhook(key, payload, "charge.pending")
          process_receipts(payload["reference"])

          assert [%{state: ^state, classification: ^reason}] =
                   Enum.reject(evidence(payload["reference"]), &MapSet.member?(prior_ids, &1.id))
        end

        assert_no_payment_effects(accepted, recipient)
      end)
    end)
  end

  test "teardown removes only the registered unknown pending receipt and its work", %{key: key} do
    unknown = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    pending = %{data(unknown) | "status" => "pending"}
    raw = envelope(pending, "charge.pending")
    digest = :crypto.hash(:sha256, raw)
    sentinel_raw = envelope(%{pending | "id" => @transaction - 1}, "charge.pending")
    sentinel_digest = :crypto.hash(:sha256, sentinel_raw)

    on_exit(fn ->
      P805.with_fixture(fn -> P805.track_webhook_receipt_digest(sentinel_digest) end)
    end)

    {%{id: sentinel}, sentinel_job} =
      Sandbox.unboxed_run(Repo, fn -> receive_pending_with_job(key, sentinel_raw) end)

    for _ <- 1..2 do
      {owned, owned_job} =
        P805.with_fixture(fn ->
          with_checkout(fn accepted, recipient, reference, _observed ->
            assert reference != unknown
            :ok = P805.track_webhook_receipt_digest(digest)

            {%{reference: ^unknown, requested_reference: nil, id: id}, job} =
              receive_pending_with_job(key, raw)

            assert :ok == Commerce.apply_hosted_payment_evidence(id)

            assert %{state: :quarantined, classification: :source_mismatch} =
                     Ash.get!(HostedPaymentReceipt, id, authorize?: false)

            assert_no_payment_effects(accepted, recipient)
            {id, job}
          end)
        end)

      Sandbox.unboxed_run(Repo, fn ->
        assert Enum.map(evidence(unknown), & &1.id) == [sentinel]
        assert %{state: :pending} = Ash.get!(HostedPaymentReceipt, sentinel, authorize?: false)
        refute Repo.get(Oban.Job, owned_job)
        assert %Oban.Job{} = Repo.get(Oban.Job, sentinel_job)

        assert {:ok, nil} ==
                 Ash.get(HostedPaymentReceipt, owned, authorize?: false, error?: false)
      end)
    end
  end

  test "Verify qualifies structured pending evidence and preserves transport-only outcomes" do
    P805.with_fixture(fn ->
      replies = :counters.new(1, [:atomics])

      with_checkout(
        fn conn, reference ->
          pending = %{data(reference) | "status" => "pending"}
          :counters.add(replies, 1, 1)

          case :counters.get(replies, 1) do
            1 ->
              verify_reply(conn, pending)

            2 ->
              verify_reply(conn, %{pending | "reference" => foreign_reference(reference)})

            3 ->
              verify_reply(conn, %{pending | "amount" => 39_900})

            4 ->
              verify_reply(conn, %{pending | "currency" => "USD"})

            5 ->
              Plug.Conn.send_resp(conn, 404, "")

            6 ->
              Plug.Conn.send_resp(conn, 429, "")

            7 ->
              Process.sleep(750)
              verify_reply(conn, pending)
          end
        end,
        fn accepted, recipient, reference, observed ->
          for {state, reason} <- [
                {:unresolved, :pending},
                {:quarantined, :source_mismatch},
                {:quarantined, :source_mismatch},
                {:quarantined, :source_mismatch},
                {:unresolved, :not_found},
                {:unresolved, :rate_limited},
                {:unresolved, :timeout}
              ] do
            prior_ids = MapSet.new(evidence(reference), & &1.id)
            assert :ok == HostedPaymentEvidence.verify_due(accepted.attempt_id)
            assert_verify(observed, reference)

            assert [%{state: ^state, classification: ^reason, requested_reference: ^reference}] =
                     Enum.reject(evidence(reference), &MapSet.member?(prior_ids, &1.id))

            assert_no_payment_effects(accepted, recipient)
            make_due(accepted)
          end
        end
      )
    end)
  end

  test "Verify sends only after a durable reservation outside caller transactions" do
    P805.with_fixture(fn ->
      observer = self()

      with_checkout(
        fn conn, reference ->
          read =
            independent(fn ->
              HostedDispatch
              |> Ash.Query.filter(reference == ^reference)
              |> Ash.read_one!(authorize?: false)
            end)

          send(observer, {:reservation_at_get, Task.await(read)})
          Plug.Conn.send_resp(conn, 404, "")
        end,
        fn accepted, recipient, reference, observed ->
          initial = dispatch(accepted)

          sandboxed =
            Task.async(fn ->
              assert :ok == Sandbox.checkout(Repo)
              refute Ash.DataLayer.in_transaction?(HostedDispatch)
              result = HostedPaymentEvidence.verify_due(accepted.attempt_id)
              reservation = dispatch(accepted)
              assert :ok == Sandbox.checkin(Repo)
              {result, reservation}
            end)

          {sandboxed_result, rolled_back} = Task.await(sandboxed)
          refute_receive {^observed, _, _, _, _}, 0
          assert sandboxed_result == {:error, :unavailable}
          assert rolled_back.verify_round == initial.verify_round + 1
          assert DateTime.after?(rolled_back.verify_after, initial.verify_after)
          assert dispatch(accepted).verify_after == initial.verify_after
          assert dispatch(accepted).verify_round == initial.verify_round

          assert {:error, :rollback} ==
                   Repo.transaction(fn ->
                     assert Ash.DataLayer.in_transaction?(HostedDispatch)

                     assert {:error, :unavailable} ==
                              HostedPaymentEvidence.verify_due(accepted.attempt_id)

                     Repo.rollback(:rollback)
                   end)

          refute_receive {^observed, _, _, _, _}, 0
          assert [] == evidence(reference)
          assert_no_payment_effects(accepted, recipient)

          assert :ok == HostedPaymentEvidence.verify_due(accepted.attempt_id)
          assert_verify(observed, reference)
          assert_receive {:reservation_at_get, {:ok, _, reserved}}
          assert reserved.reference == reference
          assert reserved.verify_round == initial.verify_round + 1
          assert reserved.verify_after == dispatch(accepted).verify_after
          assert DateTime.after?(reserved.verify_after, DateTime.utc_now())
          refute_receive {^observed, _, _, _, _}, 0
        end
      )
    end)
  end

  test "known reference scheduling survives missing and exhausted work and honors backoff" do
    P805.with_fixture(fn ->
      retained = with_due_checkout()
      queued = with_due_checkout()
      retained_dispatch = dispatch(retained)
      queued_dispatch = dispatch(queued)

      assert [] == verify_jobs(retained.attempt_id)

      assert %Oban.Job{id: foreign_job_id, state: "available", attempt: 0} =
               AshOban.run_trigger(queued_dispatch, :verify_fixture_reference)

      foreign_job = Repo.get!(Oban.Job, foreign_job_id)
      owned = P805.independent_fixture_task(&prove_reference_recovery/0)
      {owned_attempt, owned_reference} = Task.await(owned, 10_000)

      assert nil ==
               Ash.get!(HostedDispatch, owned_attempt, authorize?: false, not_found_error?: false)

      assert [] == verify_jobs(owned_attempt)
      assert [] == evidence(owned_reference)

      assert dispatch(retained) == retained_dispatch
      assert dispatch(queued) == queued_dispatch
      assert [] == evidence(retained_dispatch.reference)
      assert [] == evidence(queued_dispatch.reference)
      assert [] == verify_jobs(retained.attempt_id)
      assert [^foreign_job] = verify_jobs(queued.attempt_id)
    end)
  end

  defp with_due_checkout do
    with_checkout(fn accepted, _, _, _ ->
      make_due(accepted)
      accepted
    end)
  end

  defp prove_reference_recovery do
    replies = :counters.new(1, [:atomics])

    with_checkout(
      fn conn, reference ->
        :counters.add(replies, 1, 1)

        recovery_verify_reply(:counters.get(replies, 1), conn, reference)
      end,
      fn accepted, recipient, reference, observed ->
        original_claim = dispatch(accepted).claim_id
        args = %{"primary_key" => %{"attempt_id" => accepted.attempt_id}}
        refute_enqueued(worker: VerifyFixtureReference, args: args)

        P805.with_rejected_insert("commerce_hosted_payment_receipts", fn reached? ->
          assert %{discard: 1, failure: 0, success: 0} = drain_verify(accepted)

          assert_verify(observed, reference)
          assert reached?.()
          assert [] == evidence(reference)
        end)

        assert [%Oban.Job{id: job_id, state: "discarded", attempt: 1, max_attempts: 1}] =
                 verify_jobs(accepted.attempt_id)

        assert is_integer(job_id)
        assert %DateTime{} = dispatch(accepted).verify_after
        make_due(accepted)

        for {attempt_number, classification, min_delay} <- [
              {2, :not_found, 60},
              {3, :rate_limited, 150},
              {4, :source_mismatch, 240},
              {5, :timeout, 480},
              {6, :source_mismatch, 900},
              {7, :source_mismatch, 900},
              {8, :scope_mismatch, 900},
              {9, :unknown, 900},
              {10, :abandoned, 900}
            ] do
          prior_ids = MapSet.new(evidence(reference), & &1.id)
          now = DateTime.utc_now()
          schedule_verify(accepted)
          assert_verify(observed, reference)
          assert :counters.get(replies, 1) == attempt_number

          assert [%{classification: ^classification}] =
                   Enum.reject(evidence(reference), &MapSet.member?(prior_ids, &1.id))

          assert %{claim_id: ^original_claim, reference: ^reference} = dispatch(accepted)
          assert DateTime.diff(dispatch(accepted).verify_after, now, :second) >= min_delay - 1
          assert [] == payments(accepted)
          assert {:ok, []} == Entitlements.plan_rights(recipient.credentials)
          assert :not_due = drain_verify(accepted)
          refute_receive {^observed, _, _, _, _}, 0
          make_due(accepted)
        end

        schedule_verify(accepted)
        assert_verify(observed, reference)
        [payment] = payments(accepted)
        assert source_right(accepted, recipient, payment.id)
        assert %{verify_after: nil} = dispatch(accepted)
        assert :not_due = drain_verify(accepted)
        refute_receive {^observed, _, _, _, _}, 0

        {accepted.attempt_id, reference}
      end
    )
  end

  test "Verify leaves the original reference unresolved when another receiver reuses its port" do
    P805.with_fixture(fn ->
      {accepted, recipient, reference, port} =
        with_checkout(fn accepted, recipient, reference, _observed ->
          {accepted, recipient, reference, dispatch(accepted).fixture_port}
        end)

      schedule_verify(accepted)
      assert [%{classification: :unavailable}] = evidence(reference)
      assert [] == payments(accepted)
      assert %{verify_round: 1} = dispatch(accepted)

      replacements = [
        &HostedCheckoutReceiver.with_receiver/3,
        &HostedCheckoutReceiver.with_bound_receiver/3
      ]

      for {start_receiver, round} <- Enum.with_index(replacements, 2) do
        make_due(accepted)

        start_receiver.(
          fn conn, _ -> verify_reply(conn, data(reference)) end,
          fn _listener, observed ->
            schedule_verify(accepted)
            refute_receive {^observed, _, _, _, _}, 0
            assert [] == payments(accepted)
            assert {:ok, []} == Entitlements.plan_rights(recipient.credentials)
            assert %{verify_round: ^round, verify_after: %DateTime{}} = dispatch(accepted)
          end,
          port: port
        )
      end
    end)
  end

  test "independent connections race duplicate receipts and Verify without multiplying effects",
       %{key: key} do
    P805.with_fixture(fn ->
      observer = self()

      with_checkout(
        fn conn, reference ->
          send(observer, {:verify_waiting, self()})

          receive do
            :release -> verify_reply(conn, data(reference))
          after
            400 -> Plug.Conn.send_resp(conn, 503, "")
          end
        end,
        fn accepted, recipient, reference, observed ->
          [one, two] =
            for _ <- 1..2 do
              independent(fn ->
                send(observer, {:ready_to_ingest, self()})

                receive do
                  :ingest -> send_webhook(key, data(reference))
                after
                  2_000 -> :no_signal
                end
              end)
            end

          assert_receive {:ready_to_ingest, first}
          assert_receive {:ready_to_ingest, second}
          send(first, :ingest)
          send(second, :ingest)
          assert {:ok, first_backend, :ok} = Task.await(one)
          assert {:ok, second_backend, :ok} = Task.await(two)
          assert first_backend != second_backend
          assert [%{id: id}] = evidence(reference)

          receipt_worker =
            independent(fn ->
              send(observer, {:ready_to_apply, self()})

              receive do
                :apply -> Commerce.apply_hosted_payment_evidence(id)
              after
                2_000 -> :no_signal
              end
            end)

          assert_receive {:ready_to_apply, receipt_pid}

          [worker, competing_worker] =
            for _ <- 1..2 do
              independent(fn ->
                send(observer, {:ready_to_verify, self()})

                receive do
                  :verify -> HostedPaymentEvidence.verify_due(accepted.attempt_id)
                after
                  2_000 -> :no_signal
                end
              end)
            end

          assert_receive {:ready_to_verify, first_verify}
          assert_receive {:ready_to_verify, second_verify}
          send(first_verify, :verify)
          send(second_verify, :verify)
          assert_receive {:verify_waiting, listener}
          assert_verify(observed, reference)
          send(receipt_pid, :apply)
          send(listener, :release)
          assert {:ok, verify_backend, :ok} = Task.await(worker)
          assert {:ok, competing_backend, :ok} = Task.await(competing_worker)
          assert verify_backend != competing_backend
          assert {:ok, receipt_backend, :ok} = Task.await(receipt_worker)
          assert verify_backend != receipt_backend

          assert Enum.frequencies_by(evidence(reference), & &1.state) == %{qualified: 2}
          [payment] = payments(accepted)
          assert source_right(accepted, recipient, payment.id)
          refute_receive {^observed, _, _, _, _}, 0
        end
      )
    end)
  end

  test "fresh BEAMs reconcile without ingress and replay an already committed Plan right" do
    P805.with_fixture(fn ->
      with_checkout(fn accepted, recipient, reference, observed ->
        assert [] == evidence(reference)
        assert [] == payments(accepted)
        assert {:ok, []} == Entitlements.plan_rights(recipient.credentials)
        %HostedDispatch{claim_id: original_claim} = dispatch(accepted)

        fresh_recovery(accepted, :verify_then_grant)
        assert_verify(observed, reference)
        assert [%{source: :verify, state: :qualified}] = evidence(reference)
        assert [%{id: payment_id}] = payments(accepted)

        assert {:ok, [%{id: right_id, payment_id: ^payment_id, state: :held_unconsumed}]} =
                 Entitlements.plan_rights(recipient.credentials)

        assert {:ok, [unacknowledged]} =
                 Commerce.open_plan_payment_consequences(accepted.purchase_id)

        fresh_recovery(accepted, :acknowledge)
        assert {:ok, []} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

        assert %{fulfilled_at: %DateTime{}} =
                 Ash.get!(PaymentConsequence, unacknowledged, authorize?: false)

        assert {:ok, [%{id: ^right_id, payment_id: ^payment_id}]} =
                 Entitlements.plan_rights(recipient.credentials)

        assert [%{id: ^payment_id}] = payments(accepted)

        assert %{claim_id: ^original_claim, reference: ^reference, verify_after: nil} =
                 dispatch(accepted)

        refute_receive {^observed, _, _, _, _}, 0
      end)
    end)
  end

  defp bind_outside_fixture_scope(accepted) do
    attributes =
      Map.merge(@scope, %{
        attempt_id: accepted.attempt_id,
        integration: :voelgoedwinkel,
        source_digest: HostedDispatch.source_digest(accepted),
        reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
      })

    Ash.create!(HostedDispatch, attributes, action: :bind, authorize?: false)
  end

  defp publish_browser_offer!(product, overrides \\ %{}) do
    {:ok, offer} = draft_offer(product, overrides)

    {:ok, published} =
      Commerce.OfferCatalogue.approve(
        approval(offer, %{
          disclosure_en_id: NewYouWeb.CheckoutCopy.disclosure_id(product, "en"),
          disclosure_af_id: NewYouWeb.CheckoutCopy.disclosure_id(product, "af")
        })
      )

    published
  end

  defp assert_no_comparative_saving(html) do
    main = html |> LazyHTML.from_document() |> LazyHTML.query("main") |> LazyHTML.text()
    assert String.trim(main) != ""
    refute main =~ "compared with buying"
    refute main =~ "teenoor die afsonderlike"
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

  # Trace arities only so this proof can count database statements without
  # enabling query telemetry or collecting statement parameters.
  defp count_status_statements(request) do
    caller = self()
    collector = spawn(fn -> collect_statement_count(caller, 0) end)
    session = :trace.session_create(:checkout_status_budget, collector, [])

    try do
      for action <- [:prepare_execute, :execute] do
        assert 1 == :trace.function(session, {DBConnection, action, 4}, true, [])
      end

      assert 1 == :trace.process(session, caller, true, [:call, :arity])
      response = request.()
      delivered = :trace.delivered(session, caller)
      assert_receive {:trace_delivered, ^caller, ^delivered}
      send(collector, :report)
      assert_receive {:statement_count, ^collector, count}
      {response, count}
    after
      :trace.session_destroy(session)
      Process.exit(collector, :kill)
    end
  end

  defp collect_statement_count(caller, count) do
    receive do
      {:trace, ^caller, :call, {DBConnection, _, 4}} ->
        collect_statement_count(caller, count + 1)

      :report ->
        send(caller, {:statement_count, self(), count})
    end
  end

  defp assert_status_copy(payer, accepted, keys) do
    for locale <- ["en", "af"] do
      status = browser_status(payer.credentials, accepted.purchase_id, locale)
      assert status.status == 200

      for key <- keys do
        assert {:ok, message} = NewYouWeb.CheckoutCopy.fetch(key, locale)
        escaped = Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(message))
        assert String.contains?(status.resp_body, escaped), "missing #{key} in #{locale} status"
      end
    end
  end

  defp browser_status(credentials, id, locale) do
    :get
    |> Plug.Test.conn("/checkout/#{locale}/status/#{id}")
    |> Plug.Test.init_test_session(%{
      identity_session_id: credentials.session_id,
      identity_token: credentials.token
    })
    |> NewYouWeb.Endpoint.call([])
  end

  defp reserve_assessment_refund(payer, accepted, payment) do
    authorization =
      proof(%{
        scope: :hosted_refund_authorization,
        purchase_id: accepted.purchase_id,
        quote_id: accepted.terms.quote_id,
        payment_id: payment.id,
        transaction_id: payment.fixture_transaction_id,
        payer_id: payer.account_id,
        recipient_id: payer.account_id,
        amount_minor: accepted.terms.components.assessment.amount_minor,
        currency: "ZAR",
        allocation: :assessment
      })

    assert {:ok, refund} = Commerce.authorize_fixture_refund(payer.credentials, authorization)
    assert {:ok, _} = Commerce.reserve_fixture_refund(payer.credentials, refund.id)
    assert {:ok, _} = Commerce.dispatch_fixture_refund(payer.credentials, refund.id)
    refund
  end

  defp assessment_refund_receipt(refund, key) do
    raw =
      Jason.encode!(%{
        event: "refund.processed",
        data: %{
          reference: refund.reference,
          transaction: refund.transaction_id,
          id: large_provider_id(refund.reference),
          amount: refund.amount_minor,
          currency: "ZAR",
          provider: "paystack",
          integration: "local_fixture",
          environment: "test",
          status: "processed"
        }
      })

    P805.track_webhook_receipt_digest(:crypto.hash(:sha256, raw))
    assert post(raw, signature(key, raw)).status == 202

    Ash.read_one!(
      Ash.Query.filter(Commerce.FixtureRefundReceipt, reference == ^refund.reference),
      authorize?: false
    )
  end

  defp settle_fixture_purchase(payer, accepted, key, proceed \\ fn -> :ok end) do
    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{path_info: ["refund"]} = conn, _ -> Plug.Conn.send_resp(conn, 409, "")
        conn, payload -> HostedCheckoutReceiver.success(conn, payload)
      end,
      fn listener, _ ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        send_webhook(key, %{
          data(reference)
          | "amount" => accepted.terms.amount_minor,
            "id" => String.to_integer(large_provider_id())
        })

        process_receipts(reference)
        proceed.()
      end
    )
  end

  defp verify_while_status_is_active(accepted, payer) do
    with_paused_verify(accepted, fn worker, checkpoint ->
      assert {:ok, :verifying} =
               Commerce.fixture_purchase_payment_status(payer.credentials, accepted.purchase_id)

      conn = browser_status(payer.credentials, accepted.purchase_id, "en")
      assert conn.status == 200
      assert conn.resp_body =~ "Verifying your payment"
      send(worker.pid, {:apply_verify, checkpoint})
      assert {:ok, _, :ok} = Task.await(worker)
    end)
  end

  defp with_paused_verify(accepted, callback) do
    observer = self()
    checkpoint = make_ref()

    :ok =
      :telemetry.attach(
        checkpoint,
        [:new_you, :commerce, :fixture_payment, :verify_checkpoint],
        fn _, _, metadata, _ ->
          if metadata.outcome == :evidence_committed and Process.get(checkpoint) do
            send(observer, {:verify_observed, checkpoint, self()})

            receive do
              {:apply_verify, ^checkpoint} -> :ok
            after
              5_000 -> raise "verification checkpoint was not released"
            end
          end
        end,
        nil
      )

    worker =
      independent(fn ->
        Process.put(checkpoint, true)
        HostedPaymentEvidence.verify_due(accepted.attempt_id)
      end)

    try do
      assert_receive {:verify_observed, ^checkpoint, worker_pid}, 5_000
      assert worker_pid == worker.pid
      callback.(worker, checkpoint)
    after
      :telemetry.detach(checkpoint)
      if Process.alive?(worker.pid), do: Task.shutdown(worker, :brutal_kill)
    end
  end

  defp fresh_recovery(accepted, phase) do
    {executable, arguments} =
      FreshMix.command(["run", "--no-compile", "test/proof/well219_payment_restart.exs"])

    payload = Jason.encode!(%{purchase_id: accepted.purchase_id, phase: phase})

    assert %{status: :ok, cleanup: :confirmed, marker: :e1bf_completed} =
             P815Port.run(executable, arguments, payload, 60_000)
  end

  defp with_checkout(verify \\ &verify_success/2, fun) do
    payer = verified_party()
    recipient = verified_party()
    publish!(:plan, %{amount_minor: @amount, plan_list_minor: @amount})
    authority = parties(payer, recipient)
    quote = quote!(authority, :plan)
    assert {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))

    assert {:ok, %{reference: reference}} =
             HostedCheckout.prepare(payer.credentials, accepted, @scope)

    HostedCheckoutReceiver.with_bound_receiver(
      fn
        %{method: "POST"} = conn, payload ->
          HostedCheckoutReceiver.success(conn, payload)

        %{method: "GET", path_info: ["transaction", "verify", ^reference]} = conn, _ ->
          verify.(conn, reference)
      end,
      fn listener, observed ->
        assert {:ok, %{status: :retained}} =
                 HostedCheckout.initialize(payer.credentials, accepted, @scope, listener)

        assert_receive {^observed, "POST", "/transaction/initialize", _,
                        %{"reference" => ^reference}}

        fun.(accepted, recipient, reference, observed)
      end
    )
  end

  defp independent(fun) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
        {:ok, backend, fun.()}
      end)
    end)
  end

  defp source_right(accepted, recipient, payment_id) do
    consequence = payment_consequence(accepted)
    assert consequence.payment_id == payment_id

    assert {:ok, %{id: right_id, state: :held_unconsumed}} =
             Commerce.deliver_plan_payment_consequence(consequence.id)

    assert {:ok, [%{id: ^right_id, payment_id: ^payment_id}]} =
             Entitlements.plan_rights(recipient.credentials)

    assert {:ok, %{id: ^right_id}} = Commerce.deliver_plan_payment_consequence(consequence.id)
    right_id
  end

  defp payment_consequence(accepted) do
    assert [consequence] =
             PaymentConsequence
             |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
             |> Ash.read!(authorize?: false)

    consequence
  end

  defp verify_success(conn, reference), do: verify_reply(conn, data(reference))

  defp verify_reply(conn, data),
    do: HostedCheckoutReceiver.json(conn, 200, %{status: true, data: data})

  defp data(reference) do
    %{
      "reference" => reference,
      "id" => @transaction,
      "amount" => @amount,
      "currency" => "ZAR",
      "status" => "success",
      "provider" => "paystack",
      "integration" => "local_fixture",
      "environment" => "test"
    }
  end

  defp foreign_reference(reference), do: String.reverse(reference)

  defp webhook(reference), do: envelope(data(reference), "charge.success")
  defp envelope(data, event), do: Jason.encode!(%{"data" => data, "event" => event})

  defp send_webhook(key, data, event \\ "charge.success") do
    raw = envelope(data, event)
    assert post(raw, signature(key, raw)).status == 202
    :ok
  end

  defp signature(key, raw),
    do: :crypto.mac(:hmac, :sha512, key, raw) |> Base.encode16(case: :lower)

  defp post(raw, signature), do: NewYouWeb.Endpoint.call(request(raw, signature), [])

  defp request(raw, signature) do
    conn =
      Plug.Test.conn(:post, @path, raw)
      |> Plug.Conn.put_req_header("content-type", "application/json")

    if signature,
      do: Plug.Conn.put_req_header(conn, "x-newyou-fixture-signature", signature),
      else: conn
  end

  defp evidence(reference) do
    HostedPaymentReceipt
    |> Ash.Query.filter(reference == ^reference or requested_reference == ^reference)
    |> Ash.read!(authorize?: false)
  end

  defp receive_pending_with_job(key, raw) do
    assert post(raw, signature(key, raw)).status == 202
    digest = :crypto.hash(:sha256, raw)

    assert %{id: id, state: :pending} =
             receipt =
             HostedPaymentReceipt
             |> Ash.Query.filter(source == :webhook and digest == ^digest)
             |> Ash.read_one!(authorize?: false)

    job =
      ProcessFixtureReceipt.new(%{"primary_key" => %{"id" => id}})
      |> Oban.insert!()

    {receipt, job.id}
  end

  defp payments(accepted) do
    VerifiedPayment
    |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
    |> Ash.read!(authorize?: false)
  end

  defp assert_no_payment_effects(accepted, recipient) do
    assert [] == payments(accepted)

    assert [] ==
             PaymentConsequence
             |> Ash.Query.filter(purchase_id == ^accepted.purchase_id)
             |> Ash.read!(authorize?: false)

    assert {:ok, []} == Entitlements.plan_rights(recipient.credentials)
  end

  defp dispatch(accepted), do: Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

  defp process_receipts(reference) do
    for %{id: id} <- evidence(reference) do
      assert :ok == Commerce.apply_hosted_payment_evidence(id)
    end
  end

  defp make_due(accepted) do
    Ash.update!(dispatch(accepted), %{verify_after: DateTime.add(DateTime.utc_now(), -1)},
      action: :defer_verify,
      authorize?: false
    )
  end

  defp recovery_verify_reply(round, conn, _reference) when round in [1, 2],
    do: Plug.Conn.send_resp(conn, 404, "")

  defp recovery_verify_reply(3, conn, _reference) do
    conn
    |> Plug.Conn.put_resp_header("retry-after", "150")
    |> Plug.Conn.send_resp(429, "")
  end

  defp recovery_verify_reply(4, conn, reference),
    do: verify_reply(conn, data(foreign_reference(reference)))

  defp recovery_verify_reply(5, conn, reference) do
    Process.sleep(750)
    verify_reply(conn, data(reference))
  end

  defp recovery_verify_reply(6, conn, reference),
    do: verify_reply(conn, %{data(reference) | "amount" => 39_900})

  defp recovery_verify_reply(7, conn, reference),
    do: verify_reply(conn, %{data(reference) | "currency" => "USD"})

  defp recovery_verify_reply(8, conn, reference),
    do: verify_reply(conn, %{data(reference) | "environment" => "production"})

  defp recovery_verify_reply(9, conn, reference),
    do: verify_reply(conn, %{data(reference) | "status" => "future_status"})

  defp recovery_verify_reply(10, conn, reference),
    do: verify_reply(conn, %{data(reference) | "status" => "abandoned"})

  defp recovery_verify_reply(11, conn, reference), do: verify_reply(conn, data(reference))

  defp schedule_verify(accepted) do
    assert %{success: 1, failure: 0, discard: 0} = drain_verify(accepted)
  end

  defp drain_verify(%{attempt_id: attempt_id}) do
    scope = {HostedDispatch, :verify_fixture_attempt}
    nil = Process.put(scope, attempt_id)

    try do
      assert :ok = perform_job(VerifyFixtureScheduler, %{})
    after
      Process.delete(scope)
    end

    case Enum.filter(
           verify_jobs(attempt_id),
           &match?(%{queue: "commerce_fixture", state: "available"}, &1)
         ) do
      [] ->
        :not_due

      [job] ->
        # Oban drains by queue. Move only the resolved job into the current
        # P805 fixture's private queue and retain its durable execution state.
        "p817_test_" <> suffix = P805.analytics_projection_key()
        queue = "p818_" <> suffix
        assert {:ok, isolated} = Oban.update_job(job, %{queue: queue})

        try do
          Oban.drain_queue(queue: queue)
        after
          assert {:ok, _} = Oban.update_job(isolated, %{queue: job.queue})
        end
    end
  end

  defp verify_jobs(attempt_id) do
    worker = Oban.Worker.to_string(VerifyFixtureReference)

    Repo.all(
      from job in Oban.Job,
        where: job.worker == ^worker,
        where: fragment("?->'primary_key'->>'attempt_id' = ?", job.args, ^attempt_id),
        order_by: job.id
    )
  end

  defp assert_verify(observed, reference) do
    path = "/transaction/verify/" <> reference
    assert_receive {^observed, "GET", ^path, [_fixture_credential], %{}}
  end
end
