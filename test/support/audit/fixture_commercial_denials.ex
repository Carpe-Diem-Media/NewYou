defmodule NewYou.Audit.FixtureCommercialDenials do
  @moduledoc false

  alias NewYou.{Audit, Identity, Repo}
  alias NewYou.Audit.EvidenceObligation

  # Record only canonical actor identity and the opaque references the actor
  # supplied. A denial must not resolve those references or expose existence.
  def record(credentials, reference, grant_id, operation, view \\ nil) do
    unless Ash.DataLayer.in_transaction?(EvidenceObligation) do
      record_in_transaction(credentials, uuid(reference), uuid(grant_id), operation, view)
    end

    :ok
  end

  defp record_in_transaction(credentials, id, grant_id, operation, view) do
    Repo.without_query_telemetry(fn ->
      Ash.transact(EvidenceObligation, fn ->
        record_locked(credentials, id, grant_id, operation, view)
      end)
    end)
  end

  defp record_locked(credentials, id, grant_id, operation, view) do
    with {:ok, %{account_id: actor}} <- Identity.authorize_canonical_session(credentials) do
      {case_id, reference_context} = attempted_reference(operation, id)

      context =
        reference_context
        |> Map.put("operation", Atom.to_string(operation))
        |> Map.put("reason", "denied")
        |> Map.put("policy", "fp002_v040")
        |> Map.put("purpose", purpose(operation))
        |> put_present("attempted_grant_id", grant_id)
        |> put_present("view", view)

      Audit.establish_identity_security_obligation(%{
        source_operation_id: Ash.UUID.generate(),
        source_occurred_at: DateTime.utc_now(),
        evidence_type: evidence_type(operation),
        actor_id: actor,
        target_id: actor,
        case_id: case_id,
        commercial_context: context,
        outcome: :denied
      })
    end
  end

  defp attempted_reference(operation, id) when operation in [:read, :issue, :propose],
    do: {id, %{}}

  defp attempted_reference(:revoke, id), do: {nil, put_present(%{}, "target_grant_id", id)}
  defp attempted_reference(_, id), do: {nil, put_present(%{}, "attempted_decision_id", id)}

  defp purpose(operation) when operation in [:issue, :revoke], do: "commercial_grant"
  defp purpose(_), do: "commercial_case"

  defp evidence_type(:read), do: :fixture_commercial_case_denied
  defp evidence_type(_), do: :fixture_commercial_privileged_denied

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  defp uuid(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end
end
