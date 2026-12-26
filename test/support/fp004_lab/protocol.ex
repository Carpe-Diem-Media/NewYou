defmodule NewYou.FP004Lab.Protocol do
  @moduledoc """
  Closed, nonclinical disposable-TEST protocol. The fixed cases carry no subject data.
  `current_locked/4` requires an outer Ash transaction and retains the scope lock
  until that transaction completes. Combined probes lock Health Authority before
  Protocol Scope. Health refuses the reverse order in the same transaction.
  A decision can be shared across fixtures. The closure retains its subject only
  in memory and provides no durable binding or restart guarantee.
  It does not authorize any product action.
  """
  alias NewYou.FP004Lab.Protocol.{Decision, Impact, Obligation, Scope, Version}
  alias NewYou.{FP004Lab, Repo}
  require Ash.Query

  @oracle %{
    a: :eligible_automated,
    b: :general_wellness_only,
    c: :professional_review_required,
    d: :insufficient_information
  }
  @owners %{
    scope_bundle_replay: :owner_bundle_replay,
    scope_bundle_stale: :owner_bundle_stale,
    scope_bundle_exclusions: :owner_bundle_exclusions,
    scope_bundle_conditional: :owner_bundle_conditional,
    scope_bundle_browser: :owner_bundle_browser,
    scope_bundle_refund: :owner_bundle_refund,
    scope_a: :owner_a,
    scope_b: :owner_b,
    scope_orders: :owner_orders,
    scope_label: :owner_label,
    scope_clock: :owner_clock,
    scope_reverse: :owner_reverse,
    scope_impact: :owner_impact,
    scope_impact_protocol: :owner_impact_protocol,
    scope_min_obs: :owner_min_obs,
    scope_min_obs_rotate: :owner_min_obs_rotate
  }

  # The disposable schema uses the same closed pairs as the runtime.
  def fixture_owners, do: @owners

  def setup(scope, owner) do
    if @owners[scope] == owner and not is_nil(owner) do
      transaction(fn -> create_scope(scope, owner, %{}) end)
    else
      {:error, :denied}
    end
  end

  # Workspace fixtures establish their subject/right association at setup.
  def setup(scope, owner, {subject, right}) do
    with true <- @owners[scope] == owner and not is_nil(owner),
         {:ok, ^subject} <- Ecto.UUID.cast(subject),
         {:ok, ^right} <- Ecto.UUID.cast(right) do
      transaction(fn -> create_scope(scope, owner, %{subject: subject, right: right}) end)
    else
      _ -> {:error, :denied}
    end
  end

  def setup(_, _, _), do: {:error, :denied}

  defp create_scope(scope, owner, binding) do
    with {:ok, _} <-
           Ash.create(Scope, Map.merge(%{scope: scope, owner: owner}, binding),
             action: :setup,
             authorize?: false
           ),
         do: :ok
  end

  # Advance only this scope's TEST clock. Readers observe the floor under the
  # same row lock, and advancing time can never revive an expired version.
  def advance_clock(scope, owner, %DateTime{} = instant) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- future?(s, instant),
           {:ok, _} <- Ash.update(s, %{clock_floor: instant}, action: :change, authorize?: false) do
        :ok
      else
        error -> reject(error)
      end
    end)
  end

  def approve(scope, owner, version, %DateTime{} = expiry) when version in [1, 2] do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- version > s.highest_version and future?(s, expiry),
           {:ok, nil} <- version(scope, version),
           {:ok, _} <-
             Ash.create(Version, %{scope: scope, version: version, expires_at: expiry},
               action: :approve,
               authorize?: false
             ) do
        :ok
      else
        error -> reject(error)
      end
    end)
  end

  def approve(_, _, _, _), do: {:error, :denied}

  def activate(scope, owner, version) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- version in [1, 2] and version > s.highest_version,
           {:ok, %Version{} = v} <- version(scope, version),
           true <- future?(s, v.expires_at),
           {:ok, _} <-
             Ash.update(
               s,
               %{active_version: version, highest_version: version, current_decision_id: nil},
               action: :change,
               authorize?: false
             ) do
        :ok
      else
        error -> reject(error)
      end
    end)
  end

  def withdraw(scope, owner, version) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- s.active_version == version and not is_nil(version),
           {:ok, nil} <- __MODULE__.Audit.obligation(scope, version),
           {:ok, obligation} <-
             Ash.create(Obligation, %{scope: scope, version: version, event: :withdrawn},
               action: :establish,
               authorize?: false
             ),
           {:ok, _} <-
             Ash.update(
               s,
               %{
                 active_version: nil,
                 current_decision_id: nil,
                 withdrawals: Map.put(s.withdrawals, Integer.to_string(version), obligation.id)
               },
               action: :change,
               authorize?: false
             ) do
        :ok
      else
        error -> reject(error)
      end
    end)
  end

  # nil means the worker observed no current decision for this version.
  def evaluate(scope, owner, ver, fixture_case, context, expected_id \\ nil) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- s.active_version == ver and ver in [1, 2],
           {:ok, %Version{} = v} <- version(scope, ver),
           true <- future?(s, v.expires_at),
           true <- Map.has_key?(@oracle, fixture_case),
           :ok <- context_valid(context),
           {:ok, existing} <- basis(scope, ver, fixture_case, context),
           true <- not is_nil(existing) or s.current_decision_id == expected_id do
        record(s, ver, fixture_case, context, existing)
      else
        error -> reject(error)
      end
    end)
  end

  defp record(%{current_decision_id: id}, _, _, _, %Decision{id: id} = d), do: {:ok, d}
  defp record(_, _, _, _, %Decision{}), do: {:error, :denied}

  defp record(s, ver, fixture_case, context, nil) do
    attrs = %{
      scope: s.scope,
      version: ver,
      fixture_case: fixture_case,
      context: context,
      outcome: Map.fetch!(@oracle, fixture_case)
    }

    with {:ok, decision} <- Ash.create(Decision, attrs, action: :evaluate, authorize?: false),
         {:ok, _} <-
           Ash.update(s, %{current_decision_id: decision.id}, action: :change, authorize?: false) do
      {:ok, decision}
    end
  end

  @doc """
  Record one closed TEST reassessment. The opaque operation is allocated by the
  fixture before the command, not by its browser. Current Health evidence is
  read under its owner lock before taking the Protocol lock. The operation-bound
  fingerprint stores no raw Health material; the decision ID is the receipt.
  Historical rows are immutable, but cannot be replayed as current authority.
  """
  def reassess_fixture({_, _} = health, {_, _, ver} = scope, {op, _, kind} = request, mode)
      when ver in [1, 2] and is_map_key(@oracle, kind) and
             (mode == :keep or (mode == :recover and kind == :a)) do
    case Ecto.UUID.cast(op) do
      {:ok, ^op} -> run_review(fn -> review_locked(health, scope, request, mode) end)
      _ -> {:error, :denied}
    end
  end

  def reassess_fixture(_, _, _, _), do: {:error, :denied}

  defp review_locked({subject, credentials}, {scope, owner, ver}, {op, previous, kind}, mode) do
    with {:ok, basis} <- FP004Lab.fixture_basis(subject, credentials),
         {:ok, s} <- locked(scope, owner),
         true <- s.subject == subject and s.right == credentials.right,
         {:ok, existing} <- review_for(scope, op) do
      evidence = {op, subject, basis, scope, ver, previous, kind, mode}
      binding = :crypto.hash(:sha256, :erlang.term_to_binary(evidence, [:deterministic]))
      target = if mode == :recover, do: 2, else: ver

      complete_review(existing, s, {ver, target, owner, previous, mode}, {op, binding, kind})
    else
      error -> reject(error)
    end
  end

  # Roll back both the optional, pre-existing v1→v2 transition and receipt if
  # any write fails. Standalone owner calls share the same guarantee as Workspace.
  defp run_review(fun) do
    case Ash.DataLayer.transaction(Scope, fun, nil, %{type: :custom, metadata: %{}},
           rollback_on_error?: true
         ) do
      {:ok, {:ok, %Decision{} = d}} -> {:ok, d}
      {:error, :denied} -> {:error, :denied}
      _ -> {:error, :technical_failure}
    end
  end

  defp review_for(scope, op) do
    Decision
    |> Ash.Query.filter(scope == ^scope and review_operation == ^op)
    |> Ash.read_one(authorize?: false)
  end

  defp complete_review(
         %Decision{review_binding: binding} = d,
         s,
         {_, target, _, _, _},
         {_, binding, _}
       ) do
    current_decision(s, target, d.id)
  end

  defp complete_review(%Decision{}, _, _, _), do: {:error, :denied}

  defp complete_review(nil, s, {ver, target, owner, previous, mode}, {op, binding, kind}) do
    with true <- s.active_version == ver and s.current_decision_id == previous,
         {:ok, %Version{} = v} <- version(s.scope, ver),
         true <- future?(s, v.expires_at),
         :ok <- prepare_review_version(s, owner, ver, previous, mode),
         attrs = %{
           scope: s.scope,
           version: target,
           fixture_case: kind,
           context: :not_requested,
           outcome: Map.fetch!(@oracle, kind),
           review_operation: op,
           review_binding: binding
         },
         {:ok, d} <- Ash.create(Decision, attrs, action: :reassess, authorize?: false),
         {:ok, _} <-
           Ash.update(s, %{current_decision_id: d.id}, action: :change, authorize?: false) do
      {:ok, d}
    else
      error -> reject(error)
    end
  end

  defp prepare_review_version(_, _, _, _, :keep), do: :ok

  defp prepare_review_version(s, _, 2, previous, :recover) do
    case current_decision(s, 2, previous) do
      {:ok, %Decision{outcome: :eligible_automated}} -> :ok
      error -> reject(error)
    end
  end

  defp prepare_review_version(s, owner, 1, previous, :recover) do
    with {:ok, %Decision{outcome: :eligible_automated}} <- current_decision(s, 1, previous),
         :ok <- approve(s.scope, owner, 2, DateTime.add(DateTime.utc_now(), 3600)) do
      activate(s.scope, owner, 2)
    else
      error -> reject(error)
    end
  end

  @doc """
  Prepare a closed TEST probe. Only an in-memory function retains the expected
  subject and revision. Its sole effect is an equality result, never permission.
  """
  def prepare_fixture(subject, credentials, scope, owner, ver, id) do
    binding = {scope, owner, ver, id}

    with {:ok, basis} <- match_basis(subject, credentials, binding, :prepare) do
      {:ok,
       fn
         ^subject, ^credentials ->
           match_basis(subject, credentials, binding, basis)

         _, _ ->
           {:error, :denied}
       end}
    end
  end

  defp match_basis(subject, credentials, {scope, owner, ver, id}, expected) do
    transaction(fn ->
      with {:ok, basis} <- FP004Lab.fixture_basis(subject, credentials),
           {:ok, %Decision{outcome: :eligible_automated, context: :not_requested}} <-
             current_locked(scope, owner, ver, id) do
        compare_basis(basis, expected)
      else
        error -> reject(error)
      end
    end)
  end

  defp compare_basis(basis, :prepare), do: {:ok, basis}
  defp compare_basis(basis, basis), do: {:ok, :fixture_match}
  defp compare_basis(_, _), do: {:error, :denied}

  @doc """
  Prepare an exact synthetic wave. The closure keeps the expected revision in
  memory; the durable local record contains only a decision ID and revision
  fingerprint. Neither represents eligibility or invokes a consumer.
  """
  def prepare_impact_fixture(subject, credentials, scope, owner, ver, id)
      when scope in [:scope_impact, :scope_impact_protocol] do
    binding = {scope, owner, ver, id}

    with {:ok, basis} <- match_basis(subject, credentials, binding, :prepare) do
      {:ok,
       fn
         ^subject, ^credentials ->
           observe_impact(subject, credentials, binding, basis)

         _, _ ->
           {:error, :denied}
       end}
    end
  end

  def prepare_impact_fixture(_, _, _, _, _, _), do: {:error, :denied}

  defp observe_impact(subject, credentials, {scope, owner, ver, id}, expected) do
    transaction(fn ->
      # Health remains the first owner lock. A denied source cannot generate work.
      with {:ok, actual} <- FP004Lab.observe_fixture_basis(subject, credentials),
           {:ok, s} <- locked(scope, owner) do
        impact_result(current_decision(s, ver, id), actual, expected, id)
      end
    end)
  end

  defp impact_result({:ok, _}, actual, expected, _) when actual == expected, do: {:ok, :current}
  defp impact_result({:ok, _}, _, expected, id), do: record_impact(id, expected)
  defp impact_result({:error, :denied}, _, expected, id), do: record_impact(id, expected)
  defp impact_result({:error, _} = error, _, _, _), do: error

  defp record_impact(id, basis) do
    fingerprint =
      :crypto.hash(:sha256, :erlang.term_to_binary(basis)) |> Base.encode16(case: :lower)

    with {:ok, row} <-
           Impact
           |> Ash.Query.filter(decision_id == ^id and fingerprint == ^fingerprint)
           |> Ash.read_one(authorize?: false),
         {:ok, impact} <- get_or_create_impact(row, id, fingerprint) do
      {:ok, {:stale, impact.id}}
    end
  end

  defp get_or_create_impact(nil, id, fingerprint) do
    Ash.create(Impact, %{decision_id: id, fingerprint: fingerprint},
      action: :establish,
      authorize?: false
    )
  end

  defp get_or_create_impact(impact, _, _), do: {:ok, impact}

  def current_locked(scope, owner, ver, decision_id) do
    if Repo.in_transaction?() do
      case locked(scope, owner) do
        {:ok, s} -> current_decision(s, ver, decision_id)
        {:error, :denied} -> {:error, :denied}
        {:error, _} -> {:error, :technical_failure}
      end
    else
      {:error, :denied}
    end
  end

  defp current_decision(s, ver, decision_id) do
    with true <-
           s.active_version == ver and ver in [1, 2] and s.current_decision_id == decision_id,
         {:ok, %Version{} = v} <- version(s.scope, ver),
         {:ok, %Decision{} = d} <- decision(s.scope, ver, decision_id),
         true <- future?(s, v.expires_at) do
      {:ok, d}
    else
      {:error, _} -> {:error, :technical_failure}
      _ -> {:error, :denied}
    end
  end

  def history(scope, owner) do
    transaction(fn ->
      with {:ok, _} <- locked(scope, owner) do
        Decision |> Ash.Query.filter(scope == ^scope) |> Ash.read(authorize?: false)
      end
    end)
  end

  defp context_valid(:not_requested), do: :ok
  defp context_valid(:missing), do: {:error, :missing_context}
  defp context_valid(:unavailable), do: {:error, :unavailable}
  defp context_valid(_), do: {:error, :denied}

  defp future?(s, expiry) do
    DateTime.after?(expiry, DateTime.utc_now()) and
      (is_nil(s.clock_floor) or DateTime.after?(expiry, s.clock_floor))
  end

  defp reject({:error, _} = error), do: error
  defp reject(_), do: {:error, :denied}

  defp locked(scope, owner) do
    if @owners[scope] == owner and not is_nil(owner) do
      case Scope
           |> Ash.Query.filter(scope == ^scope)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok, %Scope{owner: ^owner} = s} ->
          Repo.query!("SELECT set_config('fp004.scope_locked', 'yes', true)")
          {:ok, s}

        error ->
          reject(error)
      end
    else
      {:error, :denied}
    end
  end

  defp version(scope, ver),
    do:
      Version
      |> Ash.Query.filter(scope == ^scope and version == ^ver)
      |> Ash.read_one(authorize?: false)

  defp basis(scope, ver, fixture_case, context),
    do:
      Decision
      |> Ash.Query.filter(
        scope == ^scope and version == ^ver and fixture_case == ^fixture_case and
          context == ^context and review_operation == "legacy"
      )
      |> Ash.read_one(authorize?: false)

  defp decision(scope, ver, id),
    do:
      Decision
      |> Ash.Query.filter(scope == ^scope and version == ^ver and id == ^id)
      |> Ash.read_one(authorize?: false)

  # Ash normalizes rollback reasons. Tag guard refusals before any writes,
  # leaving resource errors to roll back the entire transaction.
  defp tag_refusal({:error, reason})
       when reason in [:denied, :lock_order, :missing_context, :unavailable],
       do: {:refused, reason}

  defp tag_refusal(result), do: result

  defp transaction(fun) do
    case Ash.transact(Scope, fn -> tag_refusal(fun.()) end) do
      {:ok, {:refused, reason}} -> {:error, reason}
      {:ok, result} -> result
      {:error, _} -> {:error, :technical_failure}
    end
  rescue
    _error in [Postgrex.Error, DBConnection.ConnectionError] -> {:error, :technical_failure}
  end
end
