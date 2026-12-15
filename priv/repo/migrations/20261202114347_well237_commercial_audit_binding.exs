defmodule NewYou.Repo.Migrations.Well237CommercialAuditBinding do
  use Ecto.Migration

  @prior_types ~w(account_registration_pmr_assignment security_hold_placement security_hold_review security_hold_release_result identity_mfa_confirmed identity_session_revoked identity_device_trust_granted identity_device_trust_revoked identity_grant_revoked fixture_commercial_grant_approved fixture_commercial_case_disclosed fixture_commercial_case_denied fixture_commercial_correction_proposed fixture_commercial_correction_approved fixture_commercial_correction_rejected fixture_commercial_correction_applied fixture_commercial_correction_invalidated fixture_commercial_correction_withdrawn fixture_commercial_correction_reconciled fixture_commercial_correction_closed identity_reconciliation_result identity_reconciliation_review identity_password_reset identity_recovery_completed identity_recovery_review identity_primary_email_change_requested identity_primary_email_change_confirmed identity_primary_email_change_applied identity_primary_email_change_cancelled identity_primary_email_change_expired identity_primary_email_change_rejected identity_primary_email_change_superseded identity_primary_email_change_held identity_primary_email_change_reviewed)

  def up do
    alter table(:evidence_obligations) do
      add :commercial_context, :map
    end

    set_evidence_types(@prior_types ++ ["fixture_commercial_privileged_denied"])
  end

  def down do
    schema = String.replace(prefix() || "public", "\"", "\"\"")
    evidence = ~s("#{schema}".evidence_obligations)
    execute("LOCK TABLE #{evidence} IN ACCESS EXCLUSIVE MODE")

    execute("""
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM #{evidence}
                 WHERE commercial_context IS NOT NULL
                    OR evidence_type = 'fixture_commercial_privileged_denied') THEN
        RAISE EXCEPTION 'Cannot remove retained fixture commercial Audit binding';
      END IF;
    END;
    $$;
    """)

    set_evidence_types(@prior_types)

    alter table(:evidence_obligations) do
      remove :commercial_context
    end
  end

  defp set_evidence_types(types) do
    literals = Enum.map_join(types, ", ", &"'#{&1}'")

    drop constraint(:evidence_obligations, :evidence_obligations_evidence_type)

    create constraint(:evidence_obligations, :evidence_obligations_evidence_type,
             check: "evidence_type IN (#{literals})"
           )
  end
end
