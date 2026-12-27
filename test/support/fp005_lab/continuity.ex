defmodule FP005Lab.Continuity do
  @moduledoc """
  Pure synthetic continuity model. It does not implement or establish native owner authority.
  Times are synthetic integer seconds; materiality and current Safety are supplied decisions.
  """
  @window 90 * 86_400

  def new(delivery) do
    if valid_delivery?(delivery) do
      {:ok,
       %{
         subject: delivery.subject,
         right: delivery.right,
         current: delivery.plan,
         status: :delivered,
         history: %{delivery.plan => delivery},
         successors: %{},
         benefit: :available,
         failed_attempts: MapSet.new(),
         reservation: nil,
         completed: nil
       }}
    else
      {:error, :invalid_delivery}
    end
  end

  def activate(%{current: plan, status: status} = state, plan, true)
      when status in [:delivered, :active], do: {:ok, %{state | status: :active}}

  def activate(%{current: plan}, plan, _), do: {:error, :denied}
  def activate(_, _, _), do: {:error, :stale}

  def pause(%{current: plan, status: status} = state, plan) when status in [:active, :paused],
    do: {:ok, %{state | status: :paused}}

  def pause(_, _), do: {:error, :stale}

  def resume(%{current: plan, status: :paused} = state, plan, true, true),
    do: {:ok, %{state | status: :active}}

  def resume(%{current: plan}, plan, _, _), do: {:error, :denied}
  def resume(_, _, _, _), do: {:error, :stale}

  def correct(state, predecessor, successor, allowed) do
    advance(state, predecessor, successor, allowed, :correction)
  end

  def reserve_benefit(%{benefit: :available} = state, id, qualification) do
    cond do
      MapSet.member?(state.failed_attempts, id) ->
        {:error, :stale}

      not token?(id) or not eligible?(qualification) ->
        {:error, :ineligible}

      true ->
        reservation = %{id: id, qualification: qualification, predecessor: state.current}
        {:ok, %{state | benefit: :reserved, reservation: reservation}}
    end
  end

  def reserve_benefit(
        %{benefit: :reserved, reservation: %{id: id, qualification: q}} = state,
        id,
        q
      ),
      do: {:ok, state}

  def reserve_benefit(_, _, _), do: {:error, :unavailable}

  def fail_benefit(%{benefit: :reserved, reservation: %{id: id}} = state, id) do
    failed = MapSet.put(state.failed_attempts, id)
    {:ok, %{state | benefit: :available, reservation: nil, failed_attempts: failed}}
  end

  def fail_benefit(_, _), do: {:error, :stale}

  def deliver_benefit(
        %{
          current: predecessor,
          benefit: :reserved,
          reservation: %{id: id, predecessor: predecessor}
        } = state,
        id,
        successor,
        allowed
      ) do
    with {:ok, advanced} <- advance(state, predecessor, successor, allowed, {:benefit, id}) do
      {:ok,
       %{
         advanced
         | benefit: :consumed,
           reservation: nil,
           completed: %{id: id, predecessor: predecessor, successor: successor}
       }}
    end
  end

  def deliver_benefit(
        %{benefit: :consumed, completed: %{id: id, successor: successor}} = state,
        id,
        successor,
        true
      ),
      do: {:ok, state}

  def deliver_benefit(_, _, _, _), do: {:error, :stale}

  defp advance(state, predecessor, successor, allowed, operation) do
    cond do
      not matching_delivery?(state, successor) ->
        {:error, :invalid_delivery}

      allowed != true ->
        {:error, :denied}

      true ->
        advance_successor(state, predecessor, successor, operation)
    end
  end

  defp advance_successor(state, predecessor, successor, operation) do
    edge = {operation, successor.plan}

    cond do
      state.successors[predecessor] == edge and state.history[successor.plan] == successor ->
        {:ok, state}

      state.current != predecessor or Map.has_key?(state.successors, predecessor) ->
        {:error, :stale}

      Map.has_key?(state.history, successor.plan) ->
        {:error, :stale}

      true ->
        {:ok,
         %{
           state
           | current: successor.plan,
             history: Map.put(state.history, successor.plan, successor),
             successors: Map.put(state.successors, predecessor, edge)
         }}
    end
  end

  defp matching_delivery?(state, successor) do
    valid_delivery?(successor) and successor.subject == state.subject and
      successor.right == state.right
  end

  defp eligible?(%{
         included_credit: true,
         digital: true,
         materially_different: true,
         selected: true,
         original_at: original,
         completed_at: completed,
         requested_at: requested
       })
       when is_integer(original) and is_integer(completed) and is_integer(requested),
       do: original <= completed and completed <= requested and requested <= original + @window

  defp eligible?(_), do: false

  defp valid_delivery?(%{
         subject: subject,
         right: right,
         plan: plan,
         pin: %{shared: shared, en: en, af: af},
         result: result
       }) do
    Enum.all?([subject, right, plan, shared, en, af], &token?/1) and is_list(result) and
      result != []
  end

  defp valid_delivery?(_), do: false
  defp token?(value), do: is_binary(value) and value != ""
end
