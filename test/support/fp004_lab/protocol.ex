defmodule NewYou.FP004Lab.Protocol do
  @moduledoc """
  Closed, nonclinical disposable-TEST protocol. The fixed cases carry no subject data.
  `current_locked/4` requires an outer Ash transaction and retains the scope lock
  until that transaction completes. It does not authorize any product action.
  """
  alias NewYou.FP004Lab.Protocol.{Decision, Obligation, Scope, Version}
  alias NewYou.{FP004Lab, Repo}
  require Ash.Query

  @oracle %{
    a: :eligible_automated,
    b: :general_wellness_only,
    c: :professional_review_required,
    d: :insufficient_information
  }
  @owners %{
    scope_a: :owner_a,
    scope_b: :owner_b,
    scope_orders: :owner_orders,
    scope_reverse: :owner_reverse
  }

  def setup(scope, owner) do
    if @owners[scope] == owner and not is_nil(owner) do
      case Ash.create(Scope, %{scope: scope, owner: owner}, action: :setup, authorize?: false) do
        {:ok, _} -> :ok
        _ -> {:error, :denied}
      end
    else
      {:error, :denied}
    end
  end

  def approve(scope, owner, version, %DateTime{} = expiry) when version in [1, 2] do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- version > s.highest_version and future?(expiry),
           {:ok, _} <-
             Ash.create(Version, %{scope: scope, version: version, expires_at: expiry},
               action: :approve,
               authorize?: false
             ) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def approve(_, _, _, _), do: {:error, :denied}

  def activate(scope, owner, version) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- version in [1, 2] and version > s.highest_version,
           {:ok, %Version{} = v} <- version(scope, version),
           true <- future?(v.expires_at),
           {:ok, _} <-
             Ash.update(
               s,
               %{active_version: version, highest_version: version, current_decision_id: nil},
               action: :change,
               authorize?: false
             ) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def withdraw(scope, owner, version) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- s.active_version == version and not is_nil(version),
           {:ok, _} <-
             Ash.update(s, %{active_version: nil, current_decision_id: nil},
               action: :change,
               authorize?: false
             ),
           {:ok, %Version{} = v} <- version(scope, version),
           {:ok, obligation} <-
             Ash.create(Obligation, %{scope: scope, version: version, event: :withdrawn},
               action: :establish,
               authorize?: false
             ),
           {:ok, _} <-
             Ash.update(v, %{withdrawal_id: obligation.id}, action: :withdraw, authorize?: false) do
        :ok
      else
        _ -> {:error, :denied}
      end
    end)
  end

  # nil means the worker observed no current decision for this version.
  def evaluate(scope, owner, ver, fixture_case, context, expected_id \\ nil) do
    transaction(fn ->
      with {:ok, s} <- locked(scope, owner),
           true <- s.active_version == ver and ver in [1, 2],
           {:ok, %Version{} = v} <- version(scope, ver),
           true <- future?(v.expires_at),
           true <- Map.has_key?(@oracle, fixture_case),
           :ok <- context_valid(context),
           {:ok, existing} <- basis(scope, ver, fixture_case, context),
           true <- not is_nil(existing) or s.current_decision_id == expected_id do
        record(s, ver, fixture_case, context, existing)
      else
        {:context_error, reason} -> {:context_error, reason}
        _ -> {:error, :denied}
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
        _ -> {:error, :denied}
      end
    end)
  end

  defp compare_basis(basis, :prepare), do: {:ok, basis}
  defp compare_basis(basis, basis), do: {:ok, :fixture_match}
  defp compare_basis(_, _), do: {:error, :denied}

  def current_locked(scope, owner, ver, decision_id) do
    if Repo.in_transaction?() do
      with {:ok, s} <- locked(scope, owner),
           true <-
             s.active_version == ver and ver in [1, 2] and s.current_decision_id == decision_id,
           {:ok, %Version{} = v} <- version(scope, ver),
           {:ok, %Decision{} = d} <- decision(scope, ver, decision_id),
           true <- future?(v.expires_at) do
        {:ok, d}
      else
        _ -> {:error, :denied}
      end
    else
      {:error, :denied}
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
  defp context_valid(:missing), do: {:context_error, :missing_context}
  defp context_valid(:unavailable), do: {:context_error, :unavailable}
  defp context_valid(_), do: {:error, :denied}
  defp future?(expiry), do: DateTime.compare(expiry, DateTime.utc_now()) == :gt

  defp locked(scope, owner) do
    if @owners[scope] == owner and not is_nil(owner) do
      case Scope
           |> Ash.Query.filter(scope == ^scope)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok, %Scope{owner: ^owner} = s} -> {:ok, s}
        _ -> {:error, :denied}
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
          context == ^context
      )
      |> Ash.read_one(authorize?: false)

  defp decision(scope, ver, id),
    do:
      Decision
      |> Ash.Query.filter(scope == ^scope and version == ^ver and id == ^id)
      |> Ash.read_one(authorize?: false)

  defp transaction(fun) do
    case Ash.transact(Scope, fun) do
      {:ok, {:context_error, reason}} -> {:error, reason}
      {:ok, result} -> result
      {:error, _} -> {:error, :denied}
    end
  end
end
