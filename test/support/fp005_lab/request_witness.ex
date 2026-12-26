defmodule NewYou.FP005Lab.RequestWitness do
  @moduledoc """
  Fictional Plans-side value witness. It neither calls an owner nor proves
  persistence, atomicity, concurrency, delivery, consumption or recovery.
  """

  @binding {:request, :subject, :basis, :right, :receipt}
  @terminal [:cancelled, :invalidated, :unfulfillable]

  defstruct binding: @binding, status: :open, right: :held_unconsumed, attempts: %{}, success: nil

  def new(@binding), do: %__MODULE__{}

  def new({subject, right, grant, decision, digest} = binding)
      when is_binary(subject) and is_binary(right) and is_binary(grant) and is_binary(decision) and
             is_binary(digest),
      do: %__MODULE__{binding: binding}

  def new(_), do: {:error, :unavailable}

  def start(%__MODULE__{status: :open, attempts: attempts} = request, id)
      when is_atom(id) and not is_map_key(attempts, id) do
    if Enum.any?(attempts, fn {_, status} -> status in [:running, :unknown] end) do
      {:error, :unresolved}
    else
      {:ok, %{request | attempts: Map.put(attempts, id, :running)}}
    end
  end

  def start(_, _), do: {:error, :unavailable}

  def finish_attempt(%__MODULE__{status: :open, attempts: attempts} = request, id, outcome)
      when outcome in [:technical_failure, :unknown] do
    case attempts do
      %{^id => :running} -> {:ok, %{request | attempts: Map.put(attempts, id, outcome)}}
      _ -> {:error, :unavailable}
    end
  end

  def finish_attempt(_, _, _), do: {:error, :unavailable}

  def close(%__MODULE__{status: :open} = request, outcome) when outcome in @terminal,
    do: {:ok, %{request | status: outcome}}

  def close(_, _), do: {:error, :unavailable}

  def complete(
        %__MODULE__{binding: binding} = request,
        id,
        {:success, binding, :current_authority, :plan, :available, :owner_consequence} = evidence
      )
      when binding == @binding,
      do: complete_bound(request, id, evidence)

  def complete(
        %__MODULE__{binding: {subject, right, grant, decision, digest} = binding} = request,
        id,
        {:success, binding, :current_authority, :plan, :available, :owner_consequence} = evidence
      )
      when is_binary(subject) and is_binary(right) and is_binary(grant) and is_binary(decision) and
             is_binary(digest),
      do: complete_bound(request, id, evidence)

  def complete(_, _, _), do: {:error, :unavailable}

  defp complete_bound(
         %__MODULE__{status: :open, right: :held_unconsumed, attempts: attempts} = request,
         id,
         evidence
       ) do
    case attempts do
      %{^id => :running} ->
        {:ok,
         %{
           request
           | status: :fulfilled,
             right: :consumed_witness,
             attempts: Map.put(attempts, id, :succeeded),
             success: {id, evidence}
         }}

      _ ->
        {:error, :unavailable}
    end
  end

  defp complete_bound(
         %__MODULE__{status: :fulfilled, success: {id, evidence}} = request,
         id,
         evidence
       ),
       do: {:ok, request}

  defp complete_bound(_, _, _), do: {:error, :unavailable}
end
