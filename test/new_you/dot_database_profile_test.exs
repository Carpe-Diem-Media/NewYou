# Separate opt-in persistent profile proof, never part of the canonical suite.
if System.get_env("NEWYOU_DOT_DB_RECORD") do
  defmodule NewYou.DotDatabaseProfileTest do
    use ExUnit.Case, async: false
    alias NewYou.Repo

    test "the real Dot persistent TEST connection has its own restricted identity" do
      config = Repo.config()

      assert {config[:hostname], config[:port], config[:database], config[:username]} ==
               {"127.0.0.1", 55_821, "new_you_dot_test", "new_you_dot_test"}

      :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)

      assert %{rows: [[true]]} =
               Repo.query!(
                 """
                   SELECT current_database()='new_you_dot_test' AND current_user='new_you_dot_test'
                    AND current_setting('server_version_num')::integer=180006
                    AND pg_catalog.shobj_description(d.oid,'pg_database') LIKE 'newyou-dot:test:%'
                    AND d.datdba=r.oid AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
                    AND NOT has_database_privilege(current_user,'postgres','CONNECT')
                   FROM pg_database d JOIN pg_roles r ON r.rolname=current_user WHERE d.datname=current_database()
                 """,
                 [],
                 log: false
               )
    end
  end
end
