defmodule NewYou.DotDatabaseBinding do
  @moduledoc """
  Explicit owner-pinned, synthetic Dot persistent DEV/TEST configuration.

  This is operational isolation for cooperating processes on the same workstation,
  not an adversarial security boundary. It never selects a canonical worker,
  campaign, shared workstation database or production destination. Each connection
  verifies actual database identity before application work.
  """
  import Bitwise

  @inputs ~w(NEWYOU_DOT_DB_RECORD NEWYOU_DOT_DB_RECORD_SHA256)
  @fields ~w(version allocation_id kind project_root project_source project_tree host port
             database runtime_role expected_owner marker password_file lease_id operation_id)
  @conflicts ~w(NEWYOU_DISPOSABLE_TEST_ID NEWYOU_EXECUTION_LANE NEWYOU_FULL_LEASE_FD
                NEWYOU_FULL_LEASE_ID NEWYOU_FULL_LEASE_EXECUTION DATABASE_URL PGHOST PGPORT
                PGDATABASE PGUSER PGPASSWORD NEW_YOU_PORT PHX_SERVER NEWYOU_SENTRY_DSN
                NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL DEV_DATABASE_HOST DEV_DATABASE_PORT
                DEV_DATABASE_NAME DEV_DATABASE_USERNAME DEV_DATABASE_PASSWORD TEST_DATABASE_HOST
                TEST_DATABASE_PORT TEST_DATABASE_NAME TEST_DATABASE_USERNAME TEST_DATABASE_PASSWORD
                MIX_TEST_PARTITION)

  @external_prefixes ~w(NEW_YOU_PAYSTACK_ NEWYOU_PAYSTACK_ PAYSTACK_ NEWYOU_SENTRY_ SENTRY_
                        COMMUNICATIONS_ENVELOPE_ NEWYOU_CAMPAIGN_ DEVCORE_CAMPAIGN_)

  @doc "Returns an explicitly pinned Dot persistent binding, or nil for an ordinary invocation."
  def load!(env, campaign, opts \\ []) do
    get_env = Keyword.get(opts, :get_env, &System.get_env/1)

    case Enum.map(@inputs, get_env) do
      [nil, nil] ->
        nil

      [path, digest] when env in [:dev, :test] and is_nil(campaign) ->
        validate_context!(get_env, opts)
        read_binding!(env, path, digest, opts)

      _ ->
        reject!()
    end
  end

  defp validate_context!(get_env, opts) do
    environment = Keyword.get_lazy(opts, :environment, &System.get_env/0)

    if Enum.any?(@conflicts, &(not is_nil(get_env.(&1)))) or
         Enum.any?(environment, fn {key, _value} ->
           String.starts_with?(key, @external_prefixes)
         end) do
      reject!()
    end
  end

  @doc false
  def repo_options(binding) do
    [
      hostname: "127.0.0.1",
      port: binding.port,
      database: binding.database,
      username: binding.runtime_role,
      password: binding.password,
      log: false,
      connect_timeout: 3_000,
      configure: &configure_connection(&1, binding),
      after_connect: &verify!(&1, binding),
      after_connect_timeout: 4_000
    ]
  end

  @doc false
  def configure_connection(opts, binding) do
    if opts[:hostname] == "127.0.0.1" and opts[:port] == binding.port and
         opts[:database] == binding.database and opts[:username] == binding.runtime_role and
         opts[:password] == binding.password and
         Enum.all?([:socket, :socket_dir, :endpoints], &is_nil(opts[&1])) do
      opts
    else
      {:error, ArgumentError.exception("Dot persistent database connection options rejected")}
    end
  end

  @doc "Rejects an incorrect persistent allocation before any Repo or migration starts."
  def probe!(binding) do
    with {:ok, _} <- Application.ensure_all_started(:postgrex),
         opts = Keyword.delete(repo_options(binding), :after_connect),
         {:ok, connection} <- Postgrex.start_link(opts) do
      try do
        verify!(connection, binding)
      after
        GenServer.stop(connection)
      end
    else
      _ -> reject!()
    end
  end

  @doc false
  def verify!(connection, binding) do
    case Postgrex.query(
           connection,
           """
           SELECT current_database() = $1 AND current_user = $2 AND session_user = $2
              AND current_setting('server_version_num')::integer = 180006
              AND pg_catalog.shobj_description(db.oid, 'pg_database') = $3
              AND db.datdba = role.oid AND role.rolcanlogin
              AND NOT (role.rolcreatedb OR role.rolsuper OR role.rolcreaterole
                       OR role.rolreplication OR role.rolbypassrls)
              AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database other
                              WHERE other.datdba = role.oid AND other.oid <> db.oid)
              AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database x
                              WHERE x.oid <> db.oid AND x.datallowconn
                                    AND pg_catalog.has_database_privilege(current_user, x.oid, 'CONNECT'))
              AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members m WHERE m.member = role.oid)
           FROM pg_catalog.pg_database db
           JOIN pg_catalog.pg_roles role ON role.rolname = current_user
           WHERE db.datname = current_database()
           """,
           [binding.database, binding.runtime_role, binding.marker],
           timeout: 3_000
         ) do
      {:ok, %{rows: [[true]]}} -> :ok
      _ -> reject!()
    end
  end

  defp read_binding!(env, path, digest, opts) do
    host = Keyword.get_lazy(opts, :host, &workstation_hostname/0)
    uid = Keyword.get_lazy(opts, :uid, &workstation_uid/0)

    root =
      Keyword.get_lazy(opts, :state_root, fn ->
        Path.join(System.user_home!(), ".local/state/newyou-dot-db-v1")
      end)

    with true <- host == "jc-kubuntu" and is_integer(uid),
         true <- absolute?(path) and hex?(digest, 64),
         directory = Path.dirname(path),
         true <- directory == root and path == Path.join(root, Atom.to_string(env) <> ".run.json"),
         true <- private_directory?(directory, uid),
         {:ok, json} <- private_file(path, uid, 16_384),
         true <- Base.encode16(:crypto.hash(:sha256, json), case: :lower) == digest,
         {:ok, record} <- unique_record(json),
         true <- valid_record?(record, env, directory),
         {root, head, tree} <- Keyword.get_lazy(opts, :source, &source_identity/0),
         %{"project_root" => ^root, "project_source" => ^head, "project_tree" => ^tree} <- record,
         true <-
           Keyword.get(opts, :get_env, &System.get_env/1).("NEWYOU_FULL_OPERATION") ==
             record["operation_id"],
         true <- Keyword.get(opts, :authority, &live_authority?/2).(record, uid),
         {:ok, bytes} <- private_file(record["password_file"], uid, 128),
         password = String.trim_trailing(bytes, "\n"),
         true <- hex?(password, 64) do
      %{
        port: record["port"],
        database: record["database"],
        runtime_role: record["runtime_role"],
        marker: record["marker"],
        password: password
      }
    else
      _ -> reject!()
    end
  end

  defp valid_record?(record, env, directory) when is_map(record) do
    Enum.sort(Map.keys(record)) == Enum.sort(@fields) and
      valid_target?(record, env, directory) and valid_identity?(record, env) and
      valid_source?(record)
  end

  defp valid_target?(record, env, directory) do
    {port, name} = target(env)
    kind = Atom.to_string(env)

    expected = %{
      "version" => 1,
      "kind" => kind,
      "host" => "127.0.0.1",
      "port" => port,
      "database" => name,
      "runtime_role" => name,
      "expected_owner" => name,
      "password_file" => Path.join(directory, kind <> ".password")
    }

    Map.take(record, Map.keys(expected)) === expected
  end

  defp valid_identity?(record, env) do
    allocation = record["allocation_id"]

    hex?(allocation, 32) and
      record["marker"] == "newyou-dot:" <> Atom.to_string(env) <> ":" <> allocation and
      hex?(record["lease_id"], 32) and hex?(record["operation_id"], 32)
  end

  defp valid_source?(record) do
    absolute?(record["project_root"]) and hex?(record["project_source"], 40) and
      hex?(record["project_tree"], 40)
  end

  defp target(:dev), do: {55_820, "new_you_dot_dev"}
  defp target(:test), do: {55_821, "new_you_dot_test"}

  defp unique_record(bytes) do
    with {:ok, %Jason.OrderedObject{values: pairs}} <-
           Jason.decode(bytes, objects: :ordered_objects),
         record = Map.new(pairs),
         true <- map_size(record) == length(pairs) do
      {:ok, record}
    else
      _ -> :error
    end
  end

  # Bind the persistent launch to the actual existing common focused operation,
  # not an ambient marker or a historical canonical receipt. The owner and
  # recorded launched process must be live ancestors of this VM.
  defp live_authority?(record, uid) do
    root = Path.join(System.user_home!(), ".local/state/newyou-verification-v1")

    with true <- private_directory?(root, uid),
         {:ok, bytes} <- private_file(Path.join(root, "full-lease.json"), uid, 65_536) do
      authority_binding?(bytes, record, &live_ancestor?(&1, uid))
    else
      _ -> false
    end
  end

  @doc false
  def authority_binding?(bytes, record, ancestor_check) do
    with {:ok, journal} <- unique_record(bytes),
         %{
           "lease" => lease,
           "owner" => owner,
           "status" => "active",
           "mode" => "serial",
           "checkout" => checkout,
           "binding" => %{"head" => head, "tree" => tree},
           "operation" => %{
             "id" => operation,
             "kind" => "focused",
             "phase" => "launch-intent",
             "launch" => launch
           }
         } <- normalize_journal(journal),
         true <-
           {lease, operation, checkout, head, tree} ==
             {record["lease_id"], record["operation_id"], record["project_root"],
              record["project_source"], record["project_tree"]},
         true <- ancestor_check.(owner) and ancestor_check.(launch) do
      true
    else
      _ -> false
    end
  end

  # Jason's ordered-object decoding makes duplicate keys a refusal at each
  # consumed journal level; only these exact fields provide binding evidence.
  defp normalize_journal(value) when is_map(value) do
    with {:ok, binding} <- ordered_map(value["binding"]),
         {:ok, operation} <- ordered_map(value["operation"]) do
      Map.merge(value, %{"binding" => binding, "operation" => operation})
    else
      _ -> :error
    end
  end

  defp ordered_map(%Jason.OrderedObject{values: pairs}) do
    map = Map.new(pairs)
    if map_size(map) == length(pairs), do: {:ok, map}, else: :error
  end

  defp ordered_map(_), do: :error

  defp live_ancestor?([boot, pid, birth], uid)
       when is_binary(boot) and is_integer(pid) and pid > 1 and is_binary(birth) do
    with {:ok, current} <- File.read("/proc/sys/kernel/random/boot_id"),
         true <- String.trim(current) == boot,
         {self_pid, ""} <- Integer.parse(System.pid()),
         {:ok, ^birth, _} <- process_identity(pid, uid) do
      ancestor?(self_pid, pid, uid, MapSet.new())
    else
      _ -> false
    end
  end

  defp live_ancestor?(_, _), do: false
  defp ancestor?(pid, pid, _uid, _seen), do: true

  defp ancestor?(pid, target, uid, seen) when pid > 1 do
    with false <- MapSet.member?(seen, pid),
         {:ok, _, parent} <- process_identity(pid, uid) do
      ancestor?(parent, target, uid, MapSet.put(seen, pid))
    else
      _ -> false
    end
  end

  defp ancestor?(_, _, _, _), do: false

  # PID path is an integer from the actual VM or Linux parent identity.
  # sobelow_skip ["Traversal.FileModule"]
  defp process_identity(pid, uid) do
    path = "/proc/#{pid}"

    with {:ok, %File.Stat{uid: ^uid}} <- File.stat(path),
         {:ok, stat} <- File.read(Path.join(path, "stat")),
         fields = stat |> String.split(")") |> List.last() |> String.split(),
         state when state != "Z" and is_binary(state) <- Enum.at(fields, 0),
         parent when is_binary(parent) <- Enum.at(fields, 1),
         {parent, ""} <- Integer.parse(parent),
         birth when is_binary(birth) <- Enum.at(fields, 19) do
      {:ok, birth, parent}
    else
      _ -> :error
    end
  end

  defp source_identity do
    root = File.cwd!()

    with ^root <- git_value(["rev-parse", "--show-toplevel"]),
         head when is_binary(head) <- git_value(["rev-parse", "HEAD"]),
         tree when is_binary(tree) <- git_value(["rev-parse", "HEAD^{tree}"]),
         "" <- git_value(["status", "--porcelain", "--untracked-files=normal"]) do
      {root, head, tree}
    else
      _ -> :error
    end
  end

  defp git_value(args) do
    clear_git_env =
      for {key, _} <- System.get_env(), String.starts_with?(key, "GIT_"), do: {key, nil}

    case System.cmd(
           "git",
           ["--no-replace-objects", "--no-optional-locks", "-c", "core.fsmonitor=false" | args],
           env:
             clear_git_env ++ [{"GIT_CONFIG_NOSYSTEM", "1"}, {"GIT_CONFIG_GLOBAL", "/dev/null"}],
           stderr_to_stdout: true
         ) do
      {value, 0} -> String.trim(value)
      _ -> :error
    end
  end

  defp workstation_hostname do
    System.cmd("hostname", [], stderr_to_stdout: true) |> command_result()
  end

  defp workstation_uid do
    System.cmd("id", ["-u"], stderr_to_stdout: true) |> command_result() |> uid_number()
  end

  defp command_result({value, 0}), do: String.trim(value)
  defp command_result(_), do: :error

  defp uid_number(value) when is_binary(value) do
    case Integer.parse(value) do
      {uid, ""} when uid > 0 -> uid
      _ -> :error
    end
  end

  defp uid_number(_), do: :error

  defp private_directory?(path, uid) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory, uid: ^uid, mode: mode}} -> (mode &&& 0o7777) == 0o700
      _ -> false
    end
  end

  # The pinned record and password are under the same owner-private directory.
  # Check the open inode as well as the path, as in CampaignBinding.
  # sobelow_skip ["Traversal.FileModule"]
  defp private_file(path, uid, limit) do
    with {:ok, stat = %File.Stat{type: :regular, uid: ^uid, mode: mode, links: 1, size: size}} <-
           File.lstat(path),
         true <- (mode &&& 0o7777) == 0o600 and size in 1..limit,
         {:ok, {:ok, bytes}} <- File.open(path, [:read, :binary], &read_checked(&1, stat, limit)),
         true <- is_binary(bytes) and byte_size(bytes) == size,
         {:ok, %{inode: inode, major_device: device, uid: ^uid, links: 1, mode: ^mode}} <-
           File.lstat(path),
         true <- inode == stat.inode and device == stat.major_device do
      {:ok, bytes}
    else
      _ -> :error
    end
  end

  defp read_checked(file, stat, limit) do
    %File.Stat{uid: uid, size: size, mode: mode, major_device: device, inode: inode} = stat

    case :file.read_file_info(file) do
      {:ok, {:file_info, ^size, :regular, _, _, _, _, ^mode, 1, ^device, _, ^inode, ^uid, _}} ->
        {:ok, IO.binread(file, limit + 1)}

      _ ->
        :error
    end
  end

  defp absolute?(value),
    do:
      is_binary(value) and byte_size(value) > 0 and not Regex.match?(~r/[\x00-\x1F]/, value) and
        Path.type(value) == :absolute

  defp hex?(value, length),
    do: is_binary(value) and byte_size(value) == length and Regex.match?(~r/\A[0-9a-f]+\z/, value)

  defp reject!, do: raise(ArgumentError, "Dot persistent database binding could not be verified")
end
