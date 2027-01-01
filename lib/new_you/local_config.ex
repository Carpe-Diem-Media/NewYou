defmodule NewYou.LocalConfig do
  @moduledoc """
  Fail-closed workstation configuration for the DevCore database allocation.
  Production uses its separate runtime configuration.
  """

  @disposable_test_id "NEWYOU_DISPOSABLE_TEST_ID"
  @dual_lane "NEWYOU_EXECUTION_LANE"
  @dual_lease "NEWYOU_DUAL_LANE_LEASE"
  @dual_generation "NEWYOU_DUAL_GENERATION"
  @dual_markers [@dual_lane, @dual_lease, @dual_generation]
  @dual_conflicting_keys ~w(PHX_SERVER PHX_HOST NEW_YOU_PORT DATABASE_URL SECRET_KEY_BASE
                           NEWYOU_IDENTITY_TOKEN_SIGNING_SECRET SSLKEYLOGFILE
                           PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGPASSFILE
                           PGSERVICE PGSERVICEFILE PGOPTIONS PGSSLMODE PGSSLCERT PGSSLKEY
                           PGSSLROOTCERT PGCONNECT_TIMEOUT)
  @dual_conflicting_prefixes ~w(DEV_DATABASE_ NEWYOU_DOT_DB_ NEWYOU_CAMPAIGN_ NEW_YOU_CAMPAIGN_
                               DEVCORE_CAMPAIGN_ NEWYOU_PAYSTACK_ NEW_YOU_PAYSTACK_ PAYSTACK_
                               NEW_YOU_TEST_RECON_ NEWYOU_SENTRY_ SENTRY_ COMMUNICATIONS_
                               NEWYOU_COMMUNICATIONS_ NEWYOU_IDENTITY_MFA_)
  @dual_dot 55800..55803
  @dual_shared 55810..55813
  @dual_reserved Enum.to_list(@dual_dot) ++ Enum.to_list(@dual_shared) ++ [55820, 55821]

  @doc """
  Refuses any partial or conflicting dual-runner context before runtime routing.

  When no dual marker is present, the ordinary DEV, TEST and release paths
  retain their existing behavior. A complete marker is only an input to the
  subsequent actual lease, worker and database identity verification.
  """
  def verify_runtime_context!(env, variables \\ System.get_env()) when is_map(variables) do
    if Enum.any?(@dual_markers, &Map.has_key?(variables, &1)) do
      unless env == :test and not conflicting_dual_environment?(variables) do
        reject_disposable_test!()
      end

      test_port(&Map.get(variables, &1))
    end

    :ok
  end

  defp conflicting_dual_environment?(variables) do
    Enum.any?(Map.keys(variables), fn name ->
      name in @dual_conflicting_keys or String.starts_with?(name, @dual_conflicting_prefixes)
    end)
  end

  def repo(env, get_env \\ &System.get_env/1) when env in [:dev, :test] do
    reject_dual_dev!(env, get_env)

    if env == :test and get_env.("MIX_TEST_PARTITION") not in [nil, ""] do
      raise ArgumentError, "MIX_TEST_PARTITION is unsupported while TEST has NOCREATEDB"
    end

    {prefix, port, name} =
      case env do
        :dev -> {"DEV", 55432, "new_you_dev"}
        :test -> {"TEST", test_port(get_env), "new_you_test"}
      end

    for {suffix, expected} <- [
          {"HOST", "127.0.0.1"},
          {"PORT", Integer.to_string(port)},
          {"USERNAME", name},
          {"NAME", name}
        ] do
      key = "#{prefix}_DATABASE_#{suffix}"

      unless get_env.(key) == expected do
        raise ArgumentError,
              "#{key} must match the DevCore contract; run devcore-project activate"
      end
    end

    password_key = "#{prefix}_DATABASE_PASSWORD"
    password = get_env.(password_key)

    if password in [nil, ""] do
      raise ArgumentError,
            "#{password_key} is missing; use devcore-project run #{env} -- <command>"
    end

    [hostname: "127.0.0.1", port: port, username: name, database: name, password: password]
  end

  defp reject_dual_dev!(:dev, get_env) do
    if Enum.any?(@dual_markers, &get_env.(&1)), do: reject_disposable_test!()
  end

  defp reject_dual_dev!(:test, _get_env), do: :ok

  @doc false
  def verify_disposable_test!(configuration) do
    verify_runtime_context!(:test)

    if id = System.get_env(@disposable_test_id) do
      verify_dual_context!(id, configuration)

      with {:ok, _} <- Application.ensure_all_started(:postgrex),
           {:ok, connection} <-
             Postgrex.start_link(configuration ++ [sync_connect: true, connect_timeout: 3_000]),
           {:ok, %{rows: [[true]]}} <- disposable_identity(connection, id) do
        :ok
      else
        _ -> reject_disposable_test!()
      end
    else
      :ok
    end
  end

  defp disposable_identity(connection, id) do
    Postgrex.query(
      connection,
      """
      SELECT current_database() = 'new_you_test' AND current_user = 'new_you_test'
         AND current_setting('server_version_num')::integer = 180006
         AND pg_catalog.shobj_description(db.oid, 'pg_database') = $1
         AND db.datdba = role.oid
         AND NOT (role.rolcreatedb OR role.rolsuper OR role.rolcreaterole
                  OR role.rolreplication OR role.rolbypassrls)
      FROM pg_catalog.pg_database db
      JOIN pg_catalog.pg_roles role ON role.rolname = current_user
      WHERE db.datname = current_database()
      """,
      ["newyou-disposable:" <> id],
      timeout: 3_000
    )
  after
    GenServer.stop(connection)
  end

  defp test_port(get_env) do
    lane = get_env.(@dual_lane)
    lease = get_env.(@dual_lease)
    generation = get_env.(@dual_generation)

    case get_env.(@disposable_test_id) do
      nil ->
        if Enum.any?([lane, lease, generation]), do: reject_disposable_test!()
        55433

      id ->
        with true <- valid_identity?(id),
             {port, ""} <- Integer.parse(get_env.("TEST_DATABASE_PORT") || ""),
             true <- port in 1024..65535 and port not in [5432, 55432, 55433, 55438],
             true <- valid_lane_port?(lane, lease, generation, port) do
          port
        else
          _ -> reject_disposable_test!()
        end
    end
  end

  defp valid_identity?(value), do: is_binary(value) and Regex.match?(~r/\A[0-9a-f]{32}\z/, value)

  defp valid_lane_port?(nil, nil, nil, port), do: port not in @dual_reserved

  defp valid_lane_port?(lane, lease, generation, port) do
    valid_identity?(lease) and valid_identity?(generation) and
      case lane do
        "dot" -> port in @dual_dot
        "shared" -> port in @dual_shared
        _ -> false
      end
  end

  # The marker selects an expected pool, never authorizes a database. A
  # read-only actual launch/lease/registry/FD check in the effective spawned
  # BEAM context precedes PostgreSQL's existing role and generation marker.
  defp verify_dual_context!(id, configuration) do
    case System.get_env(@dual_lane) do
      nil ->
        :ok

      lane ->
        args = [
          "-E",
          "-s",
          "-B",
          "-m",
          "tools.dual_verification_lease",
          "verify-app",
          lane,
          System.get_env(@dual_lease) || "",
          System.get_env(@dual_generation) || "",
          id,
          Integer.to_string(Keyword.fetch!(configuration, :port))
        ]

        case System.cmd("/usr/bin/python3", args, stderr_to_stdout: true) do
          {_, 0} -> :ok
          _ -> reject_disposable_test!()
        end
    end
  end

  defp reject_disposable_test! do
    raise ArgumentError, "Disposable TEST database identity could not be verified"
  end

  def port(worktree?, value) do
    case {worktree?, value && Integer.parse(value)} do
      {false, nil} ->
        4220

      {false, {4220, ""}} ->
        4220

      {true, {port, ""}} when port in 4221..4239 ->
        port

      _ ->
        raise ArgumentError,
              "NEW_YOU_PORT must be 4220 in the primary checkout or explicitly 4221..4239 in a worktree"
    end
  end

  if Mix.env() == :dev do
    @doc false
    def paystack_development_plan do
      fields = ~w(approval_id disclosure_af_id disclosure_en_id offer_id operation_id payer_id)

      with json when is_binary(json) and byte_size(json) <= 2_048 <-
             System.get_env("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL"),
           {:ok, source} when is_map(source) <- Jason.decode(json),
           true <- Enum.sort(Map.keys(source)) == fields,
           true <- Enum.all?(source, fn {_, id} -> match?({:ok, ^id}, Ecto.UUID.cast(id)) end),
           true <- source["disclosure_en_id"] != source["disclosure_af_id"] do
        {:ok, source}
      else
        _ -> {:error, :purchase_unavailable}
      end
    end
  end
end
