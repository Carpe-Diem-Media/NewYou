defmodule NewYou.Repo.Migrations.PricingGrants do
  use Ecto.Migration

  def up do
    drop constraint(:identity_grants, :identity_grants_role)
    drop constraint(:identity_grants, :identity_grants_scope)

    create constraint(:identity_grants, :identity_grants_role,
             check: """
               role IN ('support', 'finance', 'audit_reader', 'finance_disclosure_approver', 'audit_access_approver', 'commercial_grant_approver', 'pricing', 'pricing_grant_approver')

             """
           )

    create constraint(:identity_grants, :identity_grants_scope,
             check: """
               (
               commercial_case_id IS NULL AND dispute_id IS NULL AND source_operation_id IS NULL AND approval_grant_id IS NULL
               AND (
                 (role = 'support' AND scope IN ('security_hold_restriction', 'security_hold_review', 'security_hold_release', 'identity_reconciliation', 'identity_recovery', 'identity_lookup'))
                 OR (role, scope) IN (
                   ('finance_disclosure_approver', 'approve_finance_dispute_disclosure'),
                   ('audit_access_approver', 'approve_audit_dispute_evidence')
                 )
               )
             ) OR (
               commercial_case_id IS NULL AND dispute_id IS NOT NULL AND source_operation_id IS NOT NULL AND approval_grant_id IS NOT NULL
               AND (role, scope) IN (
                 ('finance', 'finance_dispute_disclosure'),
                 ('audit_reader', 'audit_dispute_evidence')
               )
             ) OR (
               commercial_case_id IS NOT NULL AND dispute_id IS NULL AND source_operation_id IS NULL
               AND (
                 (approval_grant_id IS NULL AND role = 'commercial_grant_approver'
                   AND scope IN ('approve_finance_commercial_grant', 'approve_support_commercial_grant'))
                 OR (approval_grant_id IS NOT NULL AND (
                   (role = 'support' AND scope = 'support_commercial_read')
                   OR (role = 'finance' AND scope IN ('finance_inspect', 'finance_correct_propose',
                     'finance_correct_approve', 'finance_correct_apply', 'finance_reconcile', 'finance_close'))
                 ))
               )
             ) OR (
               commercial_case_id IS NULL AND dispute_id IS NULL AND source_operation_id IS NULL
               AND ((role = 'pricing_grant_approver' AND scope IN ('approve_pricing_read', 'approve_pricing_draft', 'approve_pricing_approve', 'approve_pricing_allocation_approve', 'approve_pricing_withdraw') AND approval_grant_id IS NULL)
                 OR (role = 'pricing' AND scope IN ('pricing_read', 'pricing_draft', 'pricing_approve', 'pricing_allocation_approve', 'pricing_withdraw') AND approval_grant_id IS NOT NULL))
             )
             """
           )
  end

  def down do
    drop constraint(:identity_grants, :identity_grants_role)
    drop constraint(:identity_grants, :identity_grants_scope)

    create constraint(:identity_grants, :identity_grants_role,
             check: """
               role IN ('support', 'finance', 'audit_reader', 'finance_disclosure_approver', 'audit_access_approver', 'commercial_grant_approver')

             """
           )

    create constraint(:identity_grants, :identity_grants_scope,
             check: """
               (
               commercial_case_id IS NULL AND dispute_id IS NULL AND source_operation_id IS NULL AND approval_grant_id IS NULL
               AND (
                 (role = 'support' AND scope IN ('security_hold_restriction', 'security_hold_review', 'security_hold_release', 'identity_reconciliation', 'identity_recovery', 'identity_lookup'))
                 OR (role, scope) IN (
                   ('finance_disclosure_approver', 'approve_finance_dispute_disclosure'),
                   ('audit_access_approver', 'approve_audit_dispute_evidence')
                 )
               )
             ) OR (
               commercial_case_id IS NULL AND dispute_id IS NOT NULL AND source_operation_id IS NOT NULL AND approval_grant_id IS NOT NULL
               AND (role, scope) IN (
                 ('finance', 'finance_dispute_disclosure'),
                 ('audit_reader', 'audit_dispute_evidence')
               )
             ) OR (
               commercial_case_id IS NOT NULL AND dispute_id IS NULL AND source_operation_id IS NULL
               AND (
                 (approval_grant_id IS NULL AND role = 'commercial_grant_approver'
                   AND scope IN ('approve_finance_commercial_grant', 'approve_support_commercial_grant'))
                 OR (approval_grant_id IS NOT NULL AND (
                   (role = 'support' AND scope = 'support_commercial_read')
                   OR (role = 'finance' AND scope IN ('finance_inspect', 'finance_correct_propose',
                     'finance_correct_approve', 'finance_correct_apply', 'finance_reconcile', 'finance_close'))
                 ))
               )
             )

             """
           )
  end
end
