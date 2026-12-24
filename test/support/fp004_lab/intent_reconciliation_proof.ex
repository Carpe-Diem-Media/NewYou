defmodule NewYou.FP004Lab.IntentReconciliationProof do
  @moduledoc """
  Value-only witness for closed synthetic source actions.

  A record is an immutable fixture obligation, not an authorization or a
  communication. An observation never closes it, even on an exact match.
  There is no persistence, owner lookup, acknowledgement or delivery here.
  """

  @fixtures %{
    {:fixture_origin, :action_one, :fixture_role} =>
      {:subject_one, :destination_one, :locale_one, :version_one, :purpose_one},
    {:fixture_origin, :action_three, :fixture_role} =>
      {:subject_one, :destination_one, :locale_one, :version_one, :purpose_one},
    {:fixture_origin, :action_two, :fixture_role} =>
      {:subject_one, :destination_two, :locale_two, :version_two, :purpose_two}
  }

  def record(ledger, source, binding) when is_map(ledger) do
    case @fixtures do
      %{^source => ^binding} ->
        case Map.fetch(ledger, source) do
          :error -> {:ok, Map.put(ledger, source, binding)}
          {:ok, ^binding} -> {:ok, ledger}
          {:ok, _} -> {:error, :unavailable}
        end

      _ ->
        {:error, :unavailable}
    end
  end

  def record(_, _, _), do: {:error, :unavailable}

  def observe(ledger, source, observation) do
    with %{^source => binding} <- @fixtures,
         %{^source => ^binding} <- ledger do
      case observation do
        {:fixture_scope, ^source, ^binding} -> {:unresolved, :fixture_scope_matches}
        _ -> {:unresolved, :fixture_scope_unavailable}
      end
    else
      _ -> {:error, :unavailable}
    end
  end
end
