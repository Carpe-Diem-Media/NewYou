defmodule NewYou.Proof.FixtureFailure do
  @moduledoc """
  Failure raised by a credential-bearing TEST fixture. Diagnostic text is
  constructed from the fixture phase, a known exception category and, for
  known grant scopes, the missing scope. The original failure stays private.
  """

  defexception [:phase, :category, :scope]

  @scopes [
    :finance_inspect,
    :finance_correct_propose,
    :finance_correct_approve,
    :finance_correct_apply,
    :finance_reconcile,
    :finance_close,
    :support_commercial_read
  ]

  @categories [
    ArgumentError,
    ArithmeticError,
    BadFunctionError,
    CaseClauseError,
    CondClauseError,
    DBConnection.ConnectionError,
    Ecto.ConstraintError,
    ErlangError,
    ExUnit.AssertionError,
    FunctionClauseError,
    MatchError,
    Postgrex.Error,
    RuntimeError,
    UndefinedFunctionError,
    WithClauseError
  ]

  @impl true
  def message(%__MODULE__{phase: phase, category: category, scope: nil}) do
    "P8-05 fixture #{phase} failed (#{category})"
  end

  def message(%__MODULE__{phase: phase, category: category, scope: scope}) do
    "P8-05 fixture #{phase} failed (#{category}): missing scope #{inspect(scope)}"
  end

  def capture(phase, callback) do
    {:returned, callback.()}
  catch
    kind, reason -> caught(phase, kind, reason, __STACKTRACE__)
  end

  def protect(phase, callback) do
    case capture(phase, callback) do
      {:returned, value} -> value
      {:raised, kind, failure, frames} -> :erlang.raise(kind, failure, frames)
    end
  end

  def caught(phase, kind, reason, stacktrace) do
    frames = Enum.map(stacktrace, &safe_frame/1)
    normal = Exception.normalize(kind, reason, frames)
    {category, scope} = details(kind, normal)
    failure = %__MODULE__{phase: phase, category: category, scope: scope}
    {:raised, kind, failure, frames}
  end

  defp details(:error, %KeyError{key: scope}) when scope in @scopes, do: {"KeyError", scope}
  defp details(:error, %KeyError{}), do: {"KeyError", nil}

  defp details(:error, %{__struct__: category}) when category in @categories,
    do: {inspect(category), nil}

  defp details(:error, _), do: {"exception", nil}
  defp details(kind, _), do: {Atom.to_string(kind), nil}

  # Error metadata and frame arguments may hold the same private input as the
  # exception. Keep only the information used to locate the failing call.
  defp safe_frame({module, function, args, location}) when is_list(args),
    do: safe_frame({module, function, length(args), location})

  defp safe_frame({module, function, arity, location}),
    do: {module, function, arity, Keyword.take(location, [:file, :line])}
end
