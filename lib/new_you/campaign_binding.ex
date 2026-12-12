defmodule NewYou.CampaignBinding do
  @moduledoc """
  Validates an owner-pinned private campaign record before DEV database access.

  The record binds the exact checkout, database identity and expiry. The owner
  supplies the SHA-256 of its exact bytes independently through the environment.
  """
  import Bitwise

  @inputs ~w(NEWYOU_CAMPAIGN_RECORD NEWYOU_CAMPAIGN_RECORD_SHA256)
  @legacy_inputs ~w(DEVCORE_CAMPAIGN_MANIFEST_PATH DEVCORE_CAMPAIGN_MANIFEST_SHA256
                    DEVCORE_CAMPAIGN_PASSWORD_FILE DEVCORE_CAMPAIGN_AUTHORIZATION_ID)
  @record_fields ~w(version allocation_id generation expires_at project_root project_source
                    project_tree database runtime_role expected_owner host port marker password_file)

  @doc "Returns the campaign binding or rejects an incomplete or invalid opt-in."
  def load!(env, opts \\ []) do
    get_env = Keyword.get(opts, :get_env, &System.get_env/1)

    legacy? =
      Enum.any?(@legacy_inputs, &(not is_nil(get_env.(&1)))) or
        Enum.any?(System.get_env(), fn {name, _} ->
          String.starts_with?(name, "DEVCORE_CAMPAIGN_")
        end)

    case {legacy?, Enum.map(@inputs, get_env)} do
      {false, [nil, nil]} -> nil
      {false, [record, digest]} when env == :dev -> read_binding!(record, digest, opts)
      _ -> reject!()
    end
  end

  @doc false
  def receiver_options(enabled?) when is_boolean(enabled?) do
    [
      server: enabled?,
      http: [ip: {127, 0, 0, 1}],
      code_reloader: false,
      debug_errors: false,
      live_reload: [],
      watchers: nil,
      force_watchers: false
    ]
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
      after_connect: &NewYou.CampaignConnection.after_connect!(&1, binding),
      after_connect_timeout: 4_000
    ]
  end

  @doc false
  def configure_connection(opts, binding) do
    if opts[:hostname] == "127.0.0.1" and opts[:port] == binding.port and
         opts[:database] == binding.database and opts[:username] == binding.runtime_role and
         opts[:password] == binding.password and
         Enum.all?([:socket, :socket_dir, :endpoints], &is_nil(opts[&1])) and
         System.system_time(:second) < binding.expires_at do
      opts
    else
      {:error, ArgumentError.exception("DevCore campaign connection options rejected")}
    end
  end

  @doc false
  def probe!(binding) do
    with {:ok, _} <- Application.ensure_all_started(:postgrex),
         opts = Keyword.delete(repo_options(binding), :after_connect),
         {:ok, connection} <- Postgrex.start_link(opts) do
      try do
        NewYou.CampaignConnection.verify!(connection, binding)
      after
        GenServer.stop(connection)
      end
    else
      _ -> reject!()
    end
  end

  @doc false
  def arm_expiry!(binding) do
    delay = binding.expires_at * 1_000 - System.system_time(:millisecond)

    if delay <= 0, do: reject!()

    # The supervised campaign BEAM owns only this allocation. Close even
    # already checked-out sockets when the approved execution window ends.
    case :timer.apply_after(delay, System, :halt, [1]) do
      {:ok, _timer} -> :ok
      _ -> reject!()
    end
  end

  defp read_binding!(path, digest, opts) do
    now = Keyword.get_lazy(opts, :now, fn -> System.system_time(:second) end)

    with true <- absolute?(path) and hex?(digest, 64),
         {uid, 0} <- System.cmd("id", ["-u"]),
         {uid, ""} <- Integer.parse(String.trim(uid)),
         true <- private_directory?(Path.dirname(path), uid),
         {:ok, json} <- private_file(path, uid, 65_536),
         true <- Base.encode16(:crypto.hash(:sha256, json), case: :lower) == digest,
         {:ok, record} <- Jason.decode(json),
         true <- valid_record?(record, now),
         {root, head, tree} <-
           Keyword.get_lazy(opts, :source, fn -> source_identity(File.cwd!()) end),
         %{"project_root" => ^root, "project_source" => ^head, "project_tree" => ^tree} <- record,
         password_path = record["password_file"],
         true <- private_directory?(Path.dirname(password_path), uid),
         {:ok, bytes} <- private_file(password_path, uid, 256),
         password = String.trim_trailing(bytes, "\n"),
         true <- Regex.match?(~r/\A[0-9a-f]{48,128}\z/, password) do
      %{
        allocation_id: record["allocation_id"],
        ledger_directory:
          Path.join(Path.dirname(password_path), "paystack-ledger-" <> record["allocation_id"]),
        database: record["database"],
        runtime_role: record["runtime_role"],
        expected_owner: record["expected_owner"],
        marker: record["marker"],
        expires_at: record["expires_at"],
        port: record["port"],
        password: password
      }
    else
      _ -> reject!()
    end
  end

  defp valid_record?(
         %{
           "version" => 1,
           "host" => "127.0.0.1",
           "port" => 55_438,
           "database" => "new_you_campaign",
           "runtime_role" => "new_you_campaign_app",
           "expected_owner" => "devcore_campaign_admin",
           "allocation_id" => allocation,
           "generation" => generation,
           "expires_at" => expiry
         } = record,
         now
       )
       when is_integer(expiry) and now < expiry do
    Enum.sort(Map.keys(record)) == Enum.sort(@record_fields) and
      allocation != generation and Enum.all?([allocation, generation], &hex?(&1, 32)) and
      Enum.all?(~w(project_source project_tree), &hex?(record[&1], 40)) and
      Enum.all?(~w(project_root password_file), &absolute?(record[&1])) and
      record["marker"] == "newyou-campaign:" <> allocation
  end

  defp valid_record?(_, _), do: false

  if Mix.env() == :dev do
    @doc false
    def list_approval(feed) when feed in [:payment, :refund] do
      with %{ledger_directory: directory} <- Application.get_env(:new_you, :campaign_binding),
           {user, 0} <- System.cmd("id", ["-u"]),
           {uid, ""} <- Integer.parse(String.trim(user)),
           true <- private_directory?(directory, uid) do
        private_file(Path.join(directory, "list-#{feed}.json"), uid, 4096)
      else
        _ -> :error
      end
    end
  end

  defp private_directory?(path, uid) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory, uid: ^uid, mode: mode}} -> (mode &&& 0o7777) == 0o700
      _ -> false
    end
  end

  # Paths are fixed under UID-owned private directories. Check the opened inode
  # before reading and confirm the path still identifies it after the read.
  # sobelow_skip ["Traversal.FileModule"]
  defp private_file(path, uid, limit) do
    with {:ok, stat = %File.Stat{type: :regular, uid: ^uid, mode: mode, links: 1, size: size}} <-
           File.lstat(path),
         true <- (mode &&& 0o7777) == 0o600 and size in 1..limit,
         {:ok, {:ok, bytes}} <-
           File.open(path, [:read, :binary], &read_checked_file(&1, stat, limit)),
         true <- is_binary(bytes) and byte_size(bytes) == size,
         {:ok, %{inode: inode, major_device: device, uid: ^uid, links: 1, mode: ^mode}} <-
           File.lstat(path),
         true <- inode == stat.inode and device == stat.major_device do
      {:ok, bytes}
    else
      _ -> :error
    end
  end

  defp read_checked_file(file, stat, limit) do
    %File.Stat{uid: uid, size: size, mode: mode, major_device: device, inode: inode} = stat

    case :file.read_file_info(file) do
      {:ok, {:file_info, ^size, :regular, _, _, _, _, ^mode, 1, ^device, _, ^inode, ^uid, _}} ->
        {:ok, IO.binread(file, limit + 1)}

      _ ->
        :error
    end
  end

  @doc false
  def source_identity(root) do
    with {top, 0} <- git(root, ["rev-parse", "--show-toplevel"]),
         true <- String.trim(top) == root,
         {head, 0} <- git(root, ["rev-parse", "HEAD"]),
         {tree, 0} <- git(root, ["rev-parse", "HEAD^{tree}"]),
         {"", 0} <- git(root, ["ls-files", "--others", "--exclude-standard", "-z"]),
         {"", 0} <- git(root, ["diff-index", "--cached", "--name-only", "-z", "HEAD", "--"]),
         {entries, 0} <- git(root, ["ls-tree", "-rz", "HEAD"]),
         true <- Enum.all?(String.split(entries, <<0>>, trim: true), &matches_blob?(root, &1)) do
      {root, String.trim(head), String.trim(tree)}
    else
      _ -> :error
    end
  end

  # SHA-1 reproduces this repository's Git blob identifiers. The record digest uses SHA-256.
  # sobelow_skip ["Crypto.WeakHash"]
  defp matches_blob?(root, entry) do
    with [metadata, relative] <- String.split(entry, "\t", parts: 2),
         [mode, "blob", expected] <- String.split(metadata, " "),
         true <- Path.type(relative) == :relative and ".." not in Path.split(relative),
         path = Path.join(root, relative),
         true <- checkout_directory?(root, Path.dirname(path)),
         {:ok, stat} <- File.lstat(path),
         {:ok, bytes} <- blob_bytes(path, mode, stat) do
      blob = :crypto.hash(:sha, ["blob ", Integer.to_string(byte_size(bytes)), <<0>>, bytes])
      Base.encode16(blob, case: :lower) == expected
    else
      _ -> false
    end
  end

  defp checkout_directory?(root, root), do: true
  defp checkout_directory?(_root, "/"), do: false

  defp checkout_directory?(root, path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory}} -> checkout_directory?(root, Path.dirname(path))
      _ -> false
    end
  end

  defp blob_bytes(path, "120000", %File.Stat{type: :symlink}), do: File.read_link(path)

  # The path comes from the approved Git tree and its parent directories were
  # checked inside the checkout. Only regular files reach File.read/1 here.
  # sobelow_skip ["Traversal.FileModule"]
  defp blob_bytes(path, mode, %File.Stat{type: :regular, mode: permissions})
       when mode in ["100644", "100755"] do
    executable? = (permissions &&& 0o100) != 0
    if executable? == (mode == "100755"), do: File.read(path), else: :error
  end

  defp blob_bytes(_, _, _), do: :error

  defp git(root, args) do
    clear_git_env =
      for {key, _} <- System.get_env(), String.starts_with?(key, "GIT_"), do: {key, nil}

    System.cmd(
      "git",
      [
        "--no-replace-objects",
        "--no-optional-locks",
        "-c",
        "core.fsmonitor=false",
        "-c",
        "core.hooksPath=/dev/null" | args
      ],
      env: clear_git_env ++ [{"GIT_CONFIG_NOSYSTEM", "1"}, {"GIT_CONFIG_GLOBAL", "/dev/null"}],
      cd: root,
      stderr_to_stdout: true
    )
  end

  defp absolute?(value), do: campaign_string?(value) and Path.type(value) == :absolute

  defp campaign_string?(value),
    do: is_binary(value) and byte_size(value) > 0 and not Regex.match?(~r/[\x00-\x1F]/, value)

  defp hex?(value, length),
    do: is_binary(value) and byte_size(value) == length and Regex.match?(~r/\A[0-9a-f]+\z/, value)

  defp reject!, do: raise(ArgumentError, "DevCore campaign binding could not be verified")
end
