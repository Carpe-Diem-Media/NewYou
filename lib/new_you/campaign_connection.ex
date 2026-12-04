defmodule NewYou.CampaignConnection do
  @moduledoc """
  Verifies a campaign database identity on every Postgrex connection.

  Pass `&after_connect!(&1, binding)` as the connection's `:after_connect` callback.
  A rejected or expired binding raises before the connection enters the pool.
  """

  @timeout 3_000
  @error "Campaign database identity could not be verified"

  @identity_query """
  SELECT current_database() = $1
     AND current_user = $2
     AND session_user = $2
     AND owner.rolname = $3
     AND pg_catalog.shobj_description(db.oid, 'pg_database') = $4
     AND current_setting('server_version_num')::integer = 180006
     AND runtime.rolcanlogin
     AND NOT (runtime.rolsuper OR runtime.rolcreatedb OR runtime.rolcreaterole
              OR runtime.rolreplication OR runtime.rolbypassrls)
     AND NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_auth_members membership
       WHERE membership.member = runtime.oid OR membership.roleid = runtime.oid
     )
  FROM pg_catalog.pg_database db
  JOIN pg_catalog.pg_roles owner ON owner.oid = db.datdba
  JOIN pg_catalog.pg_roles runtime ON runtime.rolname = current_user
  WHERE db.datname = current_database()
  """

  @doc "Verifies a newly connected pool connection, terminating the callback on rejection."
  @spec after_connect!(DBConnection.t(), map()) :: :ok
  def after_connect!(connection, binding) do
    try do
      verify!(connection, binding)
    rescue
      _ -> Process.exit(self(), :kill)
    end
  end

  @doc "Verifies the connection against the supplied campaign binding or raises a static error."
  @spec verify!(DBConnection.t(), map()) :: :ok
  def verify!(connection, binding) do
    try do
      validate_binding!(binding, System.system_time(:second))

      result =
        Postgrex.query(
          connection,
          @identity_query,
          [binding.database, binding.runtime_role, binding.expected_owner, binding.marker],
          timeout: @timeout
        )

      verify_result!(binding, result, System.system_time(:second))
    rescue
      _ -> reject!()
    catch
      _, _ -> reject!()
    end
  end

  @doc false
  def verify_result!(binding, result, now) do
    validate_binding!(binding, now)

    case result do
      {:ok, %Postgrex.Result{rows: [[true]]}} -> :ok
      _ -> reject!()
    end
  end

  defp validate_binding!(
         %{
           database: database,
           runtime_role: role,
           expected_owner: owner,
           marker: marker,
           expires_at: expires_at
         },
         now
       )
       when is_binary(database) and byte_size(database) > 0 and is_binary(role) and
              byte_size(role) > 0 and is_binary(owner) and byte_size(owner) > 0 and
              is_binary(marker) and byte_size(marker) > 0 and is_integer(expires_at) and
              is_integer(now) and now < expires_at,
       do: :ok

  defp validate_binding!(_, _), do: reject!()

  defp reject!, do: raise(@error)
end
