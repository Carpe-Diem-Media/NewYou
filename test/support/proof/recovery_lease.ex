defmodule NewYou.Proof.RecoveryLease do
  @moduledoc false
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Identity.Recovery
  alias NewYou.Repo

  @closures ~w(checkout_deadline owner_checkin none unknown unobserved)a
  @operations ~w(none unknown request_locked resume_verified_channel issue_proof binding transition)a
  @errors ~w(unobserved none unknown lease_lost checkout_failed connection_error database_conflict constraint_error database_error)a
  @maximum 9_999_999

  def hosted?, do: System.get_env("GITHUB_ACTIONS") == "true"

  # The provisioner installs the random marker on its newly created database.
  # Both processes must see it and the same committed case/operation pair.
  def verify_fixture!(case_id, operation_id) do
    marker = System.get_env("P815_JOB_DATABASE")

    unless valid_job?(marker) and expected_endpoint?(Repo.config()),
      do: raise("Recovery disposable job context unavailable")

    verified =
      match?(
        %{rows: [[true]]},
        Repo.query!(
          """
          SELECT current_database() = 'new_you_test' AND current_user = 'new_you_test'
            AND current_setting('newyou.p815_job', true) = $1
            AND EXISTS (SELECT 1 FROM recovery_cases WHERE id = $2 AND operation_id = $3)
          """,
          [marker, Ecto.UUID.dump!(case_id), Ecto.UUID.dump!(operation_id)],
          log: false
        )
      )

    unless verified, do: raise("Recovery disposable job database verification failed")
    :ok
  end

  defp valid_job?(marker) do
    hosted?() and hosted_event?() and disposable_runner?() and
      is_binary(marker) and Regex.match?(~r/\A[0-9a-f]{32}\z/, marker)
  end

  defp hosted_event? do
    case System.get_env("GITHUB_EVENT_NAME") do
      "pull_request" ->
        true

      "merge_group" ->
        # The route authenticates actual queue membership. This child keeps
        # the same event/checkout receipt and its original database proof.
        with path when is_binary(path) <- System.get_env("GITHUB_EVENT_PATH"),
             {:ok, raw} <- File.read(path),
             {:ok, event} <- Jason.decode(raw),
             value when is_binary(value) <- System.get_env("CI_PAIR"),
             {:ok, binding} <- Jason.decode(value) do
          valid_group_context?(System.get_env(), event, binding)
        else
          _ -> false
        end

      _ ->
        false
    end
  end

  @doc false
  def valid_group_context?(env, event, binding)
      when is_map(env) and is_map(event) and is_map(binding) do
    with %{
           "action" => "checks_requested",
           "repository" => %{"id" => 1_332_946_467, "full_name" => "Carpe-Diem-Media/NewYou"},
           "merge_group" => %{
             "head_sha" => head,
             "head_ref" => ref,
             "base_ref" => "refs/heads/well-571-merge-queue-pilot",
             "base_sha" => base,
             "head_commit" => %{"id" => head, "tree_id" => tree}
           }
         } <- event,
         %{
           "kind" => "merge-group-pair-v3",
           "event" => "merge_group",
           "repository" => "Carpe-Diem-Media/NewYou",
           "repository_id" => 1_332_946_467,
           "head_repository_id" => 1_332_946_467,
           "sha" => ^head,
           "head" => ^head,
           "tree" => ^tree,
           "event_base" => ^base,
           "group_ref" => ^ref,
           "base_ref" => "well-571-merge-queue-pilot",
           "queue_id" => queue_id,
           "policy" => %{
             "schema" => "newyou-pilot-broker-admin-policy/v2",
             "repository_id" => 1_332_946_467,
             "queue_id" => queue_id,
             "authority_app_id" => app_id
           },
           "run" => run,
           "attempt" => attempt,
           "entries" => entries
         } <- binding do
      not Map.has_key?(event, "pull_request") and not Map.has_key?(binding, "pr") and
        valid_group_queue?(queue_id) and valid_authority_app?(env, app_id) and
        valid_group_identity?(head, tree, base, ref, run, attempt) and
        valid_group_members?(entries, head, tree, base) and
        valid_group_env?(env, head, ref, run, attempt)
    else
      _ -> false
    end
  end

  def valid_group_context?(_, _, _), do: false

  defp valid_authority_app?(env, app_id) do
    with true <- is_integer(app_id) and app_id > 0 and app_id != 15_368,
         raw when is_binary(raw) <- env["NEWYOU_QUEUE_AUTHORITY_APP"],
         {:ok,
          %{
            "id" => ^app_id,
            "installation_id" => installation,
            "slug" => slug,
            "repository_id" => 1_332_946_467
          } = app} <- Jason.decode(raw) do
      map_size(app) == 4 and is_integer(installation) and installation > 0 and
        is_binary(slug) and Regex.match?(~r/\A[a-z0-9-]+\z/, slug)
    else
      _ -> false
    end
  end

  defp valid_group_queue?(queue_id), do: is_binary(queue_id) and byte_size(queue_id) > 0

  defp valid_group_identity?(head, tree, base, ref, run, attempt) do
    prefix = "refs/heads/gh-readonly-queue/well-571-merge-queue-pilot/"

    Enum.all?([head, tree, base], &valid_sha?/1) and is_binary(ref) and
      String.starts_with?(ref, prefix) and byte_size(ref) > byte_size(prefix) and
      is_integer(run) and run > 0 and is_integer(attempt) and attempt > 0
  end

  defp valid_group_members?(entries, head, tree, base) when is_list(entries) do
    length(entries) in 1..2 and
      match?(%{"candidate" => ^head, "tree" => ^tree, "base" => ^base}, List.last(entries))
  end

  defp valid_group_members?(_, _, _, _), do: false

  defp valid_group_env?(env, head, ref, run, attempt) do
    expected = %{
      "GITHUB_ACTIONS" => "true",
      "RUNNER_ENVIRONMENT" => "github-hosted",
      "GITHUB_EVENT_NAME" => "merge_group",
      "GITHUB_REPOSITORY" => "Carpe-Diem-Media/NewYou",
      "GITHUB_REPOSITORY_ID" => "1332946467",
      "GITHUB_SHA" => head,
      "GITHUB_REF" => ref,
      "GITHUB_RUN_ID" => Integer.to_string(run),
      "GITHUB_RUN_ATTEMPT" => Integer.to_string(attempt)
    }

    Enum.all?(expected, fn {key, value} -> env[key] == value end)
  end

  defp valid_sha?(value) when is_binary(value), do: Regex.match?(~r/\A[0-9a-f]{40}\z/, value)

  defp valid_sha?(_), do: false

  defp disposable_runner? do
    case System.get_env("RUNNER_ENVIRONMENT") do
      "github-hosted" ->
        true

      "self-hosted" ->
        System.get_env("P815_BLACKSMITH_RUNNER") == "true" and
          String.starts_with?(System.get_env("RUNNER_NAME", ""), "blacksmith-")

      _ ->
        false
    end
  end

  defp expected_endpoint?(config) do
    config[:hostname] == "127.0.0.1" and config[:port] == 55433 and
      config[:database] == "new_you_test" and config[:username] == "new_you_test"
  end

  def observe(input, callback) do
    ordinal = Map.get(input, "ordinal", 0)
    mode = Map.get(input, "lease_probe", "observe")
    verify_fixture!(input["case_id"], input["operation_id"])
    true = mode in ~w(observe baseline expiry checkin)
    probe = if mode != "baseline", do: monitor_proxy()
    if mode in ~w(expiry checkin) and is_nil(probe), do: raise("Recovery proxy unavailable")
    Process.put(__MODULE__, %{mode: mode, probe: probe, operation: :unknown, first: nil})

    try do
      result = callback.()
      state = Process.get(__MODULE__)
      closure = closure(state)
      {operation, error, query_us} = first_failure(state)
      pre = duration(state, :before_transact, :transaction_entered)
      post = duration(state, :transaction_entered, :finished)
      IO.puts("P815_LEASE #{ordinal} #{closure} #{operation} #{error} #{pre} #{post} #{query_us}")
      result
    after
      if probe, do: Process.demonitor(elem(probe, 1), [:flush])
      Process.delete(__MODULE__)
    end
  end

  defp monitor_proxy do
    %{pid: pool} = Ecto.Adapter.lookup_meta(Repo)
    {:monitored_by, owners} = Process.info(self(), :monitored_by)

    proxies =
      for %{source: {:proxy, pid}} <-
            DBConnection.get_connection_metrics(pool, pool: DBConnection.Ownership),
          pid in owners,
          do: pid

    case proxies do
      [proxy] -> {proxy, Process.monitor(proxy), DBConnection.Util.inspect_pid(self())}
      _ -> nil
    end
  end

  def stage(stage) do
    NewYou.Proof.RecoveryBudget.stage(if stage == :request_locked, do: :account, else: stage)

    if state = Process.get(__MODULE__) do
      state =
        case stage do
          clock when clock in [:before_transact, :transaction_entered, :finished] ->
            Map.put(state, clock, System.monotonic_time(:microsecond))

          op when op in @operations ->
            %{state | operation: op}

          _ ->
            state
        end

      Process.put(__MODULE__, state)
    end

    :ok
  end

  defp first_failure(%{mode: "baseline"}), do: {:none, :unobserved, -1}
  defp first_failure(state), do: state.first || {:none, :none, -1}

  # Inject before the first Account query so a natural issuance timeout cannot
  # preempt the intended non-timeout control.
  def calibrate_at_entry, do: inject(Process.get(__MODULE__))

  # Only the calibration child deliberately holds or checks in its own lease.
  defp inject(%{mode: "expiry"}),
    do: Process.sleep(Recovery.request_transaction_timeout_ms() + 50)

  defp inject(%{mode: "checkin", probe: {pid, _, _}}) do
    ref = Process.monitor(pid)

    try do
      :ok = Sandbox.checkin(Repo)

      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      after
        500 -> raise "Recovery owner check-in unconfirmed"
      end
    after
      Process.demonitor(ref, [:flush])
    end
  end

  defp inject(_), do: :ok

  def failure(category, measurements) do
    case Process.get(__MODULE__) do
      %{first: nil, mode: mode} = state when mode != "baseline" ->
        us =
          case measurements[:total_time] do
            n when is_integer(n) and n >= 0 ->
              min(System.convert_time_unit(n, :native, :microsecond), @maximum)

            _ ->
              -1
          end

        Process.put(__MODULE__, %{state | first: {state.operation, category || :unknown, us}})

      _ ->
        :ok
    end
  end

  defp duration(state, first, last) do
    case state do
      %{^first => a, ^last => b} -> min(max(b - a, 0), @maximum)
      _ -> -1
    end
  end

  defp closure(%{mode: "baseline"}), do: :unobserved
  defp closure(%{probe: nil}), do: :unknown

  defp closure(%{probe: {pid, ref, client}, first: first}) do
    receive do
      {:DOWN, ^ref, :process, ^pid, reason} -> classify(reason, client)
    after
      0 -> if(first == nil and Process.alive?(pid), do: :none, else: :unknown)
    end
  end

  def classify({:shutdown, %DBConnection.ConnectionError{message: msg}}, client) do
    deadline = Recovery.request_transaction_timeout_ms()

    timeout_line =
      "client #{client} timed out because it queued and checked out the connection for longer than #{deadline}ms"

    case :binary.split(msg, "\n") |> hd() do
      ^timeout_line ->
        :checkout_deadline

      line when line == client <> " checked in the connection owned by " <> client ->
        :owner_checkin

      _ ->
        :unknown
    end
  end

  def classify(_, _), do: :unknown

  def parse("P815_LEASE " <> fields) when byte_size(fields) < 120 do
    with [ordinal, c, op, err, pre, post, query] <- :binary.split(fields, " ", [:global]),
         true <- Regex.match?(~r/\A[0-9]\z/, ordinal),
         closure when not is_nil(closure) <- allowed(c, @closures),
         operation when not is_nil(operation) <- allowed(op, @operations),
         error when not is_nil(error) <- allowed(err, @errors),
         [a, b, d] <-
           for(
             value <- [pre, post, query],
             {n, ""} <- [Integer.parse(value)],
             n in -1..@maximum,
             do: n
           ) do
      [
        %{
          ordinal: String.to_integer(ordinal),
          closure: closure,
          operation: operation,
          error: error,
          pre_callback_us: a,
          callback_to_result_us: b,
          query_total_us: d
        }
      ]
    else
      _ -> []
    end
  end

  def parse(_), do: []
  defp allowed(value, atoms), do: Enum.find(atoms, &(Atom.to_string(&1) == value))
end
