defmodule NewYou.Commerce.AssessmentAdmissionTest do
  use ExUnit.Case, async: false

  alias NewYou.{Entitlements, Temperament}
  alias NewYou.Commerce.{AssessmentAdmission, AssessmentAdmissions, OfferAdmission, PurchaseQuote}
  alias NewYou.Proof.P805
  import NewYou.Commerce.OfferFixtures

  test "available, held and released ordinary credits block Assessment and bundle but leave Plan independent" do
    P805.with_fixture(fn ->
      payer = verified_party()
      recipient = verified_party()
      plan = publish!(:plan)
      publish!(:assessment)
      publish!(:bundle)
      credit_id = uuid()
      assert {:ok, available} = set_credit(recipient, :available_unused, %{credit_id: credit_id})
      assert {:ok, _} = set_delivery(recipient, :none)

      assert {:error, :assessment_unavailable} = buy(payer, recipient, :assessment)

      assert {:error, {:assessment_unavailable, %{product: :plan, price_version: version}}} =
               buy(payer, recipient, :bundle)

      assert version == plan.price_version

      assert {:ok, held} =
               set_credit(recipient, :held_unconsumed, %{
                 credit_id: credit_id,
                 prior_evidence_id: available.evidence_id,
                 premium_state: :available_unused
               })

      assert {:error, :assessment_unavailable} = buy(payer, recipient, :assessment)

      assert {:ok, %{terms: %{components: %{plan: _} = components}}} =
               buy(payer, recipient, :plan)

      refute Map.has_key?(components, :assessment)

      assert {:ok, released} =
               set_credit(recipient, :available_unused, %{
                 credit_id: credit_id,
                 prior_evidence_id: held.evidence_id,
                 premium_state: :available_unused
               })

      assert released.credit_id == credit_id

      assert {:error, {:assessment_unavailable, %{product: :plan}}} =
               buy(payer, recipient, :bundle)

      assert {:error, :credit_evidence_unavailable} =
               set_credit(recipient, :none, %{prior_evidence_id: available.evidence_id})
    end)
  end

  test "missing source facts are reconcilable, and only a successful delivery sets the annual anchor" do
    P805.with_fixture(fn ->
      recipient = verified_party()
      payer = verified_party()
      publish!(:assessment)
      publish!(:bundle)
      publish!(:plan)
      authority = parties(payer, recipient)
      offered = quote!(authority, :assessment)

      assert {:error, :assessment_unavailable} =
               OfferAdmission.accept(authority, acceptance(offered))

      assert %{state: :reconciling, decision: :credit_evidence_unavailable} =
               Ash.get!(PurchaseQuote, offered.quote_id, authorize?: false)

      assert {:ok, _} =
               set_credit(recipient, :consumed, %{
                 credit_id: uuid(),
                 premium_state: :available_unused
               })

      assert {:error, :assessment_unavailable} =
               OfferAdmission.accept(authority, acceptance(offered))

      assert %{state: :reconciling, decision: :delivery_evidence_unavailable} =
               Ash.get!(PurchaseQuote, offered.quote_id, authorize?: false)

      assert {:ok, _} = buy(payer, recipient, :plan)

      assert {:ok, absent} = set_delivery(recipient, :none)

      assert {:error, :assessment_unavailable} =
               OfferAdmission.accept(authority, acceptance(offered))

      assert %{state: :reconciling, decision: :delivery_evidence_unavailable} =
               Ash.get!(PurchaseQuote, offered.quote_id, authorize?: false)

      assert {:ok, _} =
               set_delivery(recipient, :successful, %{
                 prior_evidence_id: absent.evidence_id,
                 successful_at: DateTime.add(DateTime.utc_now(), -1, :day)
               })

      assert {:error, :assessment_unavailable} =
               OfferAdmission.accept(authority, acceptance(offered))

      assert %{state: :rejected, decision: :annual_interval} =
               Ash.get!(PurchaseQuote, offered.quote_id, authorize?: false)

      older = verified_party()

      assert {:ok, _} =
               set_credit(older, :consumed, %{credit_id: uuid(), premium_state: :available_unused})

      assert {:ok, _} =
               set_delivery(older, :successful, %{
                 successful_at: ~U[2022-06-01 12:00:00Z]
               })

      Process.put({AssessmentAdmissions, :clock}, ~U[2023-06-01 12:00:00Z])
      assert {:ok, _} = buy(payer, older, :bundle)
    end)
  end

  for {name, previous, anniversary} <- [
        {"March 1 local across leap year", ~U[2023-02-28 22:30:00Z], ~U[2024-02-29 22:30:00Z]},
        {"February 29 local clamped to February 28", ~U[2024-02-28 22:30:00Z],
         ~U[2025-02-27 22:30:00Z]},
        {"ordinary date", ~U[2024-07-09 11:02:03.123456Z], ~U[2025-07-09 11:02:03.123456Z]}
      ] do
    test "Johannesburg anniversary: #{name}" do
      P805.with_fixture(fn ->
        payer = verified_party()
        plan = publish!(:plan)
        publish!(:assessment)
        publish!(:bundle)

        for product <- [:assessment, :bundle], offset <- [-1, 0, 1] do
          recipient = verified_party()

          assert {:ok, _} =
                   set_credit(recipient, :closed, %{
                     credit_id: uuid(),
                     premium_state: :available_unused
                   })

          assert {:ok, _} =
                   set_delivery(recipient, :successful, %{
                     successful_at: unquote(Macro.escape(previous))
                   })

          authority = parties(payer, recipient)
          quote = quote!(authority, product)
          request = acceptance(quote)
          now = DateTime.add(unquote(Macro.escape(anniversary)), offset, :microsecond)
          Process.put({AssessmentAdmissions, :clock}, now)

          assert_admission(offset, product, plan, authority, request)
        end
      end)
    end
  end

  defp assert_admission(-1, product, plan, authority, request) do
    expected =
      case product do
        :assessment -> :assessment_unavailable
        :bundle -> {:assessment_unavailable, %{product: :plan, price_version: plan.price_version}}
      end

    assert {:error, ^expected} = OfferAdmission.accept(authority, request)

    assert %{state: :rejected, decision: :annual_interval} =
             Ash.get!(PurchaseQuote, request.quote_id, authorize?: false)
  end

  defp assert_admission(offset, _product, _plan, authority, request) when offset >= 0 do
    assert {:ok, accepted} = OfferAdmission.accept(authority, request)
    assert {:ok, ^accepted} = OfferAdmission.accept(authority, request)

    assert %{state: :pending} =
             Ash.get!(AssessmentAdmission, accepted.purchase_id, authorize?: false)
  end

  test "new owner history participates in Identity's empty-scope reconciliation guard" do
    P805.with_fixture(fn ->
      candidate = verified_party()
      survivor = verified_party()
      first = candidate.account_id
      second = survivor.account_id

      assert {:ok, %{"policy" => "empty_entitlements_scope"}} =
               Entitlements.review_identity_reconciliation(first, second)

      assert {:ok, %{"policy" => "empty_temperament_scope"}} =
               Temperament.review_identity_reconciliation(first, second)

      assert {:ok, _} = set_credit(candidate, :none)

      assert {:error, :entitlements_scope_unavailable} =
               Entitlements.review_identity_reconciliation(first, second)

      assert {:ok, _} = set_delivery(survivor, :none)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(first, second)
    end)
  end

  defp buy(payer, recipient, product) do
    authority = parties(payer, recipient)
    offered = quote!(authority, product)
    OfferAdmission.accept(authority, acceptance(offered))
  end
end
