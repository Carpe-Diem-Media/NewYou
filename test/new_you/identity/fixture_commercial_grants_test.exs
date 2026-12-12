defmodule NewYou.Identity.FixtureCommercialGrantsTest do
  use ExUnit.Case, async: false

  alias NewYou.Identity
  alias NewYou.Audit.EvidenceObligation
  alias NewYou.Identity.{CommercialGrantFixture, IdentityGrant, Session}
  alias NewYou.Proof.P805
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

  test "commercial revocation records the current approver and rolls back without Audit evidence" do
    P813HoldFixture.with_fixture(fn fixture ->
      case_id = Ash.UUID.generate()
      issuer = fixture.reviewer
      revoker = P813HoldFixture.factor_member()
      subject = fixture.actor
      scope = :approve_finance_commercial_grant

      issuance =
        CommercialGrantFixture.approve(
          case_id,
          fixture.target.id,
          issuer,
          fixture.approver,
          scope
        )

      approval =
        CommercialGrantFixture.approve(
          case_id,
          fixture.target.id,
          revoker,
          fixture.approver,
          scope
        )

      CommercialGrantFixture.step_up!(issuer)
      credentials = CommercialGrantFixture.step_up!(revoker)
      CommercialGrantFixture.step_up!(subject)
      grant = CommercialGrantFixture.issue!(issuer, issuance, subject, :finance_inspect)
      original = revocation_state(grant.id, subject.id, subject.credentials.session_id)
      assert %{step_up_at: %DateTime{}} = original
      assert grant.approval_grant_id == issuance.id
      refute approval.id == issuance.id
      refute revoker.id == issuer.id

      reject_missing_commercial_authority(grant, revoker.id)
      assert original == revocation_state(grant.id, subject.id, subject.credentials.session_id)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          P805.with_rejected_insert("evidence_obligations", fn reached? ->
            assert {:error, :commercial_grant_unavailable} =
                     Identity.revoke_fixture_commercial_grant(credentials, approval.id, grant.id)

            assert reached?.()
          end)
        end)

      assert_no_bearer(log)
      assert original == revocation_state(grant.id, subject.id, subject.credentials.session_id)
      assert [] == revocation_evidence(grant.id)

      assert {:ok, revoked} =
               Identity.revoke_fixture_commercial_grant(credentials, approval.id, grant.id)

      assert revoked.state == :revoked
      assert revoked.version == grant.version + 1

      assert %{security_version: security_version, step_up_at: nil} =
               committed = revocation_state(grant.id, subject.id, subject.credentials.session_id)

      assert security_version == original.security_version + 1
      assert [evidence] = revocation_evidence(grant.id)
      assert_no_bearer(Jason.encode!(evidence.commercial_context))

      assert Map.take(evidence, [
               :actor_id,
               :target_id,
               :session_id,
               :grant_id,
               :case_id,
               :reason_code,
               :outcome,
               :source_occurred_at,
               :commercial_context
             ]) ==
               %{
                 actor_id: revoker.id,
                 target_id: subject.id,
                 session_id: credentials.session_id,
                 grant_id: grant.id,
                 case_id: case_id,
                 reason_code: :security_review,
                 outcome: :succeeded,
                 source_occurred_at: revoked.revoked_at,
                 commercial_context: %{
                   "operation" => "revoke",
                   "approval_grant_id" => approval.id,
                   "role" => "commercial_grant_approver",
                   "scope" => "approve_finance_commercial_grant",
                   "purpose" => "commercial_grant",
                   "policy" => "fp002_v040"
                 }
               }

      replay_log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, ^revoked} =
                   Identity.revoke_fixture_commercial_grant(credentials, approval.id, grant.id)
        end)

      assert_no_bearer(replay_log)
      assert committed == revocation_state(grant.id, subject.id, subject.credentials.session_id)
      assert [^evidence] = revocation_evidence(grant.id)
    end)
  end

  defp reject_missing_commercial_authority(grant, actor_id) do
    assert {:error, _} =
             Ash.update(grant, %{actor_id: actor_id, reason_code: :security_review},
               action: :revoke,
               authorize?: false
             )
  end

  defp assert_no_bearer(output) do
    if Regex.match?(~r/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/, output) do
      flunk("Revocation evidence or diagnostics exposed a bearer-shaped value")
    end
  end

  defp revocation_state(grant, account, session) do
    %{
      grant: Ash.get!(IdentityGrant, grant, authorize?: false),
      security_version: P805.account!(account).security_version,
      step_up_at: Ash.get!(Session, session, authorize?: false).step_up_at
    }
  end

  defp revocation_evidence(grant) do
    EvidenceObligation
    |> Ash.Query.filter(grant_id == ^grant and evidence_type == :identity_grant_revoked)
    |> Ash.read!(authorize?: false)
  end
end
