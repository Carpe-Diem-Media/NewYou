defmodule NewYou.Proof.FixtureFailure do
  @moduledoc """
  Failure raised by a credential-bearing TEST fixture. Diagnostic text is
  constructed from the fixture phase, a known exception category, and an
  allowlisted missing scope or proof control. The original failure stays private.
  """

  defexception [:phase, :category, :scope, :detail]

  # These exact, value-free controls distinguish an expected proof failure
  # from any other failure in the same phase and exception category.
  @assertion_details [
    "scanner fixture missing committed recovery case",
    "held email change created a delivery attempt",
    "recovery fixture request did not commit after 3 bounded attempts",
    "pre-checkpoint timeout not proven: transaction committed",
    "the exact transaction was no longer in progress at the cut"
  ]
  @runtime_details [
    "fixture DeliveryAttempt INSERT did not return its UUID",
    "synthetic listener setup failure"
  ]

  @withdrawal_details for location <-
                            ~w(preview_text body_text csrf_value intent_value other_markup),
                          admission <- ~w(absent present),
                          do: "withdrawal marker in #{location}, admission #{admission}"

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
    File.CopyError,
    FunctionClauseError,
    MatchError,
    Postgrex.Error,
    RuntimeError,
    UndefinedFunctionError,
    WithClauseError
  ]

  @erlang_categories %{
    badarg: "ArgumentError",
    badarith: "ArithmeticError",
    badfun: "BadFunctionError",
    badmatch: "MatchError",
    case_clause: "CaseClauseError",
    cond_clause: "CondClauseError",
    function_clause: "FunctionClauseError",
    undef: "UndefinedFunctionError",
    with_clause: "WithClauseError"
  }

  @impl true
  def message(%__MODULE__{phase: phase, category: category, detail: detail})
      when is_binary(detail) do
    "P8-05 fixture #{phase} failed (#{category}): #{detail}"
  end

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

  @doc "Starts a linked TEST task with bounded worker failure diagnostics."
  @spec async((-> term())) :: Task.t()
  def async(callback) when is_function(callback, 0) do
    Task.async(fn -> protect(:worker, callback) end)
  end

  def protect(phase, callback) do
    case capture(phase, callback) do
      {:returned, value} -> value
      {:raised, kind, failure, frames} -> :erlang.raise(kind, failure, frames)
    end
  end

  def caught(phase, kind, reason, stacktrace) do
    # Some Erlang exception normalizers inspect the original argument.
    {category, scope} = details(kind, reason)

    failure = %__MODULE__{
      phase: phase,
      category: category,
      scope: scope,
      detail: detail(kind, reason)
    }

    {:raised, kind, failure, Enum.map(stacktrace, &safe_frame/1)}
  end

  defp detail(:error, %ExUnit.AssertionError{message: message})
       when message in @assertion_details or message in @withdrawal_details,
       do: message

  defp detail(:error, %RuntimeError{message: message}) when message in @runtime_details,
    do: message

  defp detail(:error, %RuntimeError{message: message}),
    do: NewYou.Proof.P805Browser.failure_detail(message)

  defp detail(_, _), do: nil

  defp details(:error, %KeyError{key: key}), do: missing_key(key)
  defp details(:error, {:badkey, key, _term}), do: missing_key(key)
  defp details(:error, {:badkey, key}), do: missing_key(key)

  defp details(:error, %{__struct__: category}) when category in @categories,
    do: {inspect(category), nil}

  defp details(:error, {tag, _}) when is_atom(tag), do: details(:error, tag)

  defp details(:error, tag) when is_atom(tag),
    do: {Map.get(@erlang_categories, tag, "exception"), nil}

  defp details(:error, _), do: {"exception", nil}
  defp details(kind, _), do: {Atom.to_string(kind), nil}

  defp missing_key(scope) when scope in @scopes, do: {"KeyError", scope}
  defp missing_key(_), do: {"KeyError", nil}

  # Error metadata and frame arguments may hold the same private input as the
  # exception. Keep only the information used to locate the failing call.
  defp safe_frame({module, function, args, location}) when is_list(args),
    do: safe_frame({module, function, length(args), location})

  defp safe_frame({module, function, arity, location}),
    do: {module, function, arity, Keyword.take(location, [:file, :line])}
end
