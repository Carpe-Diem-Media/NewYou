defmodule FP005Lab.FirstDayEvidence do
  @moduledoc """
  A disposable Progress-owner proof for an explicit confirmation of day one of
  the initial paid edition. The workspace supplies a current locked state after
  checking its persisted fulfilment, authority and visibility. No count or
  business-date rule, no UI handler, and no inherited activation on a successor.
  """

  def inspect_source(%{
        status: :active,
        request: request,
        history: [edition],
        entitlement: {:consumed, receipt},
        lifecycle: %{
          continuity: %{current: edition},
          library:
            %{delivery: %{plan: edition, receipt_id: receipt, pin: %{shared: sh, en: en, af: af}}} =
              library
        },
        menus: menus,
        unit: unit
      }) do
    case get_in(menus, [edition, unit]) do
      [%{day: 1} | _] ->
        target = %{
          request: request,
          delivery: receipt,
          edition: edition,
          pin: %{shared: sh, en: en, af: af},
          day: 1
        }

        occurrence(library, target)

      _ ->
        {:error, :unknown}
    end
  end

  def inspect_source(_), do: {:error, :unknown}

  def confirm(state, shown, revision) when is_integer(revision) and revision > 0 do
    case inspect_source(state) do
      {:ok, ^shown, :unknown} ->
        receipt = %{kind: :first_day_confirmed, target: shown, workspace_revision: revision}
        {:ok, put_in(state, [:lifecycle, :library, :first_day_confirmation], receipt)}

      {:ok, ^shown, receipt} ->
        {:already, receipt}

      _ ->
        {:error, :unknown}
    end
  end

  defp occurrence(library, target) do
    case Map.fetch(library, :first_day_confirmation) do
      :error ->
        {:ok, target, :unknown}

      {:ok, %{kind: :first_day_confirmed, target: ^target, workspace_revision: rev} = receipt}
      when is_integer(rev) and rev > 0 ->
        {:ok, target, receipt}

      _ ->
        {:error, :unknown}
    end
  end
end
