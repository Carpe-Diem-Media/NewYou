defmodule NewYou.CampaignBinding do
  @moduledoc """
  Validates the DevCore owner-approved retained campaign registry for DEV.

  DevCore verifies the owner receipt before issuing the process-local inputs.
  This reader checks that the active registry, approval and clean checkout
  agree before any credentials reach the Repo. The workstation owner and the
  DevCore supervisor are the local trust boundary.
  """
  import Bitwise

  @inputs ~w(DEVCORE_CAMPAIGN_MANIFEST_PATH DEVCORE_CAMPAIGN_MANIFEST_SHA256
             DEVCORE_CAMPAIGN_PASSWORD_FILE DEVCORE_CAMPAIGN_AUTHORIZATION_ID)
  @manifest_fields ~w(version allocation_id generation issued_at expires_at devcore_source
                      devcore_root project_source project_tree project_root executable_sha256
                      image_id container_name volume_name port admin_file app_file expected_owner
                      database runtime_role marker)
  @approval_url ~r/\Ahttps:\/\/github\.com\/Carpe-Diem-Media\/devcore-project\/(?:pull|issues)\/[1-9][0-9]*#issuecomment-[1-9][0-9]*\z/

  @doc "Returns the exact approved campaign binding or rejects a partial or invalid opt-in."
  def load!(env, opts \\ []) do
    get_env = Keyword.get(opts, :get_env, &System.get_env/1)

    case Enum.map(@inputs, get_env) do
      [nil, nil, nil, nil] ->
        nil

      [registry, digest, password_path, authorization] when env == :dev ->
        read_binding!(registry, digest, password_path, authorization, opts)

      _ ->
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

  defp read_binding!(registry, digest, password_path, authorization, opts) do
    now = Keyword.get_lazy(opts, :now, fn -> System.system_time(:second) end)
    get_env = Keyword.get(opts, :get_env, &System.get_env/1)

    state_root =
      Keyword.get_lazy(opts, :state_root, fn ->
        Path.join(System.user_home!(), ".local/state/devcore-verification-v1")
      end)

    with true <- registry == Path.join(state_root, "campaign-registry.json"),
         true <- absolute?(password_path),
         true <- hex?(digest, 64),
         true <- is_binary(authorization) and Regex.match?(@approval_url, authorization),
         {uid, 0} <- System.cmd("id", ["-u"]),
         {uid, ""} <- Integer.parse(String.trim(uid)),
         true <- private_directory?(state_root, uid),
         {:ok, json} <- private_file(registry, uid, 65_536),
         {:ok,
          %{
            "version" => 1,
            "state" => "in_use",
            "manifest" => manifest,
            "manifest_sha256" => ^digest,
            "run_intent" => run_intent,
            "run_approval" => run_approval,
            "approval" => %{
              "author" => "JCSchoeman96",
              "url" => ^authorization,
              "verified_at" => verified_at
            }
          }} <- Jason.decode(json),
         true <- valid_manifest?(manifest, verified_at, now, password_path),
         true <- manifest["generation"] == get_env.("DEVCORE_VERIFY_GENERATION"),
         true <- approved_run?(run_intent, run_approval, manifest, digest, now),
         secret_root = Path.join(state_root, "campaign-secrets-" <> manifest["allocation_id"]),
         true <- private_directory?(secret_root, uid),
         true <- manifest["admin_file"] == Path.join(secret_root, "admin-password"),
         true <- password_path == Path.join(secret_root, "app-password"),
         true <- manifest_digest(manifest) == digest,
         {root, head, tree} <-
           Keyword.get_lazy(opts, :source, fn -> source_identity(File.cwd!()) end),
         %{"project_root" => ^root, "project_source" => ^head, "project_tree" => ^tree} <-
           manifest,
         {:ok, bytes} <- private_file(password_path, uid, 256),
         password = String.trim_trailing(bytes, "\n"),
         true <- Regex.match?(~r/\A[0-9a-f]{48,128}\z/, password) do
      %{
        database: manifest["database"],
        runtime_role: manifest["runtime_role"],
        expected_owner: manifest["expected_owner"],
        marker: manifest["marker"],
        expires_at: run_intent["expires_at"],
        port: manifest["port"],
        password: password
      }
    else
      _ -> reject!()
    end
  end

  defp valid_manifest?(manifest, verified_at, now, password_path) when is_map(manifest) do
    allocation = manifest["allocation_id"]
    generation = manifest["generation"]

    Enum.sort(Map.keys(manifest)) == Enum.sort(@manifest_fields) and
      manifest["version"] == 1 and hex?(allocation, 32) and hex?(generation, 32) and
      allocation != generation and
      valid_window?(manifest["issued_at"], verified_at, now, manifest["expires_at"]) and
      valid_source_fields?(manifest) and
      valid_target?(manifest, allocation, generation, password_path)
  end

  defp valid_manifest?(_, _, _, _), do: false

  defp valid_source_fields?(manifest) do
    Enum.all?(~w(devcore_source project_source project_tree), &hex?(manifest[&1], 40)) and
      hex?(manifest["executable_sha256"], 64) and
      image_id?(manifest["image_id"]) and
      Enum.all?(~w(devcore_root project_root admin_file), &absolute?(manifest[&1]))
  end

  defp valid_target?(
         %{
           "port" => 55_438,
           "database" => "new_you_campaign",
           "runtime_role" => "new_you_campaign_app",
           "expected_owner" => "devcore_campaign_admin",
           "app_file" => password_path
         } = manifest,
         allocation,
         generation,
         password_path
       ) do
    manifest["container_name"] == "devcore-campaign-" <> generation and
      manifest["volume_name"] == "devcore-campaign-" <> allocation and
      manifest["marker"] == "newyou-campaign:" <> allocation and
      manifest["admin_file"] != password_path
  end

  defp valid_target?(_, _, _, _), do: false

  defp valid_window?(issued, verified, now, expires)
       when is_integer(issued) and is_integer(verified) and is_integer(expires),
       do: issued <= verified and verified <= now and now < expires

  defp valid_window?(_, _, _, _), do: false

  defp approved_run?(
         %{
           "version" => 1,
           "action" => "run",
           "manifest_sha256" => digest,
           "allocation_id" => allocation,
           "generation" => generation,
           "argv" => [program | _],
           "expires_at" => expires
         } = intent,
         %{
           "author" => "JCSchoeman96",
           "url" => url,
           "intent_sha256" => intent_digest,
           "verified_at" => verified
         },
         %{"allocation_id" => allocation, "generation" => generation} = manifest,
         digest,
         now
       ) do
    map_size(intent) == 7 and absolute?(program) and
      Enum.all?(intent["argv"], &campaign_string?/1) and
      valid_window?(manifest["issued_at"], verified, now, expires) and
      expires <= manifest["expires_at"] and valid_approval_url?(url) and
      intent_digest == manifest_digest(intent)
  end

  defp approved_run?(_, _, _, _, _), do: false

  defp valid_approval_url?(url), do: is_binary(url) and Regex.match?(@approval_url, url)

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
  def manifest_digest(manifest) do
    canonical = manifest |> Enum.sort() |> Jason.OrderedObject.new() |> Jason.encode!()
    :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)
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

  # SHA-1 reproduces this repository's Git blob identifiers. The independent
  # proposal and run approval digests use SHA-256.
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

  defp image_id?("sha256:" <> digest), do: hex?(digest, 64)
  defp image_id?(_), do: false

  defp absolute?(value), do: campaign_string?(value) and Path.type(value) == :absolute

  defp campaign_string?(value),
    do: is_binary(value) and byte_size(value) > 0 and not Regex.match?(~r/[\x00-\x1F]/, value)

  defp hex?(value, length),
    do: is_binary(value) and byte_size(value) == length and Regex.match?(~r/\A[0-9a-f]+\z/, value)

  defp reject!, do: raise(ArgumentError, "DevCore campaign binding could not be verified")
end
