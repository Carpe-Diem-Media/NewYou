defmodule NewYou.Commerce.FixtureCommercialCasesTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures

  alias NewYou.{Commerce, Identity, Privacy}
  alias NewYou.Audit.EvidenceObligation
  alias NewYou.Commerce.OfferAdmission
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Proof.P813HoldFixture

  require Ash.Query

  test "Support can read an assigned, purpose-authorised case with a restricted field set" do
    P813HoldFixture.with_fixture(fn fixture ->
      {accepted, payer, recipient} = accepted_plan()
      case_id = accepted.purchase_id
      grant = issue(fixture, case_id, payer.account_id, :support_commercial_read)

      assert {:ok, :ok} = P813HoldFixture.step_up(fixture.actor, :commercial_case)
      credentials = fixture.actor.credentials
      support_view = {:support, grant.id}
      denied = {:error, :commercial_case_unavailable}

      assert function_exported?(Commerce, :read_fixture_commercial_case, 3)

      assert denied == Commerce.read_fixture_commercial_case(credentials, case_id, support_view)
      assert :ok = Privacy.allow_fixture_commercial_case(payer.account_id, case_id)

      NewYou.Proof.P805.with_rejected_insert("evidence_obligations", fn reached? ->
        assert denied == Commerce.read_fixture_commercial_case(credentials, case_id, support_view)
        assert reached?.()
      end)

      assert {:ok, projection} =
               Commerce.read_fixture_commercial_case(credentials, case_id, support_view)

      assert projection == %{
               case_reference: case_id,
               product: :plan,
               components: [:plan],
               commercial_status: :accepted,
               correction_status: :none,
               right_status: %{}
             }

      assert {:ok, operator_projection} =
               Commerce.read_fixture_operator_case(credentials, case_id, support_view)

      assert operator_projection.operator_mutation_allowed? == false
      assert operator_projection.operator_provider_backed? == false
      assert NewYouWeb.CommercialCaseHTML.t(:read_only, "en") == "This case is read-only."

      assert denied == Commerce.read_fixture_commercial_case(credentials, uuid(), support_view)

      assert denied ==
               Commerce.read_fixture_commercial_case(recipient.credentials, case_id, support_view)

      assert denied ==
               Commerce.read_fixture_commercial_case(credentials, case_id, {:finance, grant.id})

      finance_grant = issue(fixture, case_id, payer.account_id, :finance_inspect)

      assert {:ok, finance} =
               Commerce.read_fixture_commercial_case(
                 credentials,
                 case_id,
                 {:finance, finance_grant.id}
               )

      assert finance.payer_id == payer.account_id
      assert finance.recipient_id == recipient.account_id
      assert finance.accepted_allocation == accepted.terms.components
      assert finance.outstanding_amount_minor == 0
      refute Map.has_key?(projection, :payer_id)
      refute Map.has_key?(projection, :accepted_allocation)

      assert {:ok, %{amount_minor: amount, currency: "ZAR"}} =
               Commerce.read_fixture_commercial_case(payer.credentials, case_id, :payer)

      assert amount == accepted.terms.amount_minor

      assert {:ok, %{components: [:plan], right_status: %{}} = recipient_view} =
               Commerce.read_fixture_commercial_case(recipient.credentials, case_id, :recipient)

      refute Map.has_key?(recipient_view, :amount_minor)

      assert denied ==
               Commerce.read_fixture_commercial_case(recipient.credentials, case_id, :payer)

      disclosures =
        EvidenceObligation
        |> Ash.Query.filter(
          case_id == ^case_id and evidence_type == :fixture_commercial_case_disclosed
        )
        |> Ash.read!(authorize?: false)

      assert Enum.sort(Enum.map(disclosures, & &1.commercial_context["view"])) ==
               ~w(finance payer recipient support support)

      assert Enum.all?(disclosures, fn row ->
               row.commercial_context == %{
                 "operation" => "read",
                 "view" => row.commercial_context["view"],
                 "policy" => "fp002_v040",
                 "purpose" => "commercial_case"
               }
             end)

      assert :ok = Privacy.withdraw_fixture_commercial_case(payer.account_id, case_id)
      assert denied == Commerce.read_fixture_commercial_case(credentials, case_id, support_view)
    end)
  end

  defp accepted_plan do
    payer = verified_party()
    recipient = verified_party()
    publish!(:plan)
    authority = parties(payer, recipient)
    quote = quote!(authority, :plan)
    {:ok, accepted} = OfferAdmission.accept(authority, acceptance(quote))
    {accepted, payer, recipient}
  end

  defp issue(fixture, case_id, target, scope) do
    approval_scope =
      if scope == :support_commercial_read,
        do: :approve_support_commercial_grant,
        else: :approve_finance_commercial_grant

    now = DateTime.utc_now()

    approver =
      Ash.create!(
        IdentityGrant,
        %{
          role: :commercial_grant_approver,
          scope: approval_scope,
          commercial_case_id: case_id,
          subject_account_id: fixture.reviewer.id,
          target_account_id: target,
          approver_account_id: fixture.actor.id,
          reason_code: :security_review,
          starts_at: now,
          expires_at: DateTime.add(now, 600, :second)
        },
        action: :provision_fixture_commercial_approver,
        authorize?: false
      )

    assert {:ok, :ok} = P813HoldFixture.step_up(fixture.reviewer, :commercial_case)

    {:ok, grant} =
      Identity.issue_fixture_commercial_grant(fixture.reviewer.credentials, approver.id, %{
        scope: scope,
        commercial_case_id: case_id,
        target_account_id: target,
        subject_account_id: fixture.actor.id,
        expires_at: DateTime.add(now, 300, :second)
      })

    grant
  end
end
