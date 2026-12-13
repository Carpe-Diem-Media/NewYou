defmodule NewYou.Commerce.PricingTest do
  use ExUnit.Case, async: false

  alias NewYou.Commerce.OfferCatalogue, as: Catalogue
  alias NewYou.Commerce.{OfferAdmission, OfferFixtures}

  @bundle %{
    "product" => "bundle",
    "currency" => "ZAR",
    "plan_list_minor" => "101",
    "assessment_list_minor" => "200",
    "plan_discount_minor" => "1",
    "assessment_discount_minor" => "0",
    "amount_minor" => "300"
  }

  test "invalid amounts and incomplete splits never change the effective offer" do
    NewYou.Proof.P805.with_fixture(fn ->
      session = NewYou.PricingFixtures.operator()

      assert {:error, :invalid_allocation} =
               Catalogue.draft(session, %{@bundle | "amount_minor" => "301"}, uuid())

      assert {:error, :invalid_discount} =
               Catalogue.draft(session, %{@bundle | "plan_discount_minor" => "101"}, uuid())

      for change <- [
            %{"currency" => "USD"},
            %{"assessment_list_minor" => nil},
            %{"amount_minor" => "-1"},
            %{"amount_minor" => "1.5"},
            %{"approval_id" => uuid()}
          ] do
        assert {:error, :invalid_terms} =
                 Catalogue.draft(session, Map.merge(@bundle, change), uuid())
      end

      assert {:error, :offer_unavailable} = Catalogue.effective(:bundle)

      assert {:ok, %{amount_minor: 1}} =
               Catalogue.draft(
                 session,
                 %{
                   @bundle
                   | "product" => "plan",
                     "assessment_list_minor" => "0",
                     "plan_list_minor" => "2",
                     "amount_minor" => "1"
                 },
                 uuid()
               )
    end)
  end

  test "same total replacement needs fresh split evidence and preserves the withdrawn chain" do
    NewYou.Proof.P805.with_fixture(fn ->
      session = NewYou.PricingFixtures.operator()
      request = uuid()
      assert {:ok, first} = Catalogue.draft(session, @bundle, request)
      assert {:ok, replay} = Catalogue.draft(session, @bundle, request)
      assert first.id == replay.id
      changed = %{@bundle | "plan_discount_minor" => "0", "assessment_discount_minor" => "1"}
      assert {:error, _} = Catalogue.draft(session, changed, request)
      assert {:error, _} = Catalogue.publish(session, first.id, nil, uuid())
      assert {:ok, _} = Catalogue.approve_allocation(session, first.id, uuid())
      assert {:ok, active} = Catalogue.publish(session, first.id, nil, uuid())
      assert active.approval_id != active.allocation_approval_id
      assert active.disclosure_en_id != active.disclosure_af_id
      payer = OfferFixtures.verified_party()
      OfferFixtures.establish_clear_eligibility(payer)
      parties = OfferFixtures.parties(payer, payer)
      quote = OfferFixtures.quote!(parties, :bundle)
      assert {:ok, second} = Catalogue.draft(session, changed, uuid())

      assert {:error, _} =
               Catalogue.approve_allocation(session, second.id, active.allocation_approval_id)

      assert {:error, _} = Catalogue.publish(session, second.id, first.id, uuid())
      assert {:ok, _} = Catalogue.approve_allocation(session, second.id, uuid())
      assert {:error, :stale} = Catalogue.publish(session, second.id, nil, uuid())
      assert {:ok, replacement} = Catalogue.publish(session, second.id, first.id, uuid())
      assert replacement.promotion_version != active.promotion_version
      assert replacement.allocation_version != active.allocation_version
      assert replacement.amount_minor == active.amount_minor

      assert {:error, :stale_quote} =
               OfferAdmission.accept(parties, OfferFixtures.acceptance(quote))

      assert {:ok, %{state: :withdrawn}} = Catalogue.withdraw(session, second.id, uuid())
      assert {:error, _} = Catalogue.publish(session, first.id, nil, uuid())
      assert {:error, :offer_unavailable} = Catalogue.effective(:bundle)
      assert {:ok, history} = Catalogue.history(session)
      assert Enum.find(history, &(&1.id == first.id)).state == :superseded
      assert Enum.find(history, &(&1.id == second.id)).state == :withdrawn
    end)
  end

  test "independent publishers race withdrawal and acceptance against one predecessor" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()
      other = NewYou.PricingFixtures.operator()

      attrs = %{
        @bundle
        | "product" => "plan",
          "assessment_list_minor" => "0",
          "amount_minor" => "100"
      }

      {:ok, first} = Catalogue.draft(session, attrs, uuid())
      {:ok, _} = Catalogue.publish(session, first.id, nil, uuid())
      {:ok, second} = Catalogue.draft(session, attrs, uuid())
      {:ok, third} = Catalogue.draft(other, attrs, uuid())
      payer = OfferFixtures.verified_party()
      parties = OfferFixtures.parties(payer, payer)
      quote = OfferFixtures.quote!(parties, :plan)
      acceptance = OfferFixtures.acceptance(quote)
      scenario = NewYou.Proof.Scenario.start()

      try do
        assert {:ok, %{outcomes: results}} =
                 NewYou.Proof.Concurrent.run(
                   scenario,
                   %{
                     a: fn ->
                       decision(Catalogue.publish(session, second.id, first.id, uuid()))
                     end,
                     b: fn -> decision(Catalogue.publish(other, third.id, first.id, uuid())) end,
                     c: fn -> decision(Catalogue.withdraw(session, first.id, uuid())) end,
                     accept: fn ->
                       decision(OfferAdmission.accept(parties, acceptance))
                     end
                   },
                   timeout: 15_000
                 )

        assert length(Enum.uniq_by(Map.values(results), & &1.backend_pid)) == 4

        assert Enum.sort(for key <- [:a, :b, :c], do: results[key].outcome) == [
                 :ok,
                 :stale,
                 :stale
               ]

        assert results.accept.outcome in [:ok, :stale_quote]
        {:ok, history} = Catalogue.history(session)

        assert Enum.count(history, &(&1.product == :plan and &1.state == :approved)) ==
                 if(results.c.outcome == :ok, do: 0, else: 1)
      after
        NewYou.Proof.Scenario.stop(scenario)
      end
    end)
  end

  test "a missing split grant and lost step-up fail closed without exposing history" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator([:pricing_allocation_approve])
      {:ok, draft} = Catalogue.draft(session, @bundle, uuid())
      assert {:error, :forbidden} = Catalogue.approve_allocation(session, draft.id, uuid())
      assert {:error, :allocation_required} = Catalogue.publish(session, draft.id, nil, uuid())
      assert {:ok, []} = Ash.read(NewYou.Commerce.AllocationApproval, authorize?: true)
      assert {:ok, []} = Ash.read(NewYou.Commerce.OfferVersion, authorize?: true)
      record = Ash.get!(NewYou.Identity.Session, session.session_id, authorize?: false)
      Ash.update!(record, %{}, action: :clear_step_up, authorize?: false)
      assert {:error, :forbidden} = Catalogue.history(session)
      assert {:error, :forbidden} = Catalogue.draft(session, @bundle, uuid())
    end)
  end

  test "a lost publication outcome recovers after BEAM restart and replays once" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, draft} = Catalogue.draft(session, @bundle, uuid())
      {:ok, _} = Catalogue.approve_allocation(session, draft.id, uuid())
      request = uuid()
      Process.put({NewYou.Audit.Pricing, :outcome_checkpoint}, :fail)

      assert {:error, :evidence_outcome_unavailable} =
               Catalogue.publish(session, draft.id, nil, request)

      Process.delete({NewYou.Audit.Pricing, :outcome_checkpoint})
      assert {:ok, %{offer_id: id}} = Catalogue.effective(:bundle)
      assert id == draft.id

      {program, args} =
        NewYou.Proof.FreshMix.command([
          "run",
          "--no-compile",
          "test/proof/well211_pricing_restart.exs"
        ])

      assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
               NewYou.Proof.P815Port.run(program, args, request, 60_000)

      assert {:ok, %{id: ^id, approval_id: ^request}} =
               Catalogue.publish(session, id, nil, request)

      assert {:error, _} = Catalogue.withdraw(session, id, request)
    end)
  end

  defp decision({:ok, _}), do: :ok
  defp decision({:error, reason}), do: reason

  defp uuid, do: Ecto.UUID.generate()
end
