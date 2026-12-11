defmodule NewYou.Commerce.MigrationRoundtripTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  @migrations [
    {20_261_124_054_400, "priv/repo/migrations/20261124054400_well189_plan_purchase.exs",
     NewYou.Repo.Migrations.Well189PlanPurchase},
    {20_261_124_054_552, "priv/repo/migrations/20261124054552_well189_payment.exs",
     NewYou.Repo.Migrations.Well189Payment},
    {20_261_124_054_748, "priv/repo/migrations/20261124054748_well189_plan_right.exs",
     NewYou.Repo.Migrations.Well189PlanRight}
  ]

  @correction_migrations [
    {20_261_125_135_231, "priv/repo/migrations/20261125135231_well192_synthetic_collection.exs",
     NewYou.Repo.Migrations.Well192SyntheticCollection},
    {20_261_125_135_359, "priv/repo/migrations/20261125135359_well192_synthetic_excess.exs",
     NewYou.Repo.Migrations.Well192SyntheticExcess},
    {20_261_125_135_554,
     "priv/repo/migrations/20261125135554_well192_accepted_correction_fixture.exs",
     NewYou.Repo.Migrations.Well192AcceptedCorrectionFixture},
    {20_261_125_135_844, "priv/repo/migrations/20261125135844_well192_correction_convergence.exs",
     NewYou.Repo.Migrations.Well192CorrectionConvergence},
    {20_261_125_140_557, "priv/repo/migrations/20261125140557_well192_correction_receipt.exs",
     NewYou.Repo.Migrations.Well192CorrectionReceipt},
    {20_261_125_153_016,
     "priv/repo/migrations/20261125153016_well192_collection_receipt_binding.exs",
     NewYou.Repo.Migrations.Well192CollectionReceiptBinding}
  ]

  @offer_migrations [
    {20_261_126_073_120, "priv/repo/migrations/20261126073120_well197_versioned_offers.exs",
     NewYou.Repo.Migrations.Well197VersionedOffers},
    {20_261_126_073_624,
     "priv/repo/migrations/20261126073624_well197_payment_consequence_scope.exs",
     NewYou.Repo.Migrations.Well197PaymentConsequenceScope}
  ]

  @dispatch_migration {
    20_261_126_204_523,
    "priv/repo/migrations/20261126204523_well218_hosted_dispatch.exs",
    NewYou.Repo.Migrations.Well218HostedDispatch
  }

  @refund_base [
    {20_261_127_054_309,
     "priv/repo/migrations/20261127054309_well219_hosted_payment_evidence.exs",
     NewYou.Repo.Migrations.Well219HostedPaymentEvidence},
    {20_261_127_065_856, "priv/repo/migrations/20261127065856_well219_bind_fixture_listener.exs",
     NewYou.Repo.Migrations.Well219BindFixtureListener}
  ]

  @refund_evidence {
    20_261_127_103_837,
    "priv/repo/migrations/20261127103837_well221_refund_evidence.exs",
    NewYou.Repo.Migrations.Well221RefundEvidence
  }

  @refund_migrations [
    {20_261_127_103_346, "priv/repo/migrations/20261127103346_well221_fixture_refund.exs",
     NewYou.Repo.Migrations.Well221FixtureRefund},
    {20_261_127_103_554, "priv/repo/migrations/20261127103554_well221_refund_claim.exs",
     NewYou.Repo.Migrations.Well221RefundClaim},
    @refund_evidence,
    {20_261_127_104_110, "priv/repo/migrations/20261127104110_well221_refund_recovery.exs",
     NewYou.Repo.Migrations.Well221RefundRecovery},
    {20_261_127_104_245, "priv/repo/migrations/20261127104245_well221_refund_consequence.exs",
     NewYou.Repo.Migrations.Well221RefundConsequence},
    {20_261_127_104_442, "priv/repo/migrations/20261127104442_well221_excess_collection.exs",
     NewYou.Repo.Migrations.Well221ExcessCollection}
  ]

  @dispute_migration {
    20_261_127_135_002,
    "priv/repo/migrations/20261127135002_well223_fixture_disputes.exs",
    NewYou.Repo.Migrations.Well223FixtureDisputes
  }

  @dispute_privacy_migration {
    20_261_127_140_243,
    "priv/repo/migrations/20261127140243_well223_dispute_privacy.exs",
    NewYou.Repo.Migrations.Well223DisputePrivacy
  }

  @dispute_grant_migration {
    20_261_128_091_553,
    "priv/repo/migrations/20261128091553_well223_dispute_disclosure_grants.exs",
    NewYou.Repo.Migrations.Well223DisputeDisclosureGrants
  }

  @provider_dispatch_migration {
    20_261_128_133_346,
    "priv/repo/migrations/20261128133346_well190_paystack_test_initialize.exs",
    NewYou.Repo.Migrations.Well190PaystackTestInitialize
  }

  test "unknown refund observations survive rollback refusal" do
    migration = {
      20_261_211_074_403,
      "priv/repo/migrations/20261211074403_well286_refund_unresolved.exs",
      NewYou.Repo.Migrations.Well286RefundUnresolved
    }

    load_migrations([migration])
    schema = "well286_" <> String.replace(Ecto.UUID.generate(), "-", "")
    intents = schema <> ".commerce_paystack_refund_intents"
    observations = schema <> ".commerce_paystack_refund_unresolved_observations"
    intent_id = Ecto.UUID.generate()

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Repo.query!("CREATE TABLE #{intents} (id uuid PRIMARY KEY)")
                 Repo.query!("INSERT INTO #{intents} (id) VALUES ($1::text::uuid)", [intent_id])
                 run_migration(migration, :up, schema)
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)

                 Repo.query!(
                   "INSERT INTO #{observations} (intent_id, digest, provider_refund_id) VALUES ($1::text::uuid, $2, $3)",
                   [intent_id, :crypto.hash(:sha256, "synthetic"), "123"]
                 )

                 Repo.query!("SAVEPOINT retained_unknown")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained Paystack refund unresolved observations/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retained_unknown")
                 assert %{rows: [[1]]} = Repo.query!("SELECT count(*) FROM #{observations}")
                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "secondary Initialize rollback preserves a durable claim with no capability" do
    migration = {
      20_261_204_085_935,
      "priv/repo/migrations/20261204085935_well194_secondary_initialize.exs",
      NewYou.Repo.Migrations.Well194SecondaryInitialize
    }

    load_migrations([migration])
    schema = "well194_" <> String.replace(Ecto.UUID.generate(), "-", "")
    bindings = schema <> ".commerce_paystack_excess_bindings"
    operation_id = Ecto.UUID.generate()
    digest = :crypto.hash(:sha256, "secondary Initialize rollback proof")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Repo.query!("CREATE TABLE #{bindings} (id uuid PRIMARY KEY)")

                 run_migration(migration, :up, schema)
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)

                 Repo.query!(
                   "INSERT INTO #{bindings} (id, initialize_operation_id, initialize_digest)
                    VALUES (gen_random_uuid(), $1::text::uuid, $2)",
                   [operation_id, digest]
                 )

                 Repo.query!("SAVEPOINT retained_initialize")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained Paystack secondary Initialize claims/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retained_initialize")

                 assert [[^operation_id, ^digest, nil]] =
                          Repo.query!(
                            "SELECT initialize_operation_id::text, initialize_digest, initialize_capability
                             FROM #{bindings}"
                          ).rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "secondary Verify receipt rollback preserves the operation provenance" do
    migration = {
      20_261_204_094_450,
      "priv/repo/migrations/20261204094450_well194_bind_excess_verify_receipt.exs",
      NewYou.Repo.Migrations.Well194BindExcessVerifyReceipt
    }

    load_migrations([migration])
    schema = "well194_" <> String.replace(Ecto.UUID.generate(), "-", "")
    receipts = schema <> ".commerce_hosted_payment_receipts"
    claims = schema <> ".commerce_paystack_excess_verify_claims"
    operation_id = Ecto.UUID.generate()

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Repo.query!("CREATE TABLE #{receipts} (id uuid PRIMARY KEY)")
                 Repo.query!("CREATE TABLE #{claims} (id uuid PRIMARY KEY)")
                 run_migration(migration, :up, schema)
                 assert foreign_key_targets(schema) == {1, 1}
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)
                 assert foreign_key_targets(schema) == {1, 1}

                 Repo.query!("INSERT INTO #{claims} VALUES ($1::text::uuid)", [operation_id])

                 Repo.query!(
                   "INSERT INTO #{receipts} (id, excess_verify_operation_id)
                    VALUES (gen_random_uuid(), $1::text::uuid)",
                   [operation_id]
                 )

                 Repo.query!("SAVEPOINT retained_provenance")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained Paystack excess Verify receipt provenance/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retained_provenance")

                 assert [[^operation_id]] =
                          Repo.query!("SELECT excess_verify_operation_id::text FROM #{receipts}").rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "commercial authority rollback preserves prior rows and refuses retained purpose or local refunds" do
    migration = {
      20_261_202_093_616,
      "priv/repo/migrations/20261202093616_well237_fixture_commercial_authority.exs",
      NewYou.Repo.Migrations.Well237FixtureCommercialAuthority
    }

    load_migrations([migration])
    schema = "well237_" <> String.replace(Ecto.UUID.generate(), "-", "")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")

                 for table <-
                       ~w(accounts commerce_plan_purchases evidence_obligations commerce_fixture_refund_receipts commerce_fixture_refunds identity_grants) do
                   Repo.query!(
                     "CREATE TABLE #{schema}.#{table} (LIKE public.#{table} INCLUDING ALL)"
                   )
                 end

                 Repo.query!(
                   "ALTER TABLE #{schema}.identity_grants DROP COLUMN commercial_case_id"
                 )

                 Repo.query!(
                   "ALTER TABLE #{schema}.evidence_obligations DROP COLUMN IF EXISTS commercial_context"
                 )

                 Repo.query!(
                   "ALTER TABLE #{schema}.commerce_fixture_refunds DROP COLUMN dispatchable"
                 )

                 Repo.query!("""
                 INSERT INTO #{schema}.commerce_fixture_refund_receipts (source, digest, outcome)
                 VALUES ('webhook', decode(repeat('11', 32), 'hex'), 'unqualified')
                 """)

                 run_migration(migration, :up, schema)
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)

                 assert [["webhook"]] =
                          Repo.query!(
                            "SELECT source FROM #{schema}.commerce_fixture_refund_receipts"
                          ).rows

                 Repo.query!("SAVEPOINT local_refund")

                 Repo.query!("""
                 INSERT INTO #{schema}.commerce_fixture_refunds
                   (payer_id, payment_id, purchase_id, quote_id, transaction_id, reference,
                    fingerprint, amount_minor, currency, allocation, dispatchable)
                 VALUES (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
                         '111', repeat('a', 32), decode(repeat('22', 32), 'hex'),
                         100, 'ZAR', 'plan', false)
                 """)

                 Repo.query!("SAVEPOINT retain_local_refund")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained fixture commercial authority/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_local_refund")

                 assert [[false, "owed"]] =
                          Repo.query!(
                            "SELECT dispatchable, state FROM #{schema}.commerce_fixture_refunds"
                          ).rows

                 Repo.query!("ROLLBACK TO SAVEPOINT local_refund")

                 # Seed only retention history, without a decision, grant or Audit row.
                 # The fixture schema has no account rows; remove only its FK for this probe.
                 Repo.query!("""
                 ALTER TABLE #{schema}.privacy_fixture_commercial_purposes
                   DROP CONSTRAINT privacy_fixture_commercial_purposes_subject_id_fkey
                 """)

                 Repo.query!("""
                 INSERT INTO #{schema}.privacy_fixture_commercial_purposes
                   (case_id, subject_id, "withdrawn?")
                 VALUES (gen_random_uuid(), gen_random_uuid(), true)
                 """)

                 Repo.query!("""
                 ALTER TABLE #{schema}.privacy_fixture_commercial_purposes
                   ADD CONSTRAINT privacy_fixture_commercial_purposes_subject_id_fkey
                   FOREIGN KEY (subject_id) REFERENCES #{schema}.accounts (id) NOT VALID
                 """)

                 Repo.query!("SAVEPOINT retain_commercial_purpose")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained fixture commercial authority/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_commercial_purpose")

                 assert [[true]] =
                          Repo.query!(
                            ~s(SELECT "withdrawn?" FROM #{schema}.privacy_fixture_commercial_purposes)
                          ).rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "commercial Audit binding rollback preserves retained evidence" do
    migration = {
      20_261_202_114_347,
      "priv/repo/migrations/20261202114347_well237_commercial_audit_binding.exs",
      NewYou.Repo.Migrations.Well237CommercialAuditBinding
    }

    load_migrations([migration])
    schema = "well237_audit_" <> String.replace(Ecto.UUID.generate(), "-", "")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")

                 Repo.query!(
                   "CREATE TABLE #{schema}.evidence_obligations (LIKE public.evidence_obligations INCLUDING ALL)"
                 )

                 Repo.query!(
                   "ALTER TABLE #{schema}.evidence_obligations DROP COLUMN commercial_context"
                 )

                 run_migration(migration, :up, schema)
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)

                 Repo.query!("""
                 INSERT INTO #{schema}.evidence_obligations
                   (source_operation_id, source_occurred_at, evidence_type, actor_id, target_id,
                    outcome, commercial_context)
                 VALUES (gen_random_uuid(), now(), 'fixture_commercial_privileged_denied',
                         gen_random_uuid(), gen_random_uuid(), 'denied', '{"operation":"apply"}')
                 """)

                 Repo.query!("SAVEPOINT retain_commercial_evidence")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained fixture commercial Audit binding/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_commercial_evidence")

                 assert [["apply"]] =
                          Repo.query!(
                            "SELECT commercial_context->>'operation' FROM #{schema}.evidence_obligations"
                          ).rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "list provenance migration preserves fixture windows and refuses to erase provider windows" do
    provenance =
      {20_261_210_125_406, "priv/repo/migrations/20261210125406_well196_list_provenance.exs",
       NewYou.Repo.Migrations.Well196ListProvenance}

    constraint =
      {20_261_210_125_428,
       "priv/repo/migrations/20261210125428_well196_list_source_constraint.exs",
       NewYou.Repo.Migrations.Well196ListSourceConstraint}

    boundary =
      {20_261_210_133_727,
       "priv/repo/migrations/20261210133727_well196_boundary_confirmation.exs",
       NewYou.Repo.Migrations.Well196BoundaryConfirmation}

    load_migrations([provenance, constraint, boundary])
    schema = "well196_" <> String.replace(Ecto.UUID.generate(), "-", "")
    table = "#{schema}.commerce_reconciliation_windows"

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")

                 Repo.query!(
                   "CREATE TABLE #{table} (LIKE public.commerce_reconciliation_windows INCLUDING ALL)"
                 )

                 run_migration(boundary, :down, schema)
                 run_migration(constraint, :down, schema)
                 run_migration(provenance, :down, schema)

                 Repo.query!(
                   "INSERT INTO #{table} (feed, from_at, until_at, due_at) VALUES ('payment', now() - interval '1 hour', now(), now())"
                 )

                 run_migration(provenance, :up, schema)
                 run_migration(constraint, :up, schema)
                 run_migration(boundary, :up, schema)
                 assert [[nil]] = Repo.query!("SELECT boundary_digest FROM #{table}").rows
                 assert [["local_fixture"]] = Repo.query!("SELECT source FROM #{table}").rows

                 assert {:error,
                         %Postgrex.Error{postgres: %{constraint: "reconciliation_window_source"}}} =
                          Repo.query("UPDATE #{table} SET source = 'invalid'", [],
                            mode: :savepoint
                          )

                 Repo.query!("UPDATE #{table} SET source = 'paystack_list'")
                 run_migration(constraint, :down, schema)
                 Repo.query!("SAVEPOINT retain_list_provenance")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained provider reconciliation provenance/,
                              fn ->
                                run_migration(provenance, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_list_provenance")
                 assert [["paystack_list"]] = Repo.query!("SELECT source FROM #{table}").rows
                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "reconciliation migration preserves existing receipts and refuses to drop retained progress" do
    migration = {
      20_261_201_175_223,
      "priv/repo/migrations/20261201175223_well235_fixture_reconciliation.exs",
      NewYou.Repo.Migrations.Well235FixtureReconciliation
    }

    load_migrations([migration])
    schema = "well235_" <> String.replace(Ecto.UUID.generate(), "-", "")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")

                 for table <-
                       ~w(commerce_hosted_payment_receipts commerce_fixture_refund_receipts commerce_fixture_dispute_receipts) do
                   Repo.query!(
                     "CREATE TABLE #{schema}.#{table} (LIKE public.#{table} INCLUDING ALL)"
                   )
                 end

                 Repo.query!("""
                 INSERT INTO #{schema}.commerce_hosted_payment_receipts (source, digest, outcome)
                 VALUES ('webhook', decode(repeat('11', 32), 'hex'), 'unknown')
                 """)

                 run_migration(migration, :up, schema)
                 run_migration(migration, :down, schema)
                 run_migration(migration, :up, schema)

                 assert [["webhook"]] =
                          Repo.query!(
                            "SELECT source FROM #{schema}.commerce_hosted_payment_receipts"
                          ).rows

                 assert {:error,
                         %Postgrex.Error{postgres: %{constraint: "reconciliation_window_shape"}}} =
                          Repo.query(
                            """
                            INSERT INTO #{schema}.commerce_reconciliation_windows (feed, from_at, until_at)
                            VALUES ('payment', now() - interval '1 hour', now())
                            """,
                            [],
                            mode: :savepoint
                          )

                 Repo.query!("""
                 INSERT INTO #{schema}.commerce_reconciliation_windows (feed, from_at, until_at, due_at)
                 VALUES ('payment', now() - interval '1 hour', now(), now())
                 """)

                 Repo.query!("SAVEPOINT retain_reconciliation")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained fixture reconciliation evidence/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_reconciliation")

                 assert [[1]] =
                          Repo.query!(
                            "SELECT count(*) FROM #{schema}.commerce_reconciliation_windows"
                          ).rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "continuation migration preserves due windows and refuses to erase a paused checkpoint" do
    migration = {
      20_261_201_192_042,
      "priv/repo/migrations/20261201192042_well235_reconciliation_recovery.exs",
      NewYou.Repo.Migrations.Well235ReconciliationRecovery
    }

    load_migrations([migration])
    schema = "well235_continuation_" <> String.replace(Ecto.UUID.generate(), "-", "")
    table = "#{schema}.commerce_reconciliation_windows"

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")

                 Repo.query!(
                   "CREATE TABLE #{table} (LIKE public.commerce_reconciliation_windows INCLUDING ALL)"
                 )

                 run_migration(migration, :down, schema)

                 Repo.query!("""
                 INSERT INTO #{table} (feed, from_at, until_at, due_at, position)
                 VALUES ('dispute', now() - interval '1 hour', now(), now(), 999)
                 """)

                 run_migration(migration, :up, schema)

                 assert [[999, true, false]] =
                          Repo.query!(
                            "SELECT position, due_at IS NOT NULL, terminal FROM #{table}"
                          ).rows

                 assert {:error,
                         %Postgrex.Error{postgres: %{constraint: "reconciliation_window_shape"}}} =
                          Repo.query(
                            "UPDATE #{table} SET due_at = NULL, reason = 'exhausted'",
                            [],
                            mode: :savepoint
                          )

                 Repo.query!(
                   "UPDATE #{table} SET due_at = NULL, reason = 'exhausted', position = 1000"
                 )

                 Repo.query!("SAVEPOINT retain_continuation")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained reconciliation continuation/,
                              fn ->
                                run_migration(migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_continuation")

                 assert [[1000, nil, false, "exhausted"]] =
                          Repo.query!("SELECT position, due_at, terminal, reason FROM #{table}").rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "TEST provider migration preserves fixture state and refuses to discard a real provider claim" do
    base = @migrations ++ @correction_migrations ++ @offer_migrations ++ [@dispatch_migration]
    load_migrations(base ++ @refund_base ++ [@provider_dispatch_migration])
    schema = "well190_" <> String.replace(Ecto.UUID.generate(), "-", "")
    table = "#{schema}.commerce_hosted_dispatches"

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Enum.each(base, &run_migration(&1, :up, schema))
                 seed_legacy(schema)
                 Enum.each(@refund_base, &run_migration(&1, :up, schema))

                 Repo.query!("""
                 INSERT INTO #{table}
                   (attempt_id, reference, source_digest, provider, integration, environment, channel, claim_id, fixture_code)
                 SELECT attempt_id, repeat('c', 32), decode(repeat('ff', 32), 'hex'),
                   'paystack', 'local_fixture', 'test', 'card', gen_random_uuid(), 'fixture-code'
                 FROM #{schema}.commerce_plan_purchases
                 """)

                 run_migration(@provider_dispatch_migration, :up, schema)

                 assert [["fixture-code", nil]] =
                          Repo.query!("SELECT fixture_code, provider_capability FROM #{table}").rows

                 run_migration(@provider_dispatch_migration, :down, schema)
                 run_migration(@provider_dispatch_migration, :up, schema)
                 Repo.query!("SAVEPOINT reject_cross_scope")

                 assert {:error,
                         %Postgrex.Error{
                           postgres: %{
                             constraint: "commerce_hosted_dispatches_integration_isolation"
                           }
                         }} =
                          Repo.query("UPDATE #{table} SET integration = 'voelgoedwinkel'")

                 Repo.query!("ROLLBACK TO SAVEPOINT reject_cross_scope")

                 Repo.query!(
                   "UPDATE #{table} SET integration = 'voelgoedwinkel', fixture_code = NULL"
                 )

                 Repo.query!("SAVEPOINT retain_provider_dispatch")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained Paystack TEST dispatch evidence/,
                              fn -> run_migration(@provider_dispatch_migration, :down, schema) end

                 Repo.query!("ROLLBACK TO SAVEPOINT retain_provider_dispatch")

                 assert [["voelgoedwinkel"]] =
                          Repo.query!("SELECT integration FROM #{table}").rows

                 Repo.rollback(:probe_complete)
               end)
    end)
  end

  test "disclosure grant migration preserves Support and refuses rollback over approval evidence" do
    load_migrations([@dispute_grant_migration])
    schema = "well223_grants_" <> String.replace(Ecto.UUID.generate(), "-", "")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 seed_legacy_identity_grants(schema)
                 run_migration(@dispute_grant_migration, :up, schema)
                 assert {1, 1} = foreign_key_targets(schema)
                 assert [["support", "identity_lookup"]] = identity_grant_roles(schema)

                 Repo.query!("SAVEPOINT without_disclosure_approval")

                 Repo.query!("""
                 INSERT INTO #{schema}.identity_grants
                   (subject_account_id, target_account_id, role, scope, state)
                 VALUES (gen_random_uuid(), gen_random_uuid(), 'finance_disclosure_approver',
                   'approve_finance_dispute_disclosure', 'active')
                 """)

                 Repo.query!("SAVEPOINT refuse_grant_rollback")

                 assert_raise Postgrex.Error,
                              ~r/Cannot remove retained dispute disclosure grant/,
                              fn ->
                                run_migration(@dispute_grant_migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT refuse_grant_rollback")
                 assert length(identity_grant_roles(schema)) == 2
                 Repo.query!("ROLLBACK TO SAVEPOINT without_disclosure_approval")

                 run_migration(@dispute_grant_migration, :down, schema)
                 assert [["support", "identity_lookup"]] = identity_grant_roles(schema)
                 run_migration(@dispute_grant_migration, :up, schema)
                 assert [["support", "identity_lookup"]] = identity_grant_roles(schema)
                 Repo.rollback(:probe_complete)
               end)

      assert [[0]] =
               Repo.query!("SELECT count(*) FROM pg_namespace WHERE nspname = $1", [schema]).rows
    end)
  end

  defp seed_legacy_identity_grants(schema) do
    Repo.query!("""
    CREATE TABLE #{schema}.identity_grants (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      subject_account_id uuid NOT NULL,
      target_account_id uuid NOT NULL,
      role text NOT NULL CONSTRAINT identity_grants_role CHECK (role = 'support'),
      scope text NOT NULL CONSTRAINT identity_grants_scope CHECK (scope IN (
        'security_hold_restriction', 'security_hold_review', 'security_hold_release',
        'identity_reconciliation', 'identity_recovery', 'identity_lookup'
      )),
      state text NOT NULL
    )
    """)

    Repo.query!("""
    CREATE UNIQUE INDEX identity_grants_one_active_assignment_index
    ON #{schema}.identity_grants (subject_account_id, role, scope, target_account_id)
    WHERE state = 'active'
    """)

    Repo.query!("""
    INSERT INTO #{schema}.identity_grants
      (subject_account_id, target_account_id, role, scope, state)
    VALUES (gen_random_uuid(), gen_random_uuid(), 'support', 'identity_lookup', 'active')
    """)
  end

  defp identity_grant_roles(schema) do
    Repo.query!("SELECT role, scope FROM #{schema}.identity_grants").rows
  end

  test "dispute migration roundtrips and refuses to erase retained disclosure evidence" do
    base =
      @migrations ++
        @correction_migrations ++
        @offer_migrations ++
        [@dispatch_migration] ++ @refund_base ++ @refund_migrations

    roundtrip(base ++ [@dispute_migration, @dispute_privacy_migration], 25, fn schema ->
      {foreign_keys, local} = foreign_key_targets(schema)
      assert foreign_keys == local
      Repo.query!("SAVEPOINT well223_evidence")

      Repo.query!("""
      INSERT INTO #{schema}.audit_fixture_dispute_disclosures
        (operation_id, actor_id, dispute_id, purpose, field_set)
      VALUES (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
        'fixture_dispute_evidence_read', 'commercial_dispute_v1')
      """)

      Repo.query!("SAVEPOINT well223_refuse_rollback")

      assert_raise Postgrex.Error, ~r/Cannot remove retained fixture dispute evidence/, fn ->
        run_migration(@dispute_migration, :down, schema)
      end

      Repo.query!("ROLLBACK TO SAVEPOINT well223_refuse_rollback")

      assert [[1]] =
               Repo.query!("SELECT count(*) FROM #{schema}.audit_fixture_dispute_disclosures").rows

      Repo.query!("ROLLBACK TO SAVEPOINT well223_evidence")

      Repo.query!("SAVEPOINT well223_privacy_evidence")

      Repo.query!("""
      INSERT INTO #{schema}.privacy_fixture_dispute_purposes
        (subject_id, dispute_id, source_operation_id, purpose, state, origin, version)
      VALUES (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
        'commercial_dispute_evidence', 'withdrawn', 'fp002_dispute_test_fixture', 2)
      """)

      Repo.query!("SAVEPOINT well223_privacy_refuse_rollback")

      assert_raise Postgrex.Error,
                   ~r/Cannot remove retained fixture dispute Privacy authority/,
                   fn ->
                     run_migration(@dispute_privacy_migration, :down, schema)
                   end

      Repo.query!("ROLLBACK TO SAVEPOINT well223_privacy_refuse_rollback")

      assert [[1]] =
               Repo.query!(
                 "SELECT count(*) FROM #{schema}.privacy_fixture_dispute_purposes WHERE state = 'withdrawn'"
               ).rows

      Repo.query!("ROLLBACK TO SAVEPOINT well223_privacy_evidence")
    end)
  end

  test "refund migrations roundtrip and refuse rollback over retained negative evidence" do
    base = @migrations ++ @correction_migrations ++ @offer_migrations ++ [@dispatch_migration]

    roundtrip(base ++ @refund_base ++ @refund_migrations, 20, fn schema ->
      {foreign_keys, local} = foreign_key_targets(schema)
      assert foreign_keys == local

      assert [[true, predicate]] =
               Repo.query!(
                 """
                 SELECT indisunique, pg_get_expr(indpred, indrelid) FROM pg_index
                 WHERE indexrelid = to_regclass($1)
                 """,
                 [schema <> ".commerce_verified_payments_purchase_index"]
               ).rows

      assert predicate =~ "collection_kind"
      assert predicate =~ "'primary'"
      Repo.query!("SAVEPOINT well221_receipt")

      Repo.query!("""
      INSERT INTO #{schema}.commerce_fixture_refund_receipts (source, digest, outcome)
      VALUES ('webhook', decode(repeat('cd', 32), 'hex'), 'unqualified')
      """)

      Repo.query!("SAVEPOINT well221_refuse_rollback")

      assert_raise Postgrex.Error, ~r/Cannot remove retained fixture refund evidence/, fn ->
        run_migration(@refund_evidence, :down, schema)
      end

      Repo.query!("ROLLBACK TO SAVEPOINT well221_refuse_rollback")

      assert [[1]] =
               Repo.query!("SELECT count(*) FROM #{schema}.commerce_fixture_refund_receipts").rows

      Repo.query!("ROLLBACK TO SAVEPOINT well221_receipt")
    end)
  end

  test "P1 migrations apply, roll back and reapply in a transaction-owned schema" do
    roundtrip(@migrations, 4, fn schema -> assert foreign_key_targets(schema) == {3, 3} end)
  end

  test "E2a migrations roundtrip with isolated foreign keys and correction constraints" do
    roundtrip(@migrations ++ @correction_migrations, 11, fn schema ->
      assert foreign_key_targets(schema) == {6, 6}

      assert [["commerce_synthetic_collection_receipts_pkey", "p"]] ==
               Repo.query!(
                 """
                 SELECT conname::text, contype::text FROM pg_constraint c JOIN pg_namespace n
                   ON c.connamespace = n.oid
                 WHERE n.nspname = $1 AND conname = 'commerce_synthetic_collection_receipts_pkey'
                 """,
                 [schema]
               ).rows

      assert [
               ["commerce_synthetic_collection_receipts_fingerprint_length"],
               ["commerce_synthetic_correction_shape"],
               ["commerce_synthetic_excess_claims_amount"],
               ["commerce_synthetic_order_allocation"]
             ] ==
               Repo.query!(
                 """
                 SELECT conname::text FROM pg_constraint c JOIN pg_namespace n
                   ON c.connamespace = n.oid
                 WHERE n.nspname = $1 AND c.contype = 'c' AND conname = ANY($2::text[])
                 ORDER BY conname
                 """,
                 [
                   schema,
                   ~w(commerce_synthetic_collection_receipts_fingerprint_length commerce_synthetic_correction_shape commerce_synthetic_excess_claims_amount commerce_synthetic_order_allocation)
                 ]
               ).rows

      assert [[_, "UNIQUE"], [_, "UNIQUE"], [_, "INDEX"]] =
               Repo.query!(
                 """
                 SELECT indexname::text, split_part(indexdef, ' ', 2) FROM pg_indexes
                 WHERE schemaname = $1 AND indexname = ANY($2::text[]) AND indexdef LIKE '% WHERE %'
                 ORDER BY indexname
                 """,
                 [
                   schema,
                   ~w(commerce_synthetic_corrections_component_key commerce_synthetic_corrections_excess_key commerce_synthetic_corrections_open)
                 ]
               ).rows
    end)
  end

  test "versioned migrations roundtrip legacy P1 and E2a history and refuse to strip accepted S1 evidence" do
    base = @migrations ++ @correction_migrations
    load_migrations(base ++ @offer_migrations)
    :ok = Sandbox.checkout(Repo, sandbox: false)
    schema = "well197_" <> String.replace(Ecto.UUID.generate(), "-", "")

    try do
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Enum.each(base, &run_migration(&1, :up, schema))
                 seed_legacy(schema)
                 legacy = legacy_rows(schema, false)

                 Enum.each(@offer_migrations, &run_migration(&1, :up, schema))
                 assert table_count(schema) == 16
                 assert legacy_rows(schema, true) == legacy

                 assert [[nil, "plan"]] ==
                          Repo.query!("""
                          SELECT p.quote_id, c.delivery_kind FROM #{schema}.commerce_plan_purchases p
                            JOIN #{schema}.commerce_payment_consequences c ON p.id = c.purchase_id
                          """).rows

                 assert_accepted_shape_and_rollback_guard(schema)

                 @offer_migrations
                 |> Enum.reverse()
                 |> Enum.each(&run_migration(&1, :down, schema))

                 assert table_count(schema) == 11
                 assert legacy_rows(schema, false) == legacy

                 Enum.each(@offer_migrations, &run_migration(&1, :up, schema))
                 assert table_count(schema) == 16
                 assert legacy_rows(schema, true) == legacy
                 Repo.rollback(:probe_complete)
               end)
    after
      Sandbox.checkin(Repo)
    end
  end

  test "hosted dispatch migration preserves adjacent-version rows and will not erase a claim" do
    base = @migrations ++ @correction_migrations ++ @offer_migrations
    load_migrations(base ++ [@dispatch_migration])
    :ok = Sandbox.checkout(Repo, sandbox: false)
    schema = "well218_" <> String.replace(Ecto.UUID.generate(), "-", "")

    try do
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Enum.each(base, &run_migration(&1, :up, schema))
                 seed_legacy(schema)
                 old_rows = legacy_rows(schema, true)
                 table = "#{schema}.commerce_hosted_dispatches"

                 run_migration(@dispatch_migration, :up, schema)
                 assert table_count(schema) == 17
                 assert [[0]] = Repo.query!("SELECT count(*) FROM #{table}").rows
                 assert legacy_rows(schema, true) == old_rows

                 run_migration(@dispatch_migration, :down, schema)
                 assert table_count(schema) == 16
                 assert legacy_rows(schema, true) == old_rows

                 run_migration(@dispatch_migration, :up, schema)
                 assert table_count(schema) == 17
                 {foreign_keys, local} = foreign_key_targets(schema)
                 assert foreign_keys == local

                 # This isolated DDL probe populates just the physical relation.
                 # Domain tests exercise admission through the owning Ash actions.
                 Repo.query!("""
                 INSERT INTO #{table}
                   (attempt_id, reference, source_digest, provider, integration, environment, channel, claim_id)
                 SELECT attempt_id, repeat('a', 32), decode(repeat('11', 32), 'hex'),
                   'paystack', 'local_fixture', 'test', 'card', gen_random_uuid()
                 FROM #{schema}.commerce_plan_purchases
                 """)

                 assert_dispatch_constraints(table)

                 Repo.query!("SAVEPOINT refuse_dispatch_rollback")

                 assert_raise Postgrex.Error, ~r/Cannot remove the hosted dispatch fence/, fn ->
                   run_migration(@dispatch_migration, :down, schema)
                 end

                 Repo.query!("ROLLBACK TO SAVEPOINT refuse_dispatch_rollback")

                 assert [[1]] =
                          Repo.query!("SELECT count(*) FROM #{table} WHERE claim_id IS NOT NULL").rows

                 assert legacy_rows(schema, true) == old_rows
                 Repo.rollback(:probe_complete)
               end)
    after
      Sandbox.checkin(Repo)
    end
  end

  test "payment evidence migration preserves legacy rows and refuses to erase fixture provenance" do
    evidence_migration =
      {20_261_127_054_309,
       "priv/repo/migrations/20261127054309_well219_hosted_payment_evidence.exs",
       NewYou.Repo.Migrations.Well219HostedPaymentEvidence}

    listener_migration =
      {20_261_127_065_856,
       "priv/repo/migrations/20261127065856_well219_bind_fixture_listener.exs",
       NewYou.Repo.Migrations.Well219BindFixtureListener}

    base = @migrations ++ @correction_migrations ++ @offer_migrations ++ [@dispatch_migration]
    load_migrations(base ++ [evidence_migration, listener_migration])
    :ok = Sandbox.checkout(Repo, sandbox: false)
    schema = "well219_" <> String.replace(Ecto.UUID.generate(), "-", "")

    try do
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Enum.each(base, &run_migration(&1, :up, schema))
                 seed_legacy(schema)
                 old_rows = legacy_rows(schema, true)

                 run_migration(evidence_migration, :up, schema)
                 assert table_count(schema) == 18
                 {foreign_keys, local} = foreign_key_targets(schema)
                 assert foreign_keys == local

                 assert [[nil]] =
                          Repo.query!(
                            "SELECT fixture_receipt_id FROM #{schema}.commerce_verified_payments"
                          ).rows

                 run_migration(evidence_migration, :down, schema)
                 assert legacy_rows(schema, true) == old_rows
                 run_migration(evidence_migration, :up, schema)

                 assert_listener_migration(listener_migration, schema)

                 receipt_sql = """
                 INSERT INTO #{schema}.commerce_hosted_payment_receipts (source, digest, outcome)
                 VALUES ('webhook', decode(repeat('ab', 32), 'hex'), 'succeeded')
                 """

                 Repo.query!(receipt_sql)
                 Repo.query!("SAVEPOINT unique_receipt")

                 assert {:error, %Postgrex.Error{postgres: %{code: :unique_violation}}} =
                          Repo.query(receipt_sql)

                 Repo.query!("ROLLBACK TO SAVEPOINT unique_receipt")
                 Repo.query!("SAVEPOINT refuse_provenance_rollback")

                 assert_raise Postgrex.Error,
                              ~r/Cannot discard retained fixture payment evidence/,
                              fn ->
                                run_migration(evidence_migration, :down, schema)
                              end

                 Repo.query!("ROLLBACK TO SAVEPOINT refuse_provenance_rollback")

                 assert [[1]] =
                          Repo.query!(
                            "SELECT count(*) FROM #{schema}.commerce_hosted_payment_receipts"
                          ).rows

                 Repo.rollback(:probe_complete)
               end)
    after
      Sandbox.checkin(Repo)
    end
  end

  defp assert_listener_migration(migration, schema) do
    table = "#{schema}.commerce_hosted_dispatches"
    run_migration(migration, :up, schema)
    run_migration(migration, :down, schema)

    Repo.query!("""
    INSERT INTO #{table}
      (attempt_id, reference, source_digest, provider, integration, environment, channel,
       claim_id, fixture_port, verify_after)
    SELECT attempt_id, repeat('b', 32), decode(repeat('22', 32), 'hex'),
      'paystack', 'local_fixture', 'test', 'card', gen_random_uuid(), 12_345, now()
    FROM #{schema}.commerce_plan_purchases
    """)

    run_migration(migration, :up, schema)

    assert [[12_345, nil]] =
             Repo.query!("SELECT fixture_port, fixture_certificate FROM #{table}").rows

    Repo.query!("SAVEPOINT retain_listener_trust")

    assert_raise Postgrex.Error, ~r/Cannot remove fixture listener trust/, fn ->
      run_migration(migration, :down, schema)
    end

    Repo.query!("ROLLBACK TO SAVEPOINT retain_listener_trust")
  end

  defp assert_dispatch_constraints(table) do
    for {sql, name} <- [
          {"UPDATE #{table} SET attempt_id = gen_random_uuid()",
           "commerce_hosted_dispatches_attempt_id_fkey"},
          {"UPDATE #{table} SET environment = 'live'",
           "commerce_hosted_dispatches_fixture_scope"},
          {"UPDATE #{table} SET reference = 'wrong/path'", "commerce_hosted_dispatches_binding"},
          {"UPDATE #{table} SET claim_id = NULL, fixture_code = 'fixture'",
           "commerce_hosted_dispatches_claim"}
        ] do
      Repo.query!("SAVEPOINT dispatch_constraint")

      assert {:error, %Postgrex.Error{postgres: %{constraint: ^name}}} = Repo.query(sql)

      Repo.query!("ROLLBACK TO SAVEPOINT dispatch_constraint")
    end

    assert [[true]] =
             Repo.query!(
               """
               SELECT indisunique FROM pg_index
               WHERE indexrelid = to_regclass($1)
               """,
               [String.replace_suffix(table, "dispatches", "dispatches_scoped_reference_index")]
             ).rows
  end

  defp seed_legacy(schema) do
    Repo.query!("""
    WITH parties AS (
      SELECT gen_random_uuid() AS account_id
    ), purchase AS (
      INSERT INTO #{schema}.commerce_plan_purchases
        (operation_id, payer_id, recipient_id, price_version, amount_minor, currency)
      SELECT gen_random_uuid(), account_id, account_id, 'synthetic-plan-v1', 39900, 'ZAR' FROM parties
      RETURNING id, recipient_id
    ), payment AS (
      INSERT INTO #{schema}.commerce_verified_payments (purchase_id)
      SELECT id FROM purchase RETURNING id, purchase_id
    ), consequence AS (
      INSERT INTO #{schema}.commerce_payment_consequences (purchase_id, payment_id, fulfilled_at)
      SELECT purchase_id, id, now() FROM payment RETURNING purchase_id, payment_id
    ), plan_right AS (
      INSERT INTO #{schema}.entitlements_plan_rights (purchase_id, payment_id, recipient_id, component)
      SELECT p.id, c.payment_id, p.recipient_id, 'plan'
      FROM purchase p JOIN consequence c ON c.purchase_id = p.id RETURNING purchase_id
    )
    INSERT INTO #{schema}.commerce_synthetic_corrections
      (source_id, receipt_id, kind, component, amount_minor, acknowledged_at)
    SELECT purchase_id, gen_random_uuid(), 'component_end', 'plan', 39900, now() FROM plan_right
    """)
  end

  defp legacy_rows(schema, versioned?) do
    Enum.map(
      ~w(commerce_plan_purchases commerce_verified_payments commerce_payment_consequences entitlements_plan_rights commerce_synthetic_corrections),
      fn table ->
        projection =
          case {table, versioned?} do
            {"commerce_plan_purchases", true} -> "to_jsonb(t) - 'quote_id'"
            {"commerce_payment_consequences", true} -> "to_jsonb(t) - 'delivery_kind'"
            _ -> "to_jsonb(t)"
          end

        Repo.query!("SELECT #{projection} FROM #{schema}.#{table} t ORDER BY t.id").rows
      end
    )
  end

  defp assert_accepted_shape_and_rollback_guard(schema) do
    Repo.query!("SAVEPOINT s1_schema_probe")

    Repo.query!("""
    WITH offer AS (
      INSERT INTO #{schema}.commerce_offer_versions
        (id, product, price_version, currency, amount_minor, assessment_list_minor,
         assessment_discount_minor, plan_list_minor, plan_discount_minor, state,
         approval_id, approved_at, disclosure_en_id, disclosure_af_id)
      VALUES (gen_random_uuid(), 'plan', 'roundtrip-offer-197', 'ZAR', 41700, 0, 0, 41700, 0,
        'approved', gen_random_uuid(), now() - '1 second'::interval, gen_random_uuid(), gen_random_uuid())
      RETURNING id, disclosure_en_id
    )
    INSERT INTO #{schema}.commerce_purchase_quotes
      (operation_id, payer_id, recipient_id, offer_id, language, disclosure_id,
       disclosure_fingerprint, state)
    SELECT gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), id, 'en', disclosure_en_id,
      decode(repeat('00', 32), 'hex'), 'accepted' FROM offer
    """)

    Repo.query!("SAVEPOINT incomplete_acceptance")

    assert {:error, %Postgrex.Error{postgres: %{constraint: "well197_complete_acceptance"}}} =
             Repo.query("SET CONSTRAINTS ALL IMMEDIATE")

    Repo.query!("ROLLBACK TO SAVEPOINT incomplete_acceptance")

    Repo.query!("""
    INSERT INTO #{schema}.commerce_plan_purchases
      (operation_id, payer_id, recipient_id, quote_id, price_version, amount_minor, currency)
    SELECT operation_id, payer_id, recipient_id, q.id, o.price_version, o.amount_minor, o.currency
    FROM #{schema}.commerce_purchase_quotes q JOIN #{schema}.commerce_offer_versions o ON q.offer_id = o.id
    """)

    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    for table <- ~w(commerce_plan_purchases commerce_purchase_quotes commerce_offer_versions) do
      Repo.query!("SAVEPOINT immutable_financial_history")

      assert {:error, %Postgrex.Error{postgres: %{constraint: "well197_history_update"}}} =
               Repo.query("UPDATE #{schema}.#{table} SET id = id")

      Repo.query!("ROLLBACK TO SAVEPOINT immutable_financial_history")
    end

    for migration <- @offer_migrations do
      Repo.query!("SAVEPOINT refused_reverse")

      assert_raise Postgrex.Error, ~r/accepted offer evidence/, fn ->
        run_migration(migration, :down, schema)
      end

      Repo.query!("ROLLBACK TO SAVEPOINT refused_reverse")
    end

    assert [[41_700]] ==
             Repo.query!(
               "SELECT amount_minor FROM #{schema}.commerce_plan_purchases WHERE quote_id IS NOT NULL"
             ).rows

    Repo.query!("ROLLBACK TO SAVEPOINT s1_schema_probe")
  end

  defp roundtrip(migrations, table_count, assert_constraints) do
    load_migrations(migrations)
    :ok = Sandbox.checkout(Repo, sandbox: false)
    schema = "well189_" <> String.replace(Ecto.UUID.generate(), "-", "")

    try do
      assert {:error, :probe_complete} =
               Repo.transaction(fn ->
                 Repo.query!("CREATE SCHEMA #{schema}")
                 Enum.each(migrations, &run_migration(&1, :up, schema))
                 assert table_count(schema) == table_count
                 assert_constraints.(schema)
                 migrations |> Enum.reverse() |> Enum.each(&run_migration(&1, :down, schema))
                 assert table_count(schema) == 0
                 Enum.each(migrations, &run_migration(&1, :up, schema))
                 assert table_count(schema) == table_count
                 assert_constraints.(schema)
                 Repo.rollback(:probe_complete)
               end)

      assert [[0]] =
               Repo.query!("SELECT count(*) FROM pg_namespace WHERE nspname = $1", [schema]).rows
    after
      Sandbox.checkin(Repo)
    end
  end

  defp load_migrations(migrations) do
    Enum.each(migrations, fn {_, path, module} ->
      unless Code.ensure_loaded?(module), do: Code.require_file(path)
    end)
  end

  defp run_migration({version, _, module}, operation, schema) do
    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      version,
      module,
      :forward,
      operation,
      operation,
      prefix: schema,
      log: false
    )
  end

  defp table_count(schema) do
    [[count]] =
      Repo.query!(
        "SELECT count(*) FROM information_schema.tables WHERE table_schema = $1",
        [schema]
      ).rows

    count
  end

  defp foreign_key_targets(schema) do
    [[total, local]] =
      Repo.query!(
        """
          SELECT count(*), count(*) FILTER (WHERE target_ns.nspname = $1)
          FROM pg_constraint c
          JOIN pg_class source ON source.oid = c.conrelid
          JOIN pg_namespace source_ns ON source_ns.oid = source.relnamespace
          JOIN pg_class target ON target.oid = c.confrelid
          JOIN pg_namespace target_ns ON target_ns.oid = target.relnamespace
          WHERE c.contype = 'f' AND source_ns.nspname = $1
        """,
        [schema]
      ).rows

    {total, local}
  end
end
