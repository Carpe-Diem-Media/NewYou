defmodule NewYou.Audit.FixtureCommercialDenials do
  @moduledoc false

  alias NewYou.{Audit, Identity, Repo}
  alias NewYou.Audit.EvidenceObligation

  # Denied operations never return protected data. Record only the authenticated
  # actor and opaque attempted identity, without testing existence or trusting
  # an unauthenticated caller to supply actor or grant attribution.
  def record(credentials, attempted_id, evidence_type) do
    Repo.without_query_telemetry(fn ->
      with {:ok, id} <- Ecto.UUID.cast(attempted_id),
           false <- Ash.DataLayer.in_transaction?(EvidenceObligation) do
        Ash.transact(EvidenceObligation, fn ->
          with {:ok, %{account_id: actor}} <- Identity.authorize_canonical_session(credentials) do
            Audit.establish_identity_security_obligation(%{
              source_operation_id: Ash.UUID.generate(),
              source_occurred_at: DateTime.utc_now(),
              evidence_type: evidence_type,
              actor_id: actor,
              target_id: actor,
              case_id: id,
              outcome: :denied
            })
          end
        end)
      end
    end)

    :ok
  end
end
