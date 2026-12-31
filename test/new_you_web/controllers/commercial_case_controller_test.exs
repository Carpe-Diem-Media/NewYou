defmodule NewYouWeb.CommercialCaseControllerTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures, only: [publish!: 2, verified_party: 0]
  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.{Commerce, Entitlements, Identity, Privacy}
  alias NewYou.Audit.EvidenceObligation
  alias NewYou.Commerce.{FixtureCommercialDecision, FixtureCommercialDecisions}
  alias NewYou.Commerce.{FixtureRefund, PaidFixtureBundle}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants
  alias NewYou.Proof.CommercialCurrencyMarker
  alias NewYou.Proof.{Concurrent, P805, P805Browser, P813HoldFixture, PrivilegedAccessSeam}
  alias NewYou.Proof.{Scenario, SignInJourney}

  require Ash.Query

  @endpoint NewYouWeb.Endpoint
  @path "/dev/operator/commercial-case/en"
  @salt "fp002 commercial case operator state"
  @clock {FixtureCommercialDecisions, :clock}
  @read_fault {NewYou.Commerce.FixtureCommercialCases, :read_fault}
  @answer_fault {FixtureCommercialDecisions, :answer_fault}
  @denial_keys ~w(operation reason policy purpose attempted_grant_id view attempted_decision_id)
  @observation_gap {NewYouWeb.CheckoutStatusController, :between_observation_reads}
  @presentation_lines {NewYouWeb.CheckoutStatusController, :presentation_lines}
  @payer_lock_fault {NewYou.Commerce.FixtureCommercialCases, :payer_lock_fault}
  @qualification_fault {NewYou.Commerce.FixtureRefunds, :payer_qualification_fault}

  setup do
    previous = Application.fetch_env(:new_you, :fp001_development_entry)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
        :error -> Application.delete_env(:new_you, :fp001_development_entry)
      end
    end)
  end

  test "approved refund copy is available only with exact locale and tokens" do
    packet_path =
      Path.expand(
        "../../../docs/delivery/content-evidence/copy/evidence/FP002_REFUND_HISTORY_BROWSER_COPY_APPROVED_v0.1.0.json",
        __DIR__
      )

    bytes = File.read!(packet_path)

    assert Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) ==
             "06c7f46da5106752ebe5d801735e5785fe307a6328ed22504e37e30d6326623f"

    rows = Jason.decode!(bytes)["refund_history_copy_items"]

    for row <- rows, locale <- ["en", "af"] do
      tokens = if row["tokens"] == [], do: %{}, else: %{"refund_amount" => "ZAR 200.00"}
      expected = String.replace(row[locale], "{{refund_amount}}", "ZAR 200.00")
      assert {:ok, ^expected} = NewYouWeb.CheckoutCopy.fetch(row["key"], locale, tokens)
    end

    for locale <- ["en", "af"] do
      assert {:ok, _} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)

      assert {:ok, _} =
               NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.unavailable", locale)

      for component <- [:assessment, :plan], state <- [:owed, :processed] do
        key = "commerce.refund.#{component}.#{state}"

        assert {:ok, _} =
                 NewYouWeb.CheckoutCopy.fetch(key, locale, %{"refund_amount" => "ZAR 200.00"})

        assert :error = NewYouWeb.CheckoutCopy.fetch(key, locale)
        assert :error = NewYouWeb.CheckoutCopy.fetch(key, locale, %{"wrong" => "value"})
      end
    end

    assert :error = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", "fr")
  end

  test "gift payer and recipient cannot read payer refund history" do
    P813HoldFixture.with_fixture(fn _fixture ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        id = paid.accepted.purchase_id

        assert {:error, :refund_history_not_disclosed} =
                 Commerce.read_fixture_payer_refund_history(paid.payer.credentials, id)

        assert {:error, :refund_history_not_disclosed} =
                 Commerce.read_fixture_payer_refund_history(paid.recipient.credentials, id)
      end)
    end)
  end

  # WELL-277: a distinct recipient of an eligible bundle sees the effective-right
  # presentation after a processed plan refund in both locales. The recipient gets
  # no receipt, refund section, refund amount or payer disclosure evidence. The
  # payer is not the recipient here, so the payer-read guard denies refund history
  # and neither read writes disclosure evidence.
  test "distinct recipient sees effective rights without refund disclosure after processing" do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)

      PaidFixtureBundle.with_approved_paid_bundle(fn paid ->
        purchase_id = paid.accepted.purchase_id
        assert paid.payer.account_id != paid.recipient.account_id
        amount = paid.accepted.terms.components[:plan].amount_minor

        grant_case(fixture, paid, fn c ->
          # The maker and checker open the Finance view with their own TOTP to
          # establish the :commercial_case step-up, as apply_components/3 does.
          html_response(open(c.maker, "finance", c.case_id, c.g.inspect, 0), 200)
          id = propose(c, :plan)
          html_response(open(c.checker, "finance", c.case_id, c.g.check_inspect, 30), 200)
          approve_and_apply(c, id)
          assert %{refund_id: refund_id} = decision(id)
          refund = refund!(refund_id)
          assert refund.amount_minor == amount
          assert :ok = PaidFixtureBundle.process!(paid, refund)

          payment_before =
            Ash.get!(NewYou.Commerce.VerifiedPayment, paid.payment.id, authorize?: false)

          refund_before = refund!(refund_id)
          disclosed_before = evidence(purchase_id, :fixture_commercial_case_disclosed)

          # The payer holds no right on this distinct-recipient purchase. The payer-read
          # guard discloses refund history only to a caller who is both payer and
          # recipient, so the payer keeps the receipt but sees no refund section.
          assert {:error, :refund_history_not_disclosed} =
                   Commerce.read_fixture_payer_refund_history(paid.payer.credentials, purchase_id)

          assert_checkout_status(paid, %{}, [])
          assert evidence(purchase_id, :fixture_commercial_case_disclosed) == disclosed_before

          for locale <- ["en", "af"] do
            before = recipient_evidence_ids(paid)
            conn = status_as(paid.recipient, purchase_id, locale)

            assert conn.status == 200

            document = LazyHTML.from_document(conn.resp_body)

            assert document
                   |> LazyHTML.query("section[aria-labelledby=checkout-refunds]")
                   |> LazyHTML.text() == ""

            {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)
            refute conn.resp_body =~ escaped(title)
            CommercialCurrencyMarker.assert_hidden!(conn.resp_body)

            {:ok, receipt} =
              NewYouWeb.CheckoutCopy.fetch("commerce.payment.receipt.amount", locale, %{
                "active_price" => NewYouWeb.CheckoutCopy.amount(54_900, locale)
              })

            refute conn.resp_body =~ escaped(receipt)

            # Processed settlement ends plan access; the assessment right is unchanged.
            for key <- [
                  "commerce.entitlement.plan.lost",
                  "commerce.entitlement.assessment.available"
                ] do
              {:ok, message} = NewYouWeb.CheckoutCopy.fetch(key, locale)
              assert conn.resp_body =~ escaped(message)
            end

            assert recipient_evidence_ids(paid) == before
            assert evidence(purchase_id, :fixture_commercial_case_disclosed) == disclosed_before

            assert Ash.get!(NewYou.Commerce.VerifiedPayment, paid.payment.id, authorize?: false) ==
                     payment_before

            assert refund!(refund_id) == refund_before
          end
        end)
      end)
    end)
  end

  defp status_as(party, purchase_id, locale) do
    :get
    |> Plug.Test.conn("/checkout/#{locale}/status/#{purchase_id}")
    |> Plug.Test.init_test_session(%{
      identity_session_id: party.credentials.session_id,
      identity_token: party.credentials.token
    })
    |> NewYouWeb.Endpoint.call([])
  end

  defp recipient_evidence_ids(paid) do
    EvidenceObligation
    |> Ash.Query.filter(
      actor_id == ^paid.recipient.account_id and case_id == ^paid.accepted.purchase_id
    )
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
    |> Enum.sort()
  end

  defp escaped(text), do: Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(text))

  # WELL-276: the same browser-created self-purchase is corrected by Finance
  # after repricing and read back on its original participant status page.
  for {component, sibling, sibling_suffix, sibling_state, locale} <- [
        {:assessment, :plan, "held", :held_unconsumed, "af"},
        {:plan, :assessment, "available", :available_unused, "en"}
      ] do
    test "original checkout correction retains the #{sibling} right" do
      component = unquote(component)
      sibling = unquote(sibling)
      sibling_suffix = unquote(sibling_suffix)
      sibling_state = unquote(sibling_state)

      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fp001_development_entry, true)

        PaidFixtureBundle.with_checkout_bundle(unquote(locale), fn paid ->
          unrelated = PaidFixtureBundle.grant_unrelated_plan!(paid.payer)

          grant_case(fixture, paid, fn c ->
            assert paid.accepted.terms.amount_minor == 54_900
            assert paid.payment.purchase_id == paid.accepted.purchase_id

            purchase =
              Ash.get!(NewYou.Commerce.Purchase, paid.accepted.purchase_id, authorize?: false)

            assert purchase.attempt_id == paid.accepted.attempt_id
            assert purchase.quote_id == paid.accepted.terms.quote_id
            purchase_id = paid.accepted.purchase_id

            rights =
              NewYou.Entitlements.PlanRight
              |> Ash.Query.filter(purchase_id == ^purchase_id)
              |> Ash.read!(authorize?: false)

            assert length(rights) == 2

            # Original durable identities, captured before any correction.
            assert [[original_payment], [], original_rights, [original_consequence]] =
                     checkout_effects(purchase_id)

            assert original_payment.id == paid.payment.id
            assert original_consequence.id == paid.consequence
            assert original_rights == Enum.sort_by(rights, & &1.id)
            payer_purchases = payer_purchase_ids(paid.payer.account_id)
            assert MapSet.new([purchase_id, unrelated.purchase_id]) == payer_purchases
            foreign = verified_party()

            for locale <- ["en", "af"] do
              conn =
                :get
                |> Plug.Test.conn("/checkout/#{locale}/status/#{purchase_id}")
                |> Plug.Test.init_test_session(%{
                  identity_session_id: foreign.credentials.session_id,
                  identity_token: foreign.credentials.token
                })
                |> NewYouWeb.Endpoint.call([])

              assert conn.status == 404
              {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)
              refute conn.resp_body =~ title
              CommercialCurrencyMarker.assert_hidden!(conn.resp_body)
            end

            affected = Enum.find(rights, &(&1.component == component))
            sibling_right = Enum.find(rights, &(&1.component == sibling))

            assert Enum.all?(
                     rights,
                     &(&1.payment_id == paid.payment.id and
                         &1.recipient_id == paid.payer.account_id and &1.state == :held_unconsumed)
                   )

            assert {:ok, %{amount_minor: 54_900}} =
                     Commerce.read_fixture_commercial_case(
                       paid.payer.credentials,
                       purchase_id,
                       :payer
                     )

            assert {:ok, recipient_view} =
                     Commerce.read_fixture_commercial_case(
                       paid.payer.credentials,
                       purchase_id,
                       :recipient
                     )

            assert_recipient_view(recipient_view, purchase_id, %{
              assessment: :available_unused,
              plan: :held_unconsumed
            })

            assert paid.accepted.terms.components.assessment.amount_minor == 20_000
            assert paid.accepted.terms.components.plan.amount_minor == 34_900

            assert {:ok, %{assessment: :available_unused, plan: :held_unconsumed}} =
                     Entitlements.fixture_purchase_rights(paid.payer.credentials, purchase_id)

            assert {:error, :refund_history_not_disclosed} =
                     Commerce.read_fixture_payer_refund_history(foreign.credentials, purchase_id)

            # The foreign attempt leaves only bounded read-denial evidence.
            assert [
                     %{
                       "operation" => "read",
                       "reason" => "denied",
                       "view" => "payer",
                       "purpose" => "commercial_case",
                       "policy" => "fp002_v040"
                     } = denial
                   ] =
                     EvidenceObligation
                     |> Ash.Query.filter(
                       actor_id == ^foreign.account_id and
                         evidence_type == :fixture_commercial_case_denied and
                         case_id == ^purchase_id
                     )
                     |> Ash.read!(authorize?: false)
                     |> Enum.map(& &1.commercial_context)

            assert Map.keys(denial) -- @denial_keys == []

            before_fault =
              EvidenceObligation
              |> Ash.Query.filter(case_id == ^purchase_id)
              |> Ash.read!(authorize?: false)

            Process.put({NewYou.Commerce.FixtureCommercialCases, :refund_read_fault}, true)

            try do
              assert_checkout_status(paid, %{assessment: "available", plan: "held"}, :unavailable)
            after
              Process.delete({NewYou.Commerce.FixtureCommercialCases, :refund_read_fault})
            end

            after_fault =
              EvidenceObligation
              |> Ash.Query.filter(case_id == ^purchase_id)
              |> Ash.read!(authorize?: false)

            assert Enum.sort_by(after_fault, & &1.id) == Enum.sort_by(before_fault, & &1.id)

            assert_checkout_status(paid, %{assessment: "available", plan: "held"})

            page = html_response(open(c.maker, "finance", c.case_id, c.g.inspect, 0), 200)
            sibling_label = right_of(page, sibling)
            assert sibling_label in ["Held, not used", "Available, not used"]
            for amount <- ["ZAR 549.00", "ZAR 200.00", "ZAR 349.00"], do: assert(page =~ amount)
            for repriced <- ["569.00", "409.00", "259.00"], do: refute(page =~ repriced)

            proposed =
              submit(c.maker, %{
                "intent" => "propose",
                "state" => form_state(page, "case-propose"),
                "grant_id" => c.g.propose,
                "component" => to_string(component)
              })
              |> html_response(200)

            assert [%{id: id, amount_minor: amount}] = decisions(c.case_id)
            assert amount == paid.accepted.terms.components[component].amount_minor

            checker =
              html_response(open(c.checker, "finance", c.case_id, c.g.check_inspect, 60), 200)

            assert html_response(
                     submit(c.checker, %{
                       "intent" => "approve",
                       "state" => form_state(checker, "case-approve-#{id}"),
                       "grant_id" => c.g.check
                     }),
                     200
                   ) =~ "Approval recorded"

            maker =
              html_response(
                submit(c.maker, %{
                  "intent" => "refresh",
                  "state" => form_state(proposed, "case-refresh")
                }),
                200
              )

            applied =
              html_response(
                submit(c.maker, %{
                  "intent" => "apply",
                  "state" => form_state(maker, "case-apply-#{id}"),
                  "grant_id" => c.g.apply
                }),
                200
              )

            assert status_of(applied, "case-correction-status") == "Refund owed"
            assert %{refund_id: refund_id} = decision(id)
            refund = Ash.get!(FixtureRefund, refund_id, authorize?: false)
            assert refund.amount_minor == amount
            assert refund.purchase_id == purchase_id
            assert refund.payment_id == paid.payment.id
            assert refund.allocation == component

            assert_checkout_status(paid, %{assessment: "available", plan: "held"}, [
              {component, :owed, amount}
            ])

            trace = %{
              purchase: purchase,
              snapshot: paid.accepted,
              payment: paid.payment,
              consequence: paid.consequence,
              decision: decision(id),
              refund: refund,
              affected: affected,
              sibling: sibling_right,
              unrelated: unrelated
            }

            consequence =
              Ash.get!(NewYou.Commerce.PaymentConsequence, trace.consequence, authorize?: false)

            assert consequence.purchase_id == trace.purchase.id
            assert consequence.payment_id == trace.payment.id
            assert trace.decision.purchase_id == trace.purchase.id
            assert trace.purchase.id == trace.snapshot.purchase_id
            assert trace.payment.purchase_id == trace.purchase.id
            assert trace.refund.payment_id == trace.payment.id
            assert trace.affected.purchase_id == trace.purchase.id
            assert trace.sibling.purchase_id == trace.purchase.id
            assert trace.unrelated.purchase_id != trace.purchase.id

            # The attempt reaches the payment only through its own dispatched
            # reference and the receipt that the loopback Verify recorded.
            dispatch =
              Ash.get!(NewYou.Commerce.HostedDispatch, trace.purchase.attempt_id,
                authorize?: false
              )

            receipt =
              Ash.get!(NewYou.Commerce.HostedPaymentReceipt, trace.payment.fixture_receipt_id,
                authorize?: false
              )

            assert receipt.reference == dispatch.reference
            assert receipt.transaction_id == trace.payment.fixture_transaction_id
            assert receipt.amount_minor == 54_900
            assert :ok = PaidFixtureBundle.process!(paid, refund)

            corrected_status = %{component => "lost", sibling => sibling_suffix}
            assert_checkout_status(paid, corrected_status, [{component, :processed, amount}])

            # Effective access ends at processed settlement; the durable right
            # changes only when the entitlement consequence is acknowledged.
            assert {:ok, effective} =
                     Entitlements.fixture_purchase_rights(paid.payer.credentials, purchase_id)

            assert effective == %{component => :ended, sibling => sibling_state}

            assert Ash.get!(NewYou.Entitlements.PlanRight, affected.id, authorize?: false) ==
                     affected

            processed = Ash.get!(FixtureRefund, refund.id, authorize?: false)
            assert processed.state == :processed
            assert processed.processed_at
            assert processed.acknowledged_at == nil

            pending =
              html_response(
                submit(c.maker, %{
                  "intent" => "refresh",
                  "state" => form_state(maker, "case-refresh")
                }),
                200
              )

            assert decision_fact(pending, id, "refund") == "Refund settled"
            assert decision_fact(pending, id, "consequence") == "Awaiting acknowledgement"
            assert :ok = Commerce.deliver_fixture_refund(refund.id)

            assert Ash.get!(NewYou.Entitlements.PlanRight, affected.id, authorize?: false).state ==
                     :ended

            acknowledged = Ash.get!(FixtureRefund, refund.id, authorize?: false)
            assert acknowledged.acknowledged_at

            assert Map.drop(acknowledged, [:acknowledged_at]) ==
                     Map.drop(processed, [:acknowledged_at])

            assert Ash.get!(NewYou.Entitlements.PlanRight, sibling_right.id, authorize?: false) ==
                     sibling_right

            settled =
              html_response(
                submit(c.maker, %{
                  "intent" => "refresh",
                  "state" => form_state(maker, "case-refresh")
                }),
                200
              )

            assert decision_fact(settled, id, "refund") == "Refund settled"
            assert decision_fact(settled, id, "consequence") == "Acknowledged"
            assert right_of(settled, component) == "Ended"
            assert right_of(settled, sibling) == sibling_label

            confirmed =
              submit(c.maker, %{
                "intent" => "reconcile",
                "state" => form_state(settled, "case-reconcile-#{id}"),
                "grant_id" => c.g.reconcile
              })
              |> html_response(200)

            assert confirmed =~ "Refund settlement is confirmed."

            closed =
              submit(c.maker, %{
                "intent" => "close",
                "state" => form_state(confirmed, "case-close-#{id}"),
                "grant_id" => c.g.close
              })
              |> html_response(200)

            assert decision_fact(closed, id, "closure") == "Closed"
            assert status_of(closed, "case-outstanding") == "ZAR 0.00"
            closed_decision = decision(id)
            assert closed_decision.closed_at
            assert closed_decision.refund_id == acknowledged.id
            assert closed_decision.purchase_id == purchase_id
            assert closed_decision.payment_id == paid.payment.id
            assert closed_decision.allocation == component

            # Original-to-final identity: correction, acknowledgement and
            # closure replaced or duplicated none of the original records.
            assert Ash.get!(NewYou.Commerce.Purchase, purchase_id, authorize?: false) == purchase

            assert {:ok, snapshot} =
                     NewYou.Commerce.OfferAdmission.snapshot(paid.payer.credentials, purchase_id)

            assert snapshot == paid.accepted
            assert payer_purchase_ids(paid.payer.account_id) == payer_purchases

            assert [[^original_payment], [final_refund], final_rights, [^original_consequence]] =
                     checkout_effects(purchase_id)

            assert final_refund == acknowledged
            assert Enum.map(final_rights, & &1.id) == Enum.map(original_rights, & &1.id)

            for right <- final_rights do
              if right.id == affected.id do
                assert right.state == :ended

                assert Map.take(right, [:purchase_id, :component, :payment_id, :recipient_id]) ==
                         Map.take(affected, [:purchase_id, :component, :payment_id, :recipient_id])
              else
                assert right == sibling_right
              end
            end

            assert [^closed_decision] = decisions(c.case_id)

            assert {:ok, %{correction_status: :processed}} =
                     Commerce.read_fixture_commercial_case(
                       paid.payer.credentials,
                       purchase_id,
                       :payer
                     )

            assert {:ok, recipient_view} =
                     Commerce.read_fixture_commercial_case(
                       paid.payer.credentials,
                       purchase_id,
                       :recipient
                     )

            assert_recipient_view(recipient_view, purchase_id, effective)

            # Support reads the same corrected case as status only.
            support_disclosures_before = disclosure_records(c.case_id)

            support_body =
              html_response(open(c.support, "support", c.case_id, c.g.support, 30), 200)

            assert_only_support_admission(
              support_disclosures_before,
              c.case_id,
              c.support.id,
              paid.payer.account_id,
              c.g.support
            )

            assert support_body =~ "Support view"
            assert status_of(closed, "case-correction-status") == "Refund settled"
            assert status_of(support_body, "case-correction-status") == "Refund settled"

            assert status_of(support_body, "case-commercial-status") ==
                     status_of(closed, "case-commercial-status")

            CommercialCurrencyMarker.assert_hidden!(support_body)
            assert_rendered_marker_controls(support_body)

            for hidden <- ["Accepted allocation", "Correction decisions", "case-propose"] do
              refute support_body =~ hidden
            end

            evidence_before =
              EvidenceObligation
              |> Ash.Query.filter(case_id == ^purchase_id)
              |> Ash.read!(authorize?: false)

            effects = checkout_effects(purchase_id)
            decided = decisions(c.case_id)

            for _ <- 1..3 do
              assert_checkout_status(paid, corrected_status, [{component, :processed, amount}])
            end

            # Whole persisted rows, not counts: a read must neither add nor
            # rewrite payment, refund, right, consequence or decision state.
            assert checkout_effects(purchase_id) == effects
            assert decisions(c.case_id) == decided

            assert {:ok, ^effective} =
                     Entitlements.fixture_purchase_rights(paid.payer.credentials, purchase_id)

            evidence_after =
              EvidenceObligation
              |> Ash.Query.filter(case_id == ^purchase_id)
              |> Ash.read!(authorize?: false)

            before_ids = MapSet.new(evidence_before, & &1.id)

            assert Enum.sort_by(
                     Enum.filter(evidence_after, &MapSet.member?(before_ids, &1.id)),
                     & &1.id
                   ) == Enum.sort_by(evidence_before, & &1.id)

            added = Enum.reject(evidence_after, &MapSet.member?(before_ids, &1.id))
            assert length(added) == 6

            assert Enum.all?(added, fn row ->
                     row.evidence_type == :fixture_commercial_case_disclosed and
                       row.actor_id == paid.payer.account_id and
                       row.target_id == paid.payer.account_id and
                       row.case_id == purchase_id and is_nil(row.grant_id) and
                       row.outcome == :succeeded and
                       row.commercial_context == %{
                         "operation" => "read",
                         "view" => "payer",
                         "purpose" => "commercial_case",
                         "policy" => "fp002_v040"
                       }
                   end)

            assert Ash.get!(NewYou.Entitlements.PlanRight, unrelated.id, authorize?: false) ==
                     unrelated

            assert length(decisions(c.case_id)) == 1
            assert length(refunds(c.case_id)) == 1

            assert Ash.get!(NewYou.Entitlements.PlanRight, sibling_right.id, authorize?: false) ==
                     sibling_right

            assert :ok =
                     Privacy.withdraw_fixture_commercial_case(paid.payer.account_id, purchase_id)

            # A withdrawn purpose is a non-disclosing denial: the page shows no
            # refund section and no unavailable line, and nothing is disclosed.
            assert {:error, :refund_history_not_disclosed} =
                     Commerce.read_fixture_payer_refund_history(
                       paid.payer.credentials,
                       purchase_id
                     )

            assert_checkout_status(paid, corrected_status, [])

            assert Enum.sort_by(
                     EvidenceObligation
                     |> Ash.Query.filter(case_id == ^purchase_id)
                     |> Ash.read!(authorize?: false),
                     & &1.id
                   ) == Enum.sort_by(evidence_after, & &1.id)

            # A logged-out payer Session can no longer read the status page.
            assert :ok = Identity.logout(paid.payer.credentials)

            assert {:error, :refund_history_not_disclosed} =
                     Commerce.read_fixture_payer_refund_history(
                       paid.payer.credentials,
                       purchase_id
                     )

            for locale <- ["en", "af"] do
              conn =
                :get
                |> Plug.Test.conn("/checkout/#{locale}/status/#{purchase_id}")
                |> Plug.Test.init_test_session(%{
                  identity_session_id: paid.payer.credentials.session_id,
                  identity_token: paid.payer.credentials.token
                })
                |> NewYouWeb.Endpoint.call([])

              assert conn.status == 401
              {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)
              refute conn.resp_body =~ title

              {:ok, required} =
                NewYouWeb.CheckoutCopy.fetch("commerce.checkout.session.required", locale)

              assert conn.resp_body =~
                       Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(required))

              refute conn.resp_body =~ NewYouWeb.CheckoutCopy.amount(54_900, locale)
            end
          end)
        end)
      end)
    end
  end

  for {component, sibling, amount, sibling_amount} <- [
        {:plan, :assessment, "ZAR 349.00", "ZAR 200.00"},
        {:assessment, :plan, "ZAR 200.00", "ZAR 349.00"}
      ] do
    test "Finance corrects the #{component} through the browser while Support stays read-only" do
      component = unquote(component)
      sibling = unquote(sibling)

      with_case(fn %{g: g, maker: maker, checker: checker, support: support} = c ->
        case_id = c.case_id

        # Finance opens the case and sees the accepted allocation, not the repriced catalogue.
        page = open(maker, "finance", case_id, g.inspect, 0)
        body = html_response(page, 200)
        assert get_resp_header(page, "cache-control") == ["no-store"]
        assert get_resp_header(page, "referrer-policy") == ["no-referrer"]
        assert body =~ "Finance view"
        assert body =~ "ZAR 349.00"
        assert body =~ "ZAR 200.00"
        assert body =~ "ZAR 549.00"
        refute body =~ "409.00"
        refute body =~ "259.00"
        assert body =~ "No correction has been proposed."
        assert status_of(body, "case-correction-status") == "No correction"
        assert status_of(body, "case-open-decisions") == "0"
        refute_secrets(body, c.secrets)
        maker_state = form_state(body, "case-refresh")
        propose_state = form_state(body, "case-propose")

        # Support sees statuses only. A Support-view mutation never reaches an
        # owner operation but leaves bounded denial evidence.
        handler = observe_queries()

        {support_page, log} =
          ExUnit.CaptureLog.with_log(fn -> open(support, "support", case_id, g.support, 30) end)

        support_body = html_response(support_page, 200)
        assert support_body =~ "Support view"

        CommercialCurrencyMarker.assert_hidden!(support_body)

        for hidden <- ["Accepted allocation", "Correction decisions", "case-propose"] do
          refute support_body =~ hidden
        end

        refute_secrets(support_body, c.secrets)
        support_state = form_state(support_body, "case-refresh")

        for grant_id <- [g.support, g.propose] do
          refused =
            submit(support, %{
              "intent" => "propose",
              "state" => support_state,
              "grant_id" => grant_id,
              "component" => "#{component}"
            })

          assert html_response(refused, 409) =~ "Action not completed."
          assert html_response(refused, 409) =~ "Support view"
          assert get_resp_header(refused, "cache-control") == ["no-store"]
          assert get_resp_header(refused, "referrer-policy") == ["no-referrer"]
        end

        :telemetry.detach(handler)
        refute_received {:payload_query, _}
        refute_secrets(log, c.secrets)
        assert [] == decisions(case_id)

        assert [
                 %{"operation" => "propose", "view" => "support"} = first,
                 %{"operation" => "propose", "view" => "support"} = second
               ] = denials(support.id)

        assert [first["attempted_grant_id"], second["attempted_grant_id"]] |> Enum.sort() ==
                 Enum.sort([g.support, g.propose])

        # Another session cannot use Finance state, and forged state is rejected.
        assert html_response(
                 submit(support, %{"intent" => "refresh", "state" => maker_state}),
                 403
               ) =~ "Case unavailable."

        assert submit(maker, %{"intent" => "refresh", "state" => maker_state <> "x"}).status ==
                 403

        # The same actor's other stepped-up Session cannot reuse this Session's state.
        {:ok, other} =
          Identity.authenticate_password(P805.account!(maker.id).email, maker.password)

        other_session = %{maker | credentials: other}
        assert {:ok, :ok} = P813HoldFixture.step_up(other_session, :commercial_case)

        assert submit(other_session, %{"intent" => "refresh", "state" => maker_state}).status ==
                 403

        # The maker proposes the unused component at its accepted amount.
        proposal = %{
          "intent" => "propose",
          "state" => propose_state,
          "grant_id" => g.propose,
          "component" => "#{component}",
          "amount_minor" => "1",
          "decision_id" => Ecto.UUID.generate()
        }

        proposed_body = html_response(submit(maker, proposal), 200)
        assert proposed_body =~ "Proposal recorded. No money or right changes"

        assert [%{id: first_id, state: :proposed, allocation: ^component, amount_minor: accepted}] =
                 decisions(case_id)

        assert accepted == c.paid.accepted.terms.components[component].amount_minor
        assert decision_status(proposed_body, first_id) =~ "Proposed"
        assert operated(proposed_body) == [first_id]
        proposals = evidence(case_id, :fixture_commercial_correction_proposed)

        # Replaying the exact submission resolves to the same decision and
        # evidence. A changed replay of that submission is refused.
        replayed_body = html_response(submit(maker, proposal), 200)
        assert operated(replayed_body) == [first_id]
        assert [%{id: ^first_id}] = decisions(case_id)
        assert evidence(case_id, :fixture_commercial_correction_proposed) == proposals

        changed = submit(maker, %{proposal | "component" => "#{sibling}"})
        assert html_response(changed, 409) =~ "Action not completed."
        assert [%{id: ^first_id}] = decisions(case_id)

        # A distinct submission proposes the sibling. Both stay discoverable.
        second_body =
          submit(maker, %{
            "intent" => "propose",
            "state" => form_state(proposed_body, "case-propose"),
            "grant_id" => g.propose,
            "component" => "#{sibling}"
          })
          |> html_response(200)

        assert [%{id: second_id, allocation: ^sibling}, %{id: ^first_id}] = decisions(case_id)
        assert operated(second_body) == [second_id]
        assert status_of(second_body, "case-open-decisions") == "2"
        assert decision_status(second_body, first_id) =~ "Proposed"
        assert decision_status(second_body, second_id) =~ "Proposed"

        # Maker/checker: the maker can neither approve nor apply the proposal.
        for {intent, grant_id} <- [{"approve", g.self_approve}, {"apply", g.apply}] do
          refused =
            submit(maker, %{
              "intent" => intent,
              "state" => form_state(second_body, "case-approve-#{first_id}"),
              "grant_id" => grant_id
            })

          assert html_response(refused, 409) =~ "Action not completed."
        end

        assert Enum.all?(decisions(case_id), &(&1.state == :proposed))

        # The independent checker approves exactly the first proposal.
        checker_body =
          html_response(open(checker, "finance", case_id, g.check_inspect, 60), 200)

        approve = %{
          "intent" => "approve",
          "state" => form_state(checker_body, "case-approve-#{first_id}"),
          "grant_id" => g.check
        }

        approved_body = html_response(submit(checker, approve), 200)

        assert approved_body =~
                 "Approval recorded. Nothing changes until a separate authorised apply."

        assert operated(approved_body) == [first_id]
        assert decision_status(approved_body, first_id) =~ "Approved"
        assert decision_status(approved_body, second_id) =~ "Proposed"
        assert status_of(approved_body, "case-correction-status") == "No correction"

        # A stale resubmission of the same approval does not succeed twice.
        stale = html_response(submit(checker, approve), 409)
        assert stale =~ "Action not completed."
        assert operated(stale) == [first_id]

        assert selection_of(stale, first_id) ==
                 "Your last action on this correction was not completed."

        # Forms are sealed to the Session that rendered them; the maker applies
        # from their own refreshed page.
        maker_body =
          html_response(submit(maker, %{"intent" => "refresh", "state" => maker_state}), 200)

        assert decision_status(maker_body, first_id) =~ "Approved"
        assert html_response(submit(maker, Map.put(approve, "grant_id", g.apply)), 403)

        applied_body =
          submit(maker, %{
            "intent" => "apply",
            "state" => form_state(maker_body, "case-apply-#{first_id}"),
            "grant_id" => g.apply
          })
          |> html_response(200)

        assert applied_body =~ "Correction applied. The refund stays owed"
        assert status_of(applied_body, "case-correction-status") == "Refund owed"
        assert status_of(applied_body, "case-outstanding") == unquote(amount)
        assert %{state: :applied, refund_id: refund_id} = decision(first_id)
        assert %{state: :proposed} = decision(second_id)
        assert operated(applied_body) == [first_id]
        assert selection_of(applied_body, first_id) =~ "was recorded"
        assert decision_fact(applied_body, first_id, "refund") == "Refund owed"

        assert decision_fact(applied_body, first_id, "consequence") ==
                 "Not due until the refund settles"

        assert decision_fact(applied_body, first_id, "closure") == "Not closed"

        # Replaying the first submission after it was applied reports the
        # committed decision as it now stands; nothing new is proposed.
        proposed_evidence = evidence(case_id, :fixture_commercial_correction_proposed)
        refunds_before = refunds(case_id)
        applied_replay = html_response(submit(maker, proposal), 200)

        assert applied_replay =~
                 "This proposal was already recorded and no new proposal was made. Its status: Applied."

        refute applied_replay =~ "Proposal recorded."
        assert operated(applied_replay) == [first_id]
        assert [%{id: ^second_id}, %{id: ^first_id, state: :applied}] = decisions(case_id)
        assert evidence(case_id, :fixture_commercial_correction_proposed) == proposed_evidence
        assert refunds(case_id) == refunds_before

        # Closure waits for settled money and the ended right.
        close = %{
          "intent" => "close",
          "state" => form_state(applied_body, "case-close-#{first_id}"),
          "grant_id" => g.close
        }

        early_body = html_response(submit(maker, close), 409)
        assert decision_status(early_body, first_id) == "Applied"

        reconciled =
          submit(maker, %{
            "intent" => "reconcile",
            "state" => form_state(applied_body, "case-reconcile-#{first_id}"),
            "grant_id" => g.reconcile
          })

        # Reconcile only requests a settlement check while the refund is owed.
        reconciled_body = html_response(reconciled, 200)

        assert reconciled_body =~
                 "Reconciliation requested. Refund settlement is not confirmed yet."

        refute reconciled_body =~ "Refund settlement is confirmed."

        refund = Ash.get!(FixtureRefund, refund_id, authorize?: false)
        assert :ok = PaidFixtureBundle.settle!(c.paid, refund)

        settled_body =
          html_response(submit(maker, %{"intent" => "refresh", "state" => maker_state}), 200)

        assert status_of(settled_body, "case-correction-status") == "Refund settled"
        assert right_of(settled_body, component) == "Ended"
        refute right_of(settled_body, sibling) == "Ended"
        assert decision_fact(settled_body, first_id, "refund") == "Refund settled"
        assert decision_fact(settled_body, first_id, "consequence") == "Acknowledged"
        assert decision_fact(settled_body, first_id, "closure") == "Not closed"

        confirmed =
          submit(maker, %{
            "intent" => "reconcile",
            "state" => form_state(settled_body, "case-reconcile-#{first_id}"),
            "grant_id" => g.reconcile
          })

        assert html_response(confirmed, 200) =~ "Refund settlement is confirmed."

        # Closing one correction leaves the competing proposal open and actionable.
        closed_body = html_response(submit(maker, close), 200)
        assert closed_body =~ "This correction is closed. Other open corrections"
        refute closed_body =~ "Case closed."
        assert decision_status(closed_body, first_id) == "Applied"
        assert decision_fact(closed_body, first_id, "closure") == "Closed"
        assert decision_status(closed_body, second_id) =~ "Proposed"
        assert status_of(closed_body, "case-open-decisions") == "1"
        assert closed_body =~ "case-withdraw-#{second_id}"
        assert status_of(closed_body, "case-outstanding") == "ZAR 0.00"
        assert right_of(closed_body, sibling) == right_of(body, sibling)
        assert closed_body =~ unquote(sibling_amount)
        refute_secrets(closed_body, c.secrets)

        closed_replay = html_response(submit(maker, proposal), 200)
        assert closed_replay =~ "no new proposal was made. Its status: Closed."
        assert evidence(case_id, :fixture_commercial_correction_proposed) == proposed_evidence

        # The maker withdraws the remaining proposal through the endpoint.
        withdrawn_body =
          submit(maker, %{
            "intent" => "withdraw",
            "state" => form_state(closed_body, "case-withdraw-#{second_id}"),
            "grant_id" => g.propose
          })
          |> html_response(200)

        assert withdrawn_body =~ "Proposal withdrawn."
        assert %{state: :withdrawn} = decision(second_id)
        assert status_of(withdrawn_body, "case-open-decisions") == "0"
        assert right_of(withdrawn_body, sibling) == right_of(body, sibling)

        # A revoked Support grant and a logged-out Session both lose access.
        assert {:ok, %{state: :revoked}} =
                 Identity.revoke_fixture_commercial_grant(
                   c.issuer.credentials,
                   c.readers.id,
                   g.support
                 )

        assert submit(support, %{"intent" => "refresh", "state" => support_state}).status == 403
        assert :ok = Identity.logout(maker.credentials)
        assert submit(maker, %{"intent" => "refresh", "state" => maker_state}).status == 404
      end)
    after
      Process.delete(PrivilegedAccessSeam)
    end
  end

  test "expired authority, wrong grants and unconfirmed outcomes keep exact owner states" do
    with_case(fn %{g: g, maker: maker, checker: checker, case_id: case_id} = c ->
      # The Afrikaans surface renders the same case with Afrikaans labels and amounts.
      body = html_response(open(maker, "finance", case_id, g.inspect, 0, "af"), 200)
      assert body =~ ~s(lang="af")
      assert body =~ "Finansiesiening"
      assert body =~ "ZAR 349,00"
      assert body =~ "Geen regstelling is voorgestel nie."
      refute body =~ "Finance view"

      proposed =
        submit(
          maker,
          %{
            "intent" => "propose",
            "state" => form_state(body, "case-propose"),
            "grant_id" => g.propose,
            "component" => "plan"
          },
          "af"
        )

      proposed_body = html_response(proposed, 200)
      assert proposed_body =~ "Voorstel aangeteken."
      assert [%{id: first_id}] = decisions(case_id)
      assert decision_status(proposed_body, first_id) =~ "Voorgestel"

      checker_body = html_response(open(checker, "finance", case_id, g.check_inspect, 60), 200)
      approve_state = form_state(checker_body, "case-approve-#{first_id}")
      approve = %{"intent" => "approve", "state" => approve_state, "grant_id" => g.check}

      # A sealed state older than its five-minute lifetime is refused before
      # any owner call.
      expired = reseal(checker, approve_state, signed_at: System.system_time(:second) - 301)
      assert html_response(submit(checker, %{approve | "state" => expired}), 403)
      assert %{state: :proposed} = decision(first_id)

      # Wrong-scope and wrong-case grants are owner refusals with denial evidence.
      other_case = Ecto.UUID.generate()

      foreign =
        other_case
        |> Grants.approve(
          c.payer,
          c.issuer,
          c.fixture.approver,
          :approve_finance_commercial_grant
        )
        |> then(&Grants.issue!(c.issuer, &1, checker, :finance_correct_approve))

      for grant_id <- [g.check_inspect, foreign.id] do
        refused = submit(checker, %{approve | "grant_id" => grant_id})
        assert html_response(refused, 409) =~ "Action not completed."
        assert %{state: :proposed} = decision(first_id)
      end

      # A Finance form bound to a different intent is refused by the page guard.
      misbound =
        submit(checker, %{
          approve
          | "state" => form_state(checker_body, "case-propose")
        })

      assert html_response(misbound, 409) =~ "Action not completed."

      assert [
               %{"operation" => "approve", "attempted_decision_id" => ^first_id} = scope,
               %{"operation" => "approve", "attempted_decision_id" => ^first_id} = wrong_case,
               %{"operation" => "approve", "view" => "finance"} = guard
             ] = denials(checker.id)

      assert scope["attempted_grant_id"] == g.check_inspect
      assert wrong_case["attempted_grant_id"] == foreign.id
      refute Map.has_key?(guard, "attempted_decision_id")
      assert %{state: :proposed} = decision(first_id)

      # An expired step-up refuses the approval and its follow-up read.
      expire_step_up(checker)
      step_up_refused = html_response(submit(checker, approve), 409)
      assert step_up_refused =~ "Action not completed."
      refute step_up_refused =~ case_id
      assert %{state: :proposed} = decision(first_id)

      # Reject through the endpoint.
      checker_body = html_response(open(checker, "finance", case_id, g.check_inspect, 90), 200)

      rejected =
        submit(checker, %{
          "intent" => "reject",
          "state" => form_state(checker_body, "case-reject-#{first_id}"),
          "grant_id" => g.check
        })

      assert html_response(rejected, 200) =~ "Proposal rejected."
      assert %{state: :rejected, refund_id: nil} = decision(first_id)

      # An approval past its expiry is consumed as expired, never applied.
      second_id = propose_and_approve(c, decision_state(c, nil, 100), 120)
      expires_at = decision(second_id).expires_at
      Process.put(@clock, DateTime.add(expires_at, 1, :second))

      late =
        submit(maker, %{
          "intent" => "apply",
          "state" => decision_state(c, second_id, 150),
          "grant_id" => g.apply
        })

      Process.delete(@clock)
      assert html_response(late, 409) =~ "Action not completed."
      assert %{state: :expired, refund_id: nil} = decision(second_id)

      # An owner call that ends without a result is reported as unconfirmed.
      third_id = propose_and_approve(c, decision_state(c, nil, 180), 210)
      apply = %{"intent" => "apply", "state" => decision_state(c, third_id, 240)}
      Process.put(@clock, :broken)

      {unconfirmed, log} =
        ExUnit.CaptureLog.with_log(fn ->
          submit(maker, Map.put(apply, "grant_id", g.apply))
        end)

      Process.delete(@clock)
      unconfirmed_body = html_response(unconfirmed, 503)
      assert unconfirmed_body =~ "Outcome not confirmed. Do not repeat the action."
      refute unconfirmed_body =~ case_id
      assert log =~ "FP-002 operator action outcome unconfirmed"
      refute_secrets(log, c.secrets)
      assert %{state: :approved, refund_id: nil} = decision(third_id)

      # A read that raises after a commit, as a lost connection would, still
      # acknowledges the committed proposal without disclosing the case.
      before = Enum.map(decisions(case_id), & &1.id)
      proposal = decision_state(c, nil, 270)
      disclosure_before_fault = disclosure_records(case_id)
      Process.put(@read_fault, true)

      {faulted, fault_log} =
        ExUnit.CaptureLog.with_log(fn ->
          submit(maker, %{
            "intent" => "propose",
            "state" => proposal,
            "grant_id" => g.propose,
            "component" => "plan"
          })
        end)

      Process.delete(@read_fault)
      faulted_body = html_response(faulted, 200)
      assert faulted_body =~ "Proposal recorded."
      assert faulted_body =~ "Case details are not available to you now."
      refute faulted_body =~ case_id
      CommercialCurrencyMarker.assert_hidden!(faulted_body)
      assert_disclosures_unchanged(disclosure_before_fault, case_id)
      assert fault_log =~ "FP-002 operator case read failed after owner answer"
      refute_secrets(fault_log, c.secrets)
      assert [fault_id] = Enum.map(decisions(case_id), & &1.id) -- before
      assert %{state: :proposed, refund_id: nil} = decision(fault_id)

      # Inspection authority that lapses after the form was rendered does not
      # hide a lawful apply: the page acknowledges it without disclosing the
      # case. Only the inspection grant lapses; revocation would also end the
      # maker's step-up and so their apply authority.
      lapse_grant(g.inspect)
      disclosure_before_acknowledgement = disclosure_records(case_id)

      acknowledged = submit(maker, Map.put(apply, "grant_id", g.apply))
      acknowledged_body = html_response(acknowledged, 200)
      assert acknowledged_body =~ "Correction applied."
      refute acknowledged_body =~ "The refund stays owed"
      assert acknowledged_body =~ "Case details are not available to you now."
      refute acknowledged_body =~ case_id
      CommercialCurrencyMarker.assert_hidden!(acknowledged_body)
      assert_disclosures_unchanged(disclosure_before_acknowledgement, case_id)
      refute_secrets(acknowledged_body, c.secrets)
      assert %{state: :applied, refund_id: refund_id} = decision(third_id)
      assert is_binary(refund_id)

      for denial <- denials(checker.id) ++ denials(maker.id) do
        assert Map.keys(denial) -- @denial_keys == []
      end
    end)
  after
    Process.delete(PrivilegedAccessSeam)
    Process.delete(@clock)
    Process.delete(@read_fault)
  end

  test "Finance reaches older open decisions and keeps the acted-on decision in view" do
    with_case(fn %{g: g, maker: maker, checker: checker, case_id: case_id} = c ->
      html_response(open(maker, "finance", case_id, g.inspect, 0), 200)

      ids =
        for n <- 1..27 do
          component = if rem(n, 2) == 0, do: :plan, else: :assessment

          assert {:ok, %{id: id, state: :proposed}} =
                   Commerce.propose_fixture_commercial_correction(
                     maker.credentials,
                     g.propose,
                     proposal_request(c, component)
                   )

          id
        end

      [oldest, second_oldest | _] = ids
      newest = ids |> Enum.reverse() |> Enum.take(25)

      first = html_response(open(checker, "finance", case_id, g.check_inspect, 30), 200)
      assert status_of(first, "case-open-decisions") == "27"
      assert status_of(first, "case-listed-open") == "25 of 27 listed, newest first."
      assert listed(first) == newest
      refute first =~ "case-decision-#{oldest}"

      # Each decision carries a stable reference independent of its position.
      references = Enum.map(newest, &decision_fact(first, &1, "reference"))
      assert references == Enum.map(newest, &String.slice(&1, -8, 8))
      assert Enum.uniq(references) == references
      assert first =~ "Correction #{hd(references)}: "

      # Older open decisions are reachable without finishing newer ones.
      older =
        html_response(
          submit(checker, %{"intent" => "refresh", "state" => form_state(first, "case-older")}),
          200
        )

      assert listed(older) == [second_oldest, oldest]
      assert status_of(older, "case-open-decisions") == "27"
      assert status_of(older, "case-listed-open") == "2 of 27 listed, newest first."
      assert older =~ "Showing older open corrections."
      refute older =~ ~s(id="case-older")

      approve = %{
        "intent" => "approve",
        "state" => form_state(older, "case-approve-#{oldest}"),
        "grant_id" => g.check
      }

      # After the action the newest page returns, with the acted-on decision kept in view.
      approved = html_response(submit(checker, approve), 200)
      assert %{state: :approved} = decision(oldest)
      assert listed(approved) == newest ++ [oldest]
      assert status_of(approved, "case-listed-open") == "26 of 27 listed, newest first."
      assert operated(approved) == [oldest]

      assert selection_of(approved, oldest) ==
               "Your last action on this correction was recorded."

      assert decision_status(approved, oldest) =~ "Approved"

      # A refused resubmission is marked as not completed, never as applied.
      stale = html_response(submit(checker, approve), 409)
      assert operated(stale) == [oldest]

      assert selection_of(stale, oldest) ==
               "Your last action on this correction was not completed."

      refute stale =~ "was recorded."
    end)
  end

  test "checkout shows both component refunds in order across settlement" do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)

      PaidFixtureBundle.with_checkout_bundle("en", fn paid ->
        grant_case(fixture, paid, fn c ->
          html_response(open(c.maker, "finance", c.case_id, c.g.inspect, 0), 200)

          ids =
            for component <- [:plan, :assessment] do
              assert {:ok, %{id: id}} =
                       Commerce.propose_fixture_commercial_correction(
                         c.maker.credentials,
                         c.g.propose,
                         proposal_request(c, component)
                       )

              id
            end

          html_response(open(c.checker, "finance", c.case_id, c.g.check_inspect, 30), 200)

          for id <- ids do
            assert {:ok, %{state: :approved}} =
                     Commerce.review_fixture_commercial_correction(
                       c.checker.credentials,
                       c.g.check,
                       id,
                       :approve
                     )

            assert {:ok, %{state: :applied}} =
                     Commerce.apply_fixture_commercial_correction(
                       c.maker.credentials,
                       c.g.apply,
                       id
                     )
          end

          [plan, assessment] = Enum.map(ids, &decision/1)
          assert plan.payment_id == paid.payment.id and assessment.payment_id == paid.payment.id
          refute plan.refund_id == assessment.refund_id
          assert :ok = PaidFixtureBundle.process!(paid, refund!(plan.refund_id))
          effects = checkout_effects(c.case_id)
          decisions_before = decisions(c.case_id)

          assert_checkout_status(paid, %{assessment: "available", plan: "lost"}, [
            {:assessment, :owed, 20_000},
            {:plan, :processed, 34_900}
          ])

          assert checkout_effects(c.case_id) == effects
          assert decisions(c.case_id) == decisions_before
          assert :ok = PaidFixtureBundle.process!(paid, refund!(assessment.refund_id))

          assert_checkout_status(paid, %{assessment: "lost", plan: "lost"}, [
            {:assessment, :processed, 20_000},
            {:plan, :processed, 34_900}
          ])
        end)
      end)
    end)
  end

  # MG-379-01: a settlement that commits between the access read and the refund
  # read must not show processed wording beside the access read taken before it.
  for component <- [:assessment, :plan] do
    test "the #{component} settlement between the access and refund reads shows no mixed state" do
      component = unquote(component)

      with_applied_components(fn paid, decisions ->
        case_id = paid.accepted.purchase_id
        before_rights = %{assessment: "available", plan: "held"}
        after_rights = Map.put(before_rights, component, "lost")
        refund_id = Map.fetch!(decisions, component).refund_id
        payments = checkout_effects(case_id) |> hd()

        assert_checkout_status(paid, before_rights, [
          {:assessment, :owed, 20_000},
          {:plan, :owed, 34_900}
        ])

        disclosed = length(evidence(case_id, :fixture_commercial_case_disclosed))

        Process.put(@observation_gap, fn ->
          assert :ok = PaidFixtureBundle.process!(paid, refund!(refund_id))
        end)

        assert_degraded_status(paid, after_rights)
        assert length(evidence(case_id, :fixture_commercial_case_disclosed)) == disclosed + 1
        assert hd(checkout_effects(case_id)) == payments

        states = Map.merge(%{assessment: :owed, plan: :owed}, %{component => :processed})

        assert_checkout_status(paid, after_rights, [
          {:assessment, states.assessment, 20_000},
          {:plan, states.plan, 34_900}
        ])
      end)
    end
  end

  # MG-379-02: only an established, eligible payer whose authorization holds at
  # the disclosure recheck may receive the refund section or its unavailable line.
  test "a lock failure before authorization shows no refund section" do
    with_applied_components(fn paid, _decisions ->
      case_id = paid.accepted.purchase_id
      disclosed = evidence(case_id, :fixture_commercial_case_disclosed)
      denied = evidence(case_id, :fixture_commercial_case_denied)

      Process.put(@payer_lock_fault, true)

      try do
        assert_checkout_status(paid, %{assessment: "available", plan: "held"}, [])
      after
        Process.delete(@payer_lock_fault)
      end

      assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosed
      assert evidence(case_id, :fixture_commercial_case_denied) == denied
    end)
  end

  test "a session revoked before the disclosure recheck gets the denied response" do
    with_applied_components(fn paid, _decisions ->
      case_id = paid.accepted.purchase_id
      disclosed = evidence(case_id, :fixture_commercial_case_disclosed)
      denied = evidence(case_id, :fixture_commercial_case_denied)

      Process.put(@observation_gap, fn ->
        Identity.revoke_session(paid.payer.credentials)
      end)

      conn = status_conn(paid, "en")
      assert conn.status == 401

      assert {:ok, required} =
               NewYouWeb.CheckoutCopy.fetch("commerce.checkout.session.required", "en")

      assert conn.resp_body =~ Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(required))
      CommercialCurrencyMarker.assert_hidden!(conn.resp_body)
      assert_rendered_meta_marker_control(conn.resp_body)
      assert {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", "en")
      refute conn.resp_body =~ title

      assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosed
      assert evidence(case_id, :fixture_commercial_case_denied) == denied
    end)
  end

  # The refund facts come from the presentation seam, so this exercises only the
  # controller's reconciliation: a session that lapses before the second access
  # read is denied even though the refund read still returned a line.
  test "a session lapsed before the second access read gets the denied response" do
    with_applied_components(fn paid, _decisions ->
      case_id = paid.accepted.purchase_id
      disclosed = evidence(case_id, :fixture_commercial_case_disclosed)
      denied = evidence(case_id, :fixture_commercial_case_denied)

      Process.put(@observation_gap, fn ->
        Identity.revoke_session(paid.payer.credentials)
      end)

      Process.put(@presentation_lines, [
        %{component: :plan, state: :processed, amount_minor: 34_900, currency: "ZAR"}
      ])

      try do
        conn = status_conn(paid, "en")
        assert conn.status == 401

        assert {:ok, required} =
                 NewYouWeb.CheckoutCopy.fetch("commerce.checkout.session.required", "en")

        assert conn.resp_body =~ Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(required))
        CommercialCurrencyMarker.assert_hidden!(conn.resp_body)
        assert {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", "en")
        refute conn.resp_body =~ title
      after
        Process.delete(@presentation_lines)
      end

      assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosed
      assert evidence(case_id, :fixture_commercial_case_denied) == denied
    end)
  end

  test "refund facts the owner cannot qualify show only the approved unavailable line" do
    with_applied_components(fn paid, _decisions ->
      case_id = paid.accepted.purchase_id
      disclosed = evidence(case_id, :fixture_commercial_case_disclosed)

      Process.put(@qualification_fault, true)

      try do
        assert_checkout_status(paid, %{assessment: "available", plan: "held"}, :unavailable)
      after
        Process.delete(@qualification_fault)
      end

      assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosed
    end)
  end

  test "invalid financial presentation inputs show only the approved unavailable line" do
    with_applied_components(fn paid, _decisions ->
      invalid_lines = [
        [%{component: :plan, state: :owed, amount_minor: 0, currency: "ZAR"}],
        [%{component: :plan, state: :owed, amount_minor: 34_900, currency: "USD"}],
        [%{component: :other, state: :owed, amount_minor: 34_900, currency: "ZAR"}],
        [%{component: :plan, state: :cancelled, amount_minor: 34_900, currency: "ZAR"}]
      ]

      for lines <- invalid_lines do
        Process.put(@presentation_lines, lines)

        try do
          assert_checkout_status(paid, %{assessment: "available", plan: "held"}, :unavailable)
        after
          Process.delete(@presentation_lines)
        end
      end

      conn =
        :get
        |> Plug.Test.conn("/checkout/fr/status/#{paid.accepted.purchase_id}")
        |> Plug.Test.init_test_session(%{
          identity_session_id: paid.payer.credentials.session_id,
          identity_token: paid.payer.credentials.token
        })
        |> NewYouWeb.Endpoint.call([])

      assert conn.status == 404
    end)
  end

  # The Privacy check runs under the Purchase lock after the first access read. A
  # payer suppressed in that gap gets the non-disclosing denial on the same
  # interleaved request: the post-observation snapshot re-read fails closed, so no
  # earlier receipt, verified-payment heading, refund section or rights render.
  for locale <- ["en", "af"] do
    test "a payer suppressed before the refund read gets the non-disclosing denial in #{locale}" do
      locale = unquote(locale)

      with_applied_components(fn paid, _decisions ->
        case_id = paid.accepted.purchase_id
        disclosed = evidence(case_id, :fixture_commercial_case_disclosed)
        denied = evidence(case_id, :fixture_commercial_case_denied)

        Process.put(@observation_gap, fn ->
          deletion =
            NewYou.Commerce.OfferFixtures.proof(%{
              scope: :completed_deletion,
              subject_id: paid.payer.account_id
            })

          assert :ok = NewYou.Privacy.SyntheticSuppression.suppress(deletion)
        end)

        conn = checkout_status(paid, locale)
        assert conn.status == 404
        assert conn.resp_body == ""

        assert {:error, :refund_history_not_disclosed} =
                 Commerce.read_fixture_payer_refund_history(paid.payer.credentials, case_id)

        assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosed
        assert evidence(case_id, :fixture_commercial_case_denied) == denied
      end)
    end
  end

  test "each applied correction reports its own refund, consequence and closure" do
    with_case(fn %{g: g, maker: maker, checker: checker, case_id: case_id} = c ->
      html_response(open(maker, "finance", case_id, g.inspect, 0), 200)

      [plan, assessment] =
        for component <- [:plan, :assessment] do
          assert {:ok, %{id: id}} =
                   Commerce.propose_fixture_commercial_correction(
                     maker.credentials,
                     g.propose,
                     proposal_request(c, component)
                   )

          id
        end

      html_response(open(checker, "finance", case_id, g.check_inspect, 30), 200)

      for id <- [plan, assessment] do
        assert {:ok, %{state: :approved}} =
                 Commerce.review_fixture_commercial_correction(
                   checker.credentials,
                   g.check,
                   id,
                   :approve
                 )

        assert {:ok, %{state: :applied}} =
                 Commerce.apply_fixture_commercial_correction(maker.credentials, g.apply, id)
      end

      # The plan refund is processed; its entitlement consequence is not yet acknowledged.
      %{refund_id: plan_refund} = decision(plan)
      assert :ok = PaidFixtureBundle.process!(c.paid, refund!(plan_refund))
      assert %{state: :processed, acknowledged_at: nil} = refund!(plan_refund)

      page = html_response(open(maker, "finance", case_id, g.inspect, 60), 200)
      assert status_of(page, "case-open-decisions") == "2"

      assert facts(page, plan) == %{
               status: "Applied",
               refund: "Refund settled",
               consequence: "Awaiting acknowledgement",
               closure: "Not closed"
             }

      assert facts(page, assessment) == %{
               status: "Applied",
               refund: "Refund owed",
               consequence: "Not due until the refund settles",
               closure: "Not closed"
             }

      reconcile = fn body, id ->
        submit(maker, %{
          "intent" => "reconcile",
          "state" => form_state(body, "case-reconcile-#{id}"),
          "grant_id" => g.reconcile
        })
        |> html_response(200)
      end

      assert reconcile.(page, plan) =~ "Refund settlement is confirmed."
      assert reconcile.(page, assessment) =~ "Reconciliation requested."

      close = %{
        "intent" => "close",
        "state" => form_state(page, "case-close-#{plan}"),
        "grant_id" => g.close
      }

      # Closure waits for the acknowledged consequence, not only processed money.
      early = html_response(submit(maker, close), 409)
      assert facts(early, plan).closure == "Not closed"
      assert selection_of(early, plan) =~ "not completed"
      assert decision(plan).closed_at == nil

      assert :ok = Commerce.deliver_fixture_refund(plan_refund)
      closed = html_response(submit(maker, close), 200)

      assert facts(closed, plan) == %{
               status: "Applied",
               refund: "Refund settled",
               consequence: "Acknowledged",
               closure: "Closed"
             }

      assert facts(closed, assessment) == %{
               status: "Applied",
               refund: "Refund owed",
               consequence: "Not due until the refund settles",
               closure: "Not closed"
             }

      assert status_of(closed, "case-open-decisions") == "1"
    end)
  end

  for {stage, committed} <- [before_commit: 0, after_commit: 1] do
    test "an unconfirmed proposal (#{stage}) is recovered only through its own operation" do
      stage = unquote(stage)
      committed = unquote(committed)

      with_case(fn %{g: g, maker: maker, case_id: case_id} = c ->
        body = html_response(open(maker, "finance", case_id, g.inspect, 0), 200)

        proposal = %{
          "intent" => "propose",
          "state" => form_state(body, "case-propose"),
          "grant_id" => g.propose,
          "component" => "plan"
        }

        Process.put(@answer_fault, stage)
        {unconfirmed, log} = ExUnit.CaptureLog.with_log(fn -> submit(maker, proposal) end)
        Process.delete(@answer_fault)

        unconfirmed_body = html_response(unconfirmed, 503)
        assert unconfirmed_body =~ "Outcome not confirmed. Do not start a new proposal."
        refute unconfirmed_body =~ case_id
        assert log =~ "FP-002 operator action outcome unconfirmed"
        refute_secrets(log, c.secrets)
        assert length(decisions(case_id)) == committed

        # The recovery form carries the exact sealed operation and component.
        recovery = form_state(unconfirmed_body, "case-recover")
        assert unseal!(recovery)["operation"] == unseal!(proposal["state"])["operation"]
        assert unconfirmed_body =~ ~s(name="component" value="plan")

        retry = %{proposal | "state" => recovery}
        recovered = html_response(submit(maker, retry), 200)
        assert recovered =~ "Proposal recorded."
        assert [%{id: id, operation_id: operation}] = decisions(case_id)
        assert operation == unseal!(proposal["state"])["operation"]
        assert operated(recovered) == [id]

        assert html_response(submit(maker, retry), 200) =~ "Proposal recorded."
        assert [%{id: ^id}] = decisions(case_id)
        assert [_] = evidence(case_id, :fixture_commercial_correction_proposed)
      end)
    after
      Process.delete(@answer_fault)
      Process.delete(PrivilegedAccessSeam)
    end
  end

  test "a malformed component with valid Finance state leaves bounded denial evidence" do
    with_case(fn %{g: g, maker: maker, case_id: case_id} ->
      body = html_response(open(maker, "finance", case_id, g.inspect, 0), 200)
      base = %{"intent" => "propose", "state" => form_state(body, "case-propose")}

      for component <- ["bundle", "excess", "", "plan "] do
        params = Map.merge(base, %{"grant_id" => g.propose, "component" => component})
        assert html_response(submit(maker, params), 409) =~ "Action not completed."
      end

      assert html_response(submit(maker, Map.put(base, "grant_id", g.propose)), 409) =~
               "Action not completed."

      assert decisions(case_id) == []
      assert [_, _, _, _, _] = denials = denials(maker.id)

      for denial <- denials do
        assert %{"operation" => "propose", "view" => "finance"} = denial
        assert denial["attempted_grant_id"] == g.propose
        assert Map.keys(denial) -- @denial_keys == []
      end
    end)
  after
    Process.delete(PrivilegedAccessSeam)
  end

  test "path aliases with empty segments never reach the operator controller" do
    with_case(fn %{g: g, maker: maker, case_id: case_id} ->
      body = html_response(open(maker, "finance", case_id, g.inspect, 0), 200)

      proposal = %{
        "intent" => "propose",
        "state" => form_state(body, "case-propose"),
        "grant_id" => g.propose,
        "component" => "plan"
      }

      refresh = %{"intent" => "refresh", "state" => form_state(body, "case-refresh")}

      # Control: the same request construction reaches the canonical path.
      control = request_as(maker, "POST", @path, refresh)
      assert html_response(control, 200) =~ "Finance view"
      assert get_resp_header(control, "cache-control") == ["no-store"]
      disclosures = evidence(case_id, :fixture_commercial_case_disclosed)

      aliases =
        for path <- [
              "/dev/operator/commercial-case/en/",
              "/dev/operator/commercial-case/af/",
              "//dev/operator/commercial-case/en",
              "/dev/operator//commercial-case/en",
              "/dev//operator/commercial-case/af",
              "/dev/operator/commercial-case//en"
            ],
            query <- ["", "?x=1"],
            do: path <> query

      for path <- aliases do
        assert response(request_as(maker, "GET", path), 404) == "", path

        for params <- [proposal, refresh] do
          assert response(request_as(maker, "POST", path, params), 404) == "", path
        end
      end

      assert decisions(case_id) == []
      assert evidence(case_id, :fixture_commercial_case_disclosed) == disclosures
      assert denials(maker.id) == []
    end)
  after
    Process.delete(PrivilegedAccessSeam)
  end

  test "two identical concurrent proposal operations commit one decision" do
    with_case(fn %{g: g, maker: maker, case_id: case_id} = c ->
      body = html_response(open(maker, "finance", case_id, g.inspect, 0), 200)
      request = proposal_request(c, :plan)
      refunds_before = refunds(case_id)
      test = self()
      scenario = Scenario.start()

      try do
        propose = fn ->
          case Commerce.propose_fixture_commercial_correction(
                 maker.credentials,
                 g.propose,
                 request
               ) do
            {:ok, %{id: id, state: state}} ->
              send(test, {:proposed, id})
              state

            {:error, :commercial_correction_unavailable} ->
              :conflict
          end
        end

        assert {:ok, %{outcomes: outcomes}} =
                 Concurrent.run(scenario, %{first: propose, second: propose}, timeout: 15_000)

        assert outcomes.first.backend_pid != outcomes.second.backend_pid
        assert Enum.all?(outcomes, fn {_, result} -> result.outcome in [:proposed, :conflict] end)
        assert Enum.any?(outcomes, fn {_, result} -> result.outcome == :proposed end)
      after
        Scenario.stop(scenario)
      end

      assert [%{id: id, operation_id: operation, state: :proposed}] = decisions(case_id)
      assert operation == request.operation_id
      returned = for _ <- 1..2, do: receive(do: ({:proposed, value} -> value), after: (0 -> nil))
      assert returned |> Enum.reject(&is_nil/1) |> Enum.uniq() == [id]
      assert [_] = evidence(case_id, :fixture_commercial_correction_proposed)
      assert refunds(case_id) == refunds_before

      after_body =
        html_response(
          submit(maker, %{"intent" => "refresh", "state" => form_state(body, "case-refresh")}),
          200
        )

      for component <- [:plan, :assessment] do
        assert right_of(after_body, component) == right_of(body, component)
      end
    end)
  after
    Process.delete(PrivilegedAccessSeam)
  end

  test "Chromium renders the Finance view in English and Afrikaans with keyboard focus and reflow" do
    with_case(fn %{g: g, maker: maker, case_id: case_id} ->
      Mix.Task.run("assets.build")
      clock = :atomics.new(1, [])

      {:ok, server} =
        Bandit.start_link(plug: {__MODULE__.BrowserEndpoint, clock}, ip: {127, 0, 0, 1}, port: 0)

      try do
        {:ok, {_, port}} = ThousandIsland.listener_info(server)

        for {locale, offset, expect} <- [
              {"en", 0,
               %{
                 title: "Commercial case",
                 view: "Finance view",
                 amount: "ZAR 349.00",
                 open: "1",
                 proposed:
                   "Proposal recorded. No money or right changes until an independent approval is applied."
               }},
              {"af", 30,
               %{
                 title: "Kommersiële saak",
                 view: "Finansiesiening",
                 amount: "ZAR 349,00",
                 open: "2",
                 proposed:
                   "Voorstel aangeteken. Geen geld of reg verander voordat 'n onafhanklike goedkeuring toegepas is nie."
               }}
            ] do
          timestamp = 1_800_000_000 + offset
          :atomics.put(clock, 1, timestamp)

          payload =
            Jason.encode!(%{
              mode: "commercial_case",
              locale: locale,
              port: port,
              email: P805.account!(maker.id).email,
              password: maker.password,
              case_id: case_id,
              grant_id: g.inspect,
              propose_grant: g.propose,
              code: NimbleTOTP.verification_code(maker.secret, time: timestamp),
              expect: expect
            })

          result =
            P805Browser.run_port(
              System.find_executable("node"),
              Path.expand("../../proof/p8_05_browser.mjs", __DIR__),
              payload
            )

          assert result["cleanup"]

          for check <- ~w(
                signed_in language start_keyboard start_reflow start_structure case_open
                case_reflow case_structure case_keyboard component_keyboard proposed
                result_reflow result_structure private_response
              ) do
            assert result["checks"][check] == true,
                   "Commercial case browser check failed (#{locale}): #{check}"
          end
        end

        assert [%{state: :proposed}, %{state: :proposed}] = decisions(case_id)
      after
        Supervisor.stop(server)
      end
    end)
  end

  test "the surface fails closed without CSRF, with a query, or outside a current Session" do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      assert html_response(get(operator_conn(fixture.actor), @path), 200) =~ "Open case"

      assert html_response(
               get(operator_conn(fixture.actor), "/dev/operator/commercial-case/af"),
               200
             ) =~ "Maak saak oop"

      assert post(operator_conn(fixture.actor), @path, %{"intent" => "refresh"}).status == 403
      assert response(get(operator_conn(fixture.actor), @path <> "?case_id=x"), 404) == ""
      assert response(get(build_conn(), @path), 404) == ""

      for path <- ["/dev/operator/commercial-case", "/dev/operator/commercial-case/de"] do
        assert get(operator_conn(fixture.actor), path).status == 404
      end

      denied = submit(fixture.actor, %{"intent" => "open", "view" => "finance"})
      assert html_response(denied, 403) =~ "Case unavailable."
      assert get_resp_header(denied, "cache-control") == ["no-store"]
      assert get_resp_header(denied, "referrer-policy") == ["no-referrer"]
      [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, denied.resp_body)
      assert csrf != ""

      Application.put_env(:new_you, :fp001_development_entry, false)
      assert response(get(operator_conn(fixture.actor), @path), 404) == ""
    end)
  end

  @tag :no_database
  test "the dispatcher rejects an unprotected POST before entering the controller" do
    conn =
      Plug.Test.conn(:post, @path)
      |> Plug.Test.init_test_session(%{})
      |> NewYouWeb.RegistrationBoundary.call([])

    assert conn.status == 403
  end

  defp payer_purchase_ids(payer_id) do
    NewYou.Commerce.Purchase
    |> Ash.Query.filter(payer_id == ^payer_id)
    |> Ash.read!(authorize?: false)
    |> MapSet.new(& &1.id)
  end

  defp checkout_effects(purchase_id) do
    for resource <- [
          NewYou.Commerce.VerifiedPayment,
          NewYou.Commerce.FixtureRefund,
          NewYou.Entitlements.PlanRight,
          NewYou.Commerce.PaymentConsequence
        ] do
      resource
      |> Ash.Query.filter(purchase_id == ^purchase_id)
      |> Ash.read!(authorize?: false)
      |> Enum.sort_by(& &1.id)
    end
  end

  # The recipient projection is right-only: no amount, payment or correction field.
  defp assert_recipient_view(view, purchase_id, rights) do
    assert Enum.sort(Map.keys(view)) == [:case_reference, :components, :right_status]
    assert view.case_reference == purchase_id
    assert Enum.sort(view.components) == [:assessment, :plan]
    assert view.right_status == rights
  end

  # `rights` maps each component to its one expected entitlement suffix. The
  # heading is the verified payment line and the rendered status messages are
  # exactly those right lines, so a premature, contradictory or stale line fails.
  defp assert_checkout_status(paid, rights, refunds \\ []) do
    for locale <- ["en", "af"] do
      paid
      |> checkout_status(locale)
      |> assert_status_page(locale, rights, refunds)
    end
  end

  defp checkout_status(paid, locale) do
    :get
    |> Plug.Test.conn("/checkout/#{locale}/status/#{paid.accepted.purchase_id}")
    |> Plug.Test.init_test_session(%{
      identity_session_id: paid.payer.credentials.session_id,
      identity_token: paid.payer.credentials.token
    })
    |> NewYouWeb.Endpoint.call([])
  end

  defp assert_status_page(conn, locale, rights, refunds) do
    assert conn.status == 200

    assert {:ok, receipt} =
             NewYouWeb.CheckoutCopy.fetch("commerce.payment.receipt.amount", locale, %{
               "active_price" => NewYouWeb.CheckoutCopy.amount(54_900, locale)
             })

    assert conn.resp_body =~ Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(receipt))

    document = LazyHTML.from_document(conn.resp_body)

    assert {:ok, verified} =
             NewYouWeb.CheckoutCopy.fetch("commerce.payment.reason.verified", locale)

    assert document |> LazyHTML.query("h1#checkout-status") |> LazyHTML.text() |> String.trim() ==
             verified

    section = document |> LazyHTML.query("section[aria-labelledby=checkout-refunds]")

    if refunds == [] do
      assert LazyHTML.text(section) == ""
      {:ok, title} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)
      refute conn.resp_body =~ title
    else
      assert {:ok, title} =
               NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.title", locale)

      assert section
             |> LazyHTML.query("h2#checkout-refunds")
             |> LazyHTML.text()
             |> String.trim() == title

      expected_refunds = expected_refund_lines(refunds, locale)

      assert Enum.map(LazyHTML.query(section, "p"), &String.trim(LazyHTML.text(&1))) ==
               expected_refunds
    end

    messages =
      document
      |> LazyHTML.query(~s([role="status"] p))
      |> Enum.map(&String.trim(LazyHTML.text(&1)))

    expected =
      for {component, suffix} <- Enum.sort(rights) do
        assert {:ok, message} =
                 NewYouWeb.CheckoutCopy.fetch(
                   "commerce.entitlement.#{component}.#{suffix}",
                   locale
                 )

        message
      end

    assert messages == expected

    for {component, suffix} <- rights do
      assert_one_right_line(messages, component, suffix, locale)
    end
  end

  defp expected_refund_lines(:unavailable, locale) do
    {:ok, line} = NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.unavailable", locale)
    [line]
  end

  defp expected_refund_lines(refunds, locale) do
    for {component, state, amount} <- refunds do
      {:ok, line} =
        NewYouWeb.CheckoutCopy.fetch("commerce.refund.#{component}.#{state}", locale, %{
          "refund_amount" => NewYouWeb.CheckoutCopy.amount(amount, locale)
        })

      line
    end
  end

  # Of every approved entitlement line for the component, only the expected
  # one renders.
  defp assert_one_right_line(messages, component, suffix, locale) do
    approved =
      for state <- ~w(available held lost suspended restored),
          {:ok, message} <-
            [NewYouWeb.CheckoutCopy.fetch("commerce.entitlement.#{component}.#{state}", locale)],
          into: %{},
          do: {state, message}

    assert Map.has_key?(approved, suffix)
    assert approved |> Map.values() |> Enum.uniq() |> length() == map_size(approved)

    assert Enum.filter(approved, fn {_, message} -> message in messages end) ==
             [{suffix, approved[suffix]}]
  end

  defp with_case(fun) do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      PaidFixtureBundle.with_paid_bundle(&grant_case(fixture, &1, fun))
    end)
  end

  defp grant_case(fixture, paid, fun) do
    case_id = paid.accepted.purchase_id
    payer = paid.payer.account_id

    publish!(:bundle, %{
      amount_minor: 56_900,
      plan_list_minor: 40_900,
      assessment_list_minor: 25_900
    })

    issuer = P813HoldFixture.factor_member()
    support = P813HoldFixture.factor_member()

    finance =
      Grants.approve(
        case_id,
        payer,
        issuer,
        fixture.approver,
        :approve_finance_commercial_grant
      )

    readers =
      Grants.approve(
        case_id,
        payer,
        issuer,
        fixture.approver,
        :approve_support_commercial_grant
      )

    Grants.step_up!(issuer)
    maker = fixture.actor
    checker = fixture.reviewer

    grant = fn subject, scope ->
      approval = if scope == :support_commercial_read, do: readers, else: finance
      Grants.issue!(issuer, approval, subject, scope).id
    end

    g = %{
      inspect: grant.(maker, :finance_inspect),
      propose: grant.(maker, :finance_correct_propose),
      self_approve: grant.(maker, :finance_correct_approve),
      apply: grant.(maker, :finance_correct_apply),
      reconcile: grant.(maker, :finance_reconcile),
      close: grant.(maker, :finance_close),
      check_inspect: grant.(checker, :finance_inspect),
      check: grant.(checker, :finance_correct_approve),
      support: grant.(support, :support_commercial_read)
    }

    assert :ok = Privacy.allow_fixture_commercial_case(payer, case_id)

    fun.(%{
      fixture: fixture,
      paid: paid,
      case_id: case_id,
      payer: payer,
      issuer: issuer,
      finance: finance,
      readers: readers,
      maker: maker,
      checker: checker,
      support: support,
      g: g,
      secrets:
        [maker.password, payer, paid.recipient.account_id, paid.payment.id] ++ Map.values(g)
    })
  end

  # Proposes the plan from a propose form and has the checker approve it.
  defp propose_and_approve(c, propose_state, offset) do
    before = Enum.map(decisions(c.case_id), & &1.id)

    assert html_response(
             submit(c.maker, %{
               "intent" => "propose",
               "state" => propose_state,
               "grant_id" => c.g.propose,
               "component" => "plan"
             }),
             200
           ) =~ "Proposal recorded."

    [id] = Enum.map(decisions(c.case_id), & &1.id) -- before

    assert html_response(
             submit(c.checker, %{
               "intent" => "approve",
               "state" => decision_state(c, id, offset, c.checker, c.g.check_inspect),
               "grant_id" => c.g.check
             }),
             200
           ) =~ "Approval recorded."

    assert %{state: :approved} = decision(id)
    id
  end

  # A fresh form state for one decision, or the propose form when id is nil.
  defp decision_state(c, id, offset, member \\ nil, grant \\ nil) do
    body =
      html_response(
        open(member || c.maker, "finance", c.case_id, grant || c.g.inspect, offset),
        200
      )

    if id,
      do: form_state(body, "case-apply-#{id}", "case-approve-#{id}"),
      else: form_state(body, "case-propose")
  end

  defp proposal_request(c, component) do
    %{
      purchase_id: c.case_id,
      payment_id: c.paid.payment.id,
      allocation: component,
      amount_minor: c.paid.accepted.terms.components[component].amount_minor,
      reason: :unused_component,
      operation_id: Ash.UUID.generate()
    }
  end

  defp unseal!(token) do
    {:ok, state} = Phoenix.Token.decrypt(@endpoint, @salt, token, max_age: 300)
    state
  end

  defp refund!(id), do: Ash.get!(FixtureRefund, id, authorize?: false)

  # Both components are corrected and applied: each refund is owed while the
  # access still shows the original rights.
  defp with_applied_components(fun) do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      PaidFixtureBundle.with_checkout_bundle("en", &apply_components(fixture, &1, fun))
    end)
  end

  defp apply_components(fixture, paid, fun) do
    grant_case(fixture, paid, fn c ->
      html_response(open(c.maker, "finance", c.case_id, c.g.inspect, 0), 200)

      ids = Enum.map([:plan, :assessment], &propose(c, &1))

      html_response(open(c.checker, "finance", c.case_id, c.g.check_inspect, 30), 200)

      Enum.each(ids, &approve_and_apply(c, &1))

      [plan, assessment] = Enum.map(ids, &decision/1)
      fun.(paid, %{plan: plan, assessment: assessment})
    end)
  end

  defp propose(c, component) do
    assert {:ok, %{id: id}} =
             Commerce.propose_fixture_commercial_correction(
               c.maker.credentials,
               c.g.propose,
               proposal_request(c, component)
             )

    id
  end

  defp approve_and_apply(c, id) do
    assert {:ok, %{state: :approved}} =
             Commerce.review_fixture_commercial_correction(
               c.checker.credentials,
               c.g.check,
               id,
               :approve
             )

    assert {:ok, %{state: :applied}} =
             Commerce.apply_fixture_commercial_correction(
               c.maker.credentials,
               c.g.apply,
               id
             )
  end

  defp status_conn(paid, locale) do
    :get
    |> Plug.Test.conn("/checkout/#{locale}/status/#{paid.accepted.purchase_id}")
    |> Plug.Test.init_test_session(%{
      identity_session_id: paid.payer.credentials.session_id,
      identity_token: paid.payer.credentials.token
    })
    |> NewYouWeb.Endpoint.call([])
  end

  # Degraded status: the refund section shows only the approved unavailable
  # line, and the access lines come from the reads taken after the gap.
  defp assert_degraded_status(paid, rights) do
    conn = status_conn(paid, "en")
    assert conn.status == 200

    document = LazyHTML.from_document(conn.resp_body)

    assert {:ok, unavailable} =
             NewYouWeb.CheckoutCopy.fetch("commerce.refund.history.unavailable", "en")

    section_lines =
      document
      |> LazyHTML.query("section[aria-labelledby=checkout-refunds] p")
      |> Enum.map(&String.trim(LazyHTML.text(&1)))

    status_lines =
      document
      |> LazyHTML.query(~s([role="status"] p))
      |> Enum.map(&String.trim(LazyHTML.text(&1)))

    assert section_lines == [unavailable]
    assert status_lines == right_messages(rights, "en")
  end

  defp right_messages(rights, locale) do
    for {component, suffix} <- Enum.sort(rights) do
      assert {:ok, message} =
               NewYouWeb.CheckoutCopy.fetch("commerce.entitlement.#{component}.#{suffix}", locale)

      message
    end
  end

  # Sends the request as Bandit would present it: Plug keeps the raw
  # request_path and drops empty segments from path_info.
  defp request_as(member, method, raw, params \\ %{}) do
    _ = Plug.CSRFProtection.get_csrf_token()
    csrf_state = Plug.CSRFProtection.dump_state()
    [path | query] = String.split(raw, "?", parts: 2)

    params =
      if method == "POST",
        do: Map.put(params, "_csrf_token", Plug.CSRFProtection.get_csrf_token()),
        else: params

    member
    |> operator_conn()
    |> Plug.Test.init_test_session(%{"_csrf_token" => csrf_state})
    |> Plug.Adapters.Test.Conn.conn(method, @path, params)
    |> Map.merge(%{
      request_path: path,
      path_info: for(segment <- String.split(path, "/"), segment != "", do: segment),
      query_string: List.first(query, "")
    })
    |> put_private(:phoenix_recycled, true)
    |> @endpoint.call(@endpoint.init([]))
  end

  defp listed(body) do
    ~r/<article[^>]*id="case-decision-([0-9a-f-]{36})"/
    |> Regex.scan(body)
    |> Enum.map(fn [_, id] -> id end)
  end

  defp facts(body, id) do
    Map.new(~w(status refund consequence closure)a, &{&1, decision_fact(body, id, "#{&1}")})
  end

  defp reseal(member, token, opts) do
    {:ok, state} = Phoenix.Token.decrypt(@endpoint, @salt, token, max_age: 300)
    assert state["session"] == member.credentials.session_id
    Phoenix.Token.encrypt(@endpoint, @salt, state, opts)
  end

  defp lapse_grant(id) do
    NewYou.Repo.query!(
      "UPDATE identity_grants SET expires_at = starts_at + interval '1 microsecond' WHERE id = $1",
      [Ecto.UUID.dump!(id)]
    )
  end

  defp expire_step_up(member) do
    NewYou.Repo.query!(
      "UPDATE sessions SET step_up_expires_at = now() - interval '1 second' WHERE id = $1",
      [Ecto.UUID.dump!(member.credentials.session_id)]
    )
  end

  # Report any query telemetry that carries parameters or rows from this process.
  # Oban's insert notifier bypasses Repo options; its payload is only queue names.
  @oban_insert_notice "SELECT pg_notify($1, payload) FROM json_array_elements_text($2::json) AS payload"

  defp observe_queries do
    handler = {__MODULE__, make_ref()}
    test = self()

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :repo, :query],
        fn _, _, metadata, _ ->
          payload? =
            metadata.query != @oban_insert_notice and
              (metadata.params not in [[], nil] or
                 match?({:ok, %{rows: [_ | _]}}, metadata.result))

          if self() == test and payload?, do: send(test, {:payload_query, metadata.query})
        end,
        nil
      )

    handler
  end

  defp open(member, view, case_id, grant_id, offset, locale \\ "en") do
    timestamp = 1_800_000_000 + offset
    Process.put(PrivilegedAccessSeam, timestamp)

    submit(
      member,
      %{
        "intent" => "open",
        "view" => view,
        "case_id" => case_id,
        "grant_id" => grant_id,
        "password" => member.password,
        "code" => NimbleTOTP.verification_code(member.secret, time: timestamp)
      },
      locale
    )
  end

  defp submit(member, params, locale \\ "en") do
    _ = Plug.CSRFProtection.get_csrf_token()
    csrf_state = Plug.CSRFProtection.dump_state()
    conn = Plug.Test.init_test_session(operator_conn(member), %{"_csrf_token" => csrf_state})

    post(
      conn,
      "/dev/operator/commercial-case/" <> locale,
      Map.put(params, "_csrf_token", Plug.CSRFProtection.get_csrf_token())
    )
  end

  defp operator_conn(member) do
    build_conn()
    |> put_private(:plug_skip_csrf_protection, false)
    |> Plug.Test.init_test_session(%{
      identity_session_id: member.credentials.session_id,
      identity_token: member.credentials.token
    })
  end

  defp form_state(body, id, fallback \\ nil) do
    case Regex.run(~r/<form[^>]*id="#{id}"[^>]*>.*?name="state" value="([^"]+)"/s, body) do
      [_, state] -> state
      nil when is_binary(fallback) -> form_state(body, fallback)
    end
  end

  defp status_of(body, id) do
    [_, text] = Regex.run(~r/id="#{id}"[^>]*>\s*([^<]*?)\s*</, body)
    text
  end

  defp decision_status(body, id), do: decision_fact(body, id, "status")

  defp decision_fact(body, id, fact) do
    [_, article] = Regex.run(~r/id="case-decision-#{id}"(.*?)<\/article>/s, body)

    case Regex.run(~r/class="case-decision-#{fact}">\s*([^<]*?)\s*</s, article) do
      [_, text] -> text
      nil -> nil
    end
  end

  defp selection_of(body, id) do
    [_, article] = Regex.run(~r/id="case-decision-#{id}"(.*?)<\/article>/s, body)

    case Regex.run(~r/case-decision-selection[^"]*">\s*([^<]*?)\s*</s, article) do
      [_, text] -> text
      nil -> nil
    end
  end

  defp refunds(case_id) do
    FixtureRefund
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(&Map.take(&1, [:id, :state, :acknowledged_at]))
    |> Enum.sort()
  end

  # Decisions marked as the target of the reported action.
  defp operated(body) do
    ~r/<article[^>]*id="case-decision-([0-9a-f-]{36})"[^>]*aria-current="true"/
    |> Regex.scan(body)
    |> Enum.map(fn [_, id] -> id end)
  end

  defp right_of(body, component) do
    [_, text] =
      Regex.run(~r/id="case-component-#{component}".*?<td>\s*([^<]*?)\s*<\/td>\s*<\/tr>/s, body)

    text
  end

  defp refute_secrets(body, secrets) do
    for secret <- secrets, do: refute(body =~ secret)
  end

  defp decisions(case_id) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> Ash.Query.sort(id: :desc)
    |> Ash.read!(authorize?: false)
  end

  defp decision(id), do: Ash.get!(FixtureCommercialDecision, id, authorize?: false)

  # Exercise the actual renderer without changing the response or submitting
  # a credential. Replacements exist only in inert comparison copies; the
  # original response and all later operations/assertions remain untouched.
  defp assert_rendered_marker_controls(body) do
    document = LazyHTML.from_document(body)

    # The operator page intentionally disables the browser root layout and
    # renders the self-contained auth shell. Its tokens are in POST forms.
    unless document |> LazyHTML.query("head > meta[name=csrf-token]") |> LazyHTML.tag() == [] do
      flunk("operator status unexpectedly rendered root token metadata")
    end

    Enum.each(rendered_marker_specs(), fn spec ->
      assert_rendered_marker_control(body, document, spec)
    end)
  end

  defp assert_rendered_meta_marker_control(body) do
    assert_rendered_marker_control(
      body,
      LazyHTML.from_document(body),
      {:csrf, "head > meta[name=csrf-token]", "content", ~s(name="csrf-token" content="), 1}
    )
  end

  defp rendered_marker_specs do
    [
      {:csrf,
       "form#case-refresh > input[name=_csrf_token], form#case-language > input[name=_csrf_token]",
       "value", ~s(name="_csrf_token" type="hidden" hidden value="), 2},
      {:state, "form#case-refresh > input[name=state], form#case-language > input[name=state]",
       "value", ~s(type="hidden" name="state" value="), 2}
    ]
  end

  defp assert_rendered_marker_control(body, document, {kind, selector, attr, prefix, count}) do
    values = document |> LazyHTML.query(selector) |> LazyHTML.attribute(attr)

    unless length(values) == count and Enum.all?(values, &rendered_opaque_shape?(kind, &1)) do
      flunk("expected exact rendered opaque marker control fields are unavailable")
    end

    copy = replace_rendered_control_values(body, values, prefix, inert_marker_value(kind))

    unless String.contains?(copy, "ZAR") and not CommercialCurrencyMarker.present?(copy) do
      flunk("rendered opaque marker comparison control did not distinguish the inert value")
    end

    assert_nonopaque_marker_controls(copy)
  end

  defp inert_marker_value(:csrf), do: "ZAR" <> String.duplicate("A", 53)
  defp inert_marker_value(:state), do: "XCP.ZAR" <> String.duplicate("A", 57)

  defp assert_nonopaque_marker_controls(copy) do
    for extra <- ["<p>ZAR</p>", ~s(<p data-diagnostic="ZAR">status</p>)] do
      negative = String.replace(copy, "</body>", extra <> "</body>", global: false)

      unless negative != copy and CommercialCurrencyMarker.present?(negative) do
        flunk("rendered marker comparison control accepted a nonopaque occurrence")
      end
    end
  end

  defp replace_rendered_control_values(body, values, prefix, synthetic) do
    Enum.reduce(Enum.frequencies(values), body, fn {value, count}, copy ->
      original = prefix <> value <> ~s(")
      replacement = prefix <> synthetic <> ~s(")

      unless length(:binary.matches(copy, original)) == count do
        flunk("exact serialized marker control field inventory did not match")
      end

      String.replace(copy, original, replacement)
    end)
  end

  defp rendered_opaque_shape?(:csrf, value), do: Regex.match?(~r/\A[A-Za-z0-9_-]{56}\z/, value)

  defp rendered_opaque_shape?(:state, "XCP." <> encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, bytes} when byte_size(bytes) > 40 ->
        Base.url_encode64(bytes, padding: false) == encoded

      _ ->
        false
    end
  end

  defp rendered_opaque_shape?(_, _), do: false

  defp disclosure_records(case_id) do
    EvidenceObligation
    |> Ash.Query.filter(
      case_id == ^case_id and evidence_type == :fixture_commercial_case_disclosed
    )
    |> Ash.read!(authorize?: false)
    |> Enum.map(
      &Map.take(&1, [
        :id,
        :source_operation_id,
        :source_occurred_at,
        :evidence_type,
        :actor_id,
        :target_id,
        :case_id,
        :grant_id,
        :session_id,
        :reason_code,
        :admission_id,
        :outcome,
        :commercial_context
      ])
    )
    |> Enum.sort_by(& &1.id)
  end

  defp assert_disclosures_unchanged(before, case_id) do
    unless disclosure_records(case_id) == before do
      flunk("status response changed disclosure evidence")
    end
  end

  defp assert_only_support_admission(before, case_id, actor_id, target_id, grant_id) do
    current = disclosure_records(case_id)

    expected_context = %{
      "operation" => "read",
      "view" => "support",
      "purpose" => "commercial_case",
      "policy" => "fp002_v040"
    }

    case {before -- current, current -- before} do
      {[],
       [
         %{
           evidence_type: :fixture_commercial_case_disclosed,
           actor_id: ^actor_id,
           target_id: ^target_id,
           case_id: ^case_id,
           grant_id: ^grant_id,
           outcome: :succeeded,
           commercial_context: ^expected_context
         }
       ]} ->
        :ok

      _ ->
        flunk("status-only Support read did not preserve the exact authorized admission")
    end
  end

  defp evidence(case_id, type) do
    EvidenceObligation
    |> Ash.Query.filter(case_id == ^case_id and evidence_type == ^type)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
    |> Enum.sort()
  end

  defp denials(actor_id) do
    EvidenceObligation
    |> Ash.Query.filter(
      actor_id == ^actor_id and evidence_type == :fixture_commercial_privileged_denied
    )
    |> Ash.Query.sort(source_occurred_at: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.commercial_context)
  end

  defmodule BrowserEndpoint do
    @moduledoc false
    @behaviour Plug

    def init(clock), do: clock

    # The authenticator seam applies only to this endpoint's request process.
    def call(
          %{method: "POST", path_info: ["dev", "operator", "commercial-case", _]} = conn,
          clock
        ) do
      Process.put(PrivilegedAccessSeam, :atomics.get(clock, 1))
      SignInJourney.Endpoint.call(conn, [])
    after
      Process.delete(PrivilegedAccessSeam)
    end

    def call(conn, _clock), do: SignInJourney.Endpoint.call(conn, [])
  end
end
