defmodule NewYou.Identity.FixtureCommercialGrantsTest do
  use ExUnit.Case, async: false

  alias NewYou.Identity
  alias NewYou.Audit.EvidenceObligation
  alias NewYou.Identity.IdentityGrant
  alias NewYou.Proof.P813HoldFixture

  require Ash.Query

  test "Finance grant approval is case-bound and cannot approve Support or the approver's own grant" do
    P813HoldFixture.with_fixture(fn fixture ->
      case_id = Ash.UUID.generate()
      now = DateTime.utc_now()

      assert {:ok, :ok} = P813HoldFixture.step_up(fixture.reviewer, :commercial_case)

      approver =
        Ash.create!(
          IdentityGrant,
          %{
            role: :commercial_grant_approver,
            scope: :approve_finance_commercial_grant,
            commercial_case_id: case_id,
            subject_account_id: fixture.reviewer.id,
            target_account_id: fixture.target.id,
            approver_account_id: fixture.actor.id,
            reason_code: :security_review,
            starts_at: now,
            expires_at: DateTime.add(now, 600, :second)
          },
          action: :provision_fixture_commercial_approver,
          authorize?: false
        )

      request = %{
        scope: :finance_correct_approve,
        commercial_case_id: case_id,
        subject_account_id: fixture.actor.id,
        target_account_id: fixture.target.id,
        expires_at: DateTime.add(now, 300, :second)
      }

      credentials = fixture.reviewer.credentials

      for changed <- [
            %{scope: :support_commercial_read},
            %{commercial_case_id: Ash.UUID.generate()},
            %{subject_account_id: fixture.reviewer.id},
            %{expires_at: DateTime.add(now, 601, :second)}
          ] do
        assert {:error, :commercial_grant_unavailable} =
                 Identity.issue_fixture_commercial_grant(
                   credentials,
                   approver.id,
                   Map.merge(request, changed)
                 )
      end

      canary = "forbidden-audit-input-" <> Ash.UUID.generate()

      output =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, :commercial_grant_unavailable} =
                   denied =
                   Identity.issue_fixture_commercial_grant(
                     credentials,
                     approver.id,
                     %{request | scope: canary}
                   )

          refute String.contains?(inspect(denied), canary)
        end)

      refute String.contains?(output, canary)

      assert {:ok, grant} =
               Identity.issue_fixture_commercial_grant(credentials, approver.id, request)

      assert grant.role == :finance
      assert grant.commercial_case_id == case_id
      assert grant.approval_grant_id == approver.id
      assert grant.approver_account_id == fixture.reviewer.id
      assert grant.subject_account_id == fixture.actor.id
      assert grant.scope == :finance_correct_approve

      evidence =
        EvidenceObligation
        |> Ash.Query.filter(
          actor_id == ^fixture.reviewer.id and
            evidence_type in [
              :fixture_commercial_grant_approved,
              :fixture_commercial_privileged_denied
            ]
        )
        |> Ash.read!(authorize?: false)

      assert Enum.count(evidence, &(&1.outcome == :denied)) == 5
      assert Enum.all?(evidence, &(&1.case_id != nil))
      refute String.contains?(Jason.encode!(Enum.map(evidence, & &1.commercial_context)), canary)
      assert [approved] = Enum.filter(evidence, &(&1.outcome == :succeeded))
      assert approved.source_operation_id == grant.id
      assert Map.get(approved, :commercial_context)["approval_grant_id"] == approver.id
      assert Map.get(approved, :commercial_context)["scope"] == "finance_correct_approve"
    end)
  end
end
