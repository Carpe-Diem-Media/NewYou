defmodule NewYou.FP004Lab.ContinuingHandoffProof do
  @moduledoc """
  Inert, TEST-only equality witness. The owner probe rechecks the original
  subject, authority and decision at each call. A stale wave may record one
  local opaque obligation, but its ID is not a permission or a consumer input.
  No case receipt, historical result or stored boolean substitutes for the
  owner's current observation. This neither authorizes nor invokes a Plan.
  """
  alias NewYou.FP004Lab.Protocol

  def prepare(subject, credentials, scope, owner, version, decision_id) do
    case Protocol.prepare_impact_fixture(subject, credentials, scope, owner, version, decision_id) do
      {:ok, observe} ->
        {:ok,
         fn actor, proof ->
           case observe.(actor, proof) do
             {:ok, :current} -> {:ok, :fixture_match}
             _ -> {:error, :denied}
           end
         end}

      _ ->
        {:error, :denied}
    end
  end
end
