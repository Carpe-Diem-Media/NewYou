# This forward-only witness owns a fresh disposable database. It is deliberately
# opt-in: other LAB scenarios may already have installed the current schema.
if System.get_env("FP004_POPULATED_RECEIPT") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule NewYou.FP004Lab.ProtocolPopulatedMigrationTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.FP004Lab.Protocol
    alias NewYou.Repo

    test "a committed pre-reassessment receipt survives the actual upgrade and legacy replays" do
      :ok = Sandbox.mode(Repo, :auto)
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)

      assert %{rows: [[marker]]} =
               Repo.query!(
                 "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = current_database()"
               )

      assert marker == "newyou-disposable:" <> System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
      assert :ok = Ecto.Migrator.up(Repo, 20_261_218_000_002, Protocol.Migration, log: false)
      id = Ecto.UUID.generate()
      raw = Ecto.UUID.dump!(id)
      assert {:ok, :seeded} = Repo.transact(fn -> insert_legacy_receipt(raw) end)

      assert %{rows: [[^raw, "insufficient_information"]]} =
               Repo.query!(
                 "SELECT d.id, d.outcome FROM fp004_protocol_decisions d JOIN fp004_protocol_scopes s ON s.current_decision_id = d.id WHERE s.scope = 'scope_b'"
               )

      # Invoke the same forward migration entry point as the LAB application.
      :ok = Protocol.Fixture.migrate()
      :ok = Sandbox.checkout(Repo, sandbox: false)

      assert {:ok,
              [
                %{
                  id: ^id,
                  version: 1,
                  fixture_case: :d,
                  context: :not_requested,
                  outcome: :insufficient_information,
                  review_operation: "legacy",
                  review_binding: nil
                }
              ]} =
               Protocol.history(:scope_b, :owner_b)

      for _ <- 1..2 do
        assert {:ok, %{id: ^id, outcome: :insufficient_information}} =
                 Protocol.evaluate(:scope_b, :owner_b, 1, :d, :not_requested, id)
      end

      assert {:ok, [%{id: ^id}]} = Protocol.history(:scope_b, :owner_b)

      assert %{rows: [[^raw]]} =
               Repo.query!(
                 "SELECT current_decision_id FROM fp004_protocol_scopes WHERE scope = 'scope_b'"
               )
    end

    # Seed the old storage shape, not the new resource whose projection includes
    # reassessment columns. No new ID is manufactured during the migration.
    defp insert_legacy_receipt(raw) do
      assert %{num_rows: 1} =
               Repo.query!(
                 """
                 INSERT INTO fp004_protocol_scopes (id, scope, owner, active_version, highest_version)
                 VALUES ($1, 'scope_b', 'owner_b', 1, 1)
                 """,
                 [Ecto.UUID.bingenerate()]
               )

      assert %{num_rows: 1} =
               Repo.query!(
                 """
                 INSERT INTO fp004_protocol_versions (id, scope, version, expires_at)
                 VALUES ($1, 'scope_b', 1, timezone('UTC', now()) + interval '1 hour')
                 """,
                 [Ecto.UUID.bingenerate()]
               )

      assert %{num_rows: 1} =
               Repo.query!(
                 "INSERT INTO fp004_protocol_decisions (id, scope, version, fixture_case, context, outcome) VALUES ($1, 'scope_b', 1, 'd', 'not_requested', 'insufficient_information')",
                 [raw]
               )

      assert %{num_rows: 1} =
               Repo.query!(
                 "UPDATE fp004_protocol_scopes SET current_decision_id = $1 WHERE scope = 'scope_b'",
                 [raw]
               )

      {:ok, :seeded}
    end
  end
end
