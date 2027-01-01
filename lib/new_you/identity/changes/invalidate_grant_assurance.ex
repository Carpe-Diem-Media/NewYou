defmodule NewYou.Identity.Changes.InvalidateGrantAssurance do
  @moduledoc false
  use Ash.Resource.Change
  require Ash.Query
  import Ash.Expr, only: [expr: 1]

  alias Ash.Changeset
  alias NewYou.Identity.{Account, IdentityGrant, Session}

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, &invalidate_current/1)
  end

  defp invalidate_current(changeset) do
    # Protected actions and revocation serialize on the subject Account first.
    # Read current grant state after that lock so an old revoke cannot clear
    # assurance established after a separately approved replacement grant.
    with {:ok, account} when not is_nil(account) <-
           Account
           |> Ash.Query.filter(id == ^changeset.data.subject_account_id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         {:ok, grant} when not is_nil(grant) <-
           Ash.get(IdentityGrant, changeset.data.id, authorize?: false),
         true <- grant.subject_account_id == account.id do
      invalidate_or_replay(changeset, account, grant)
    else
      _ -> unavailable(changeset)
    end
  end

  defp invalidate_or_replay(changeset, _account, %{state: :revoked} = grant),
    do: Changeset.set_result(changeset, {:ok, grant})

  defp invalidate_or_replay(changeset, account, %{state: :active} = grant) do
    with {:ok, _} <-
           Ash.update(account, %{}, action: :invalidate_grant_assurance, authorize?: false),
         :ok <- clear_sessions(account.id) do
      changeset
      |> Changeset.force_change_attribute(:state, :revoked)
      |> Changeset.force_change_attribute(:revoked_at, DateTime.utc_now())
      |> Changeset.force_change_attribute(:version, grant.version + 1)
      |> Changeset.filter(expr(state == :active and version == ^grant.version))
      |> Changeset.after_action(&establish_revocation_evidence/2)
    else
      _ -> unavailable(changeset)
    end
  end

  defp invalidate_or_replay(changeset, _account, _grant), do: unavailable(changeset)

  defp establish_revocation_evidence(changeset, grant) do
    # The locked transition runs once per grant. Use a fresh source operation
    # identity so caller-selected hold operation ids cannot reserve its E2 key.
    # The committed obligation retains that identity for executor recovery.
    envelope = %{
      source_operation_id: Ecto.UUID.generate(),
      source_occurred_at: grant.revoked_at,
      evidence_type: :identity_grant_revoked,
      actor_id: Changeset.get_argument(changeset, :actor_id),
      target_id: grant.subject_account_id,
      grant_id: grant.id,
      reason_code: Changeset.get_argument(changeset, :reason_code),
      outcome: :succeeded
    }

    with :ok <- before_obligation(grant),
         {:ok, envelope} <- bind_revocation_authority(envelope, changeset, grant),
         {:ok, _obligation} <- NewYou.Audit.establish_identity_security_obligation(envelope) do
      {:ok, grant}
    else
      _ -> {:error, "grant revocation evidence unavailable"}
    end
  end

  if Mix.env() == :test do
    defp before_obligation(%{programme_id: id}) when not is_nil(id) do
      NewYou.Proof.AuditSeam.checkpoint(:studio_e2)
    rescue
      _ -> :error
    end
  end

  defp before_obligation(_), do: :ok

  defp bind_revocation_authority(envelope, _changeset, %{commercial_case_id: nil}),
    do: {:ok, envelope}

  if Mix.env() == :test do
    defp bind_revocation_authority(envelope, changeset, %{commercial_case_id: case_id}) do
      # FixtureCommercialGrants supplies the current locked approver and session.
      # The revoked grant's issuance binding is a separate historical fact.
      case Changeset.get_argument(changeset, :commercial_authority) do
        %{approval_grant_id: approval_grant_id, scope: scope, session_id: session_id}
        when scope in [:approve_finance_commercial_grant, :approve_support_commercial_grant] ->
          {:ok,
           Map.merge(envelope, %{
             case_id: case_id,
             session_id: session_id,
             commercial_context: %{
               "operation" => "revoke",
               "approval_grant_id" => approval_grant_id,
               "role" => "commercial_grant_approver",
               "scope" => Atom.to_string(scope),
               "purpose" => "commercial_grant",
               "policy" => "fp002_v040"
             }
           })}

        _ ->
          :error
      end
    end
  else
    defp bind_revocation_authority(_, _, _), do: :error
  end

  defp clear_sessions(account_id) do
    Session
    |> Ash.Query.filter(account_id == ^account_id and not is_nil(step_up_at))
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, sessions} -> Enum.reduce_while(sessions, :ok, &clear_session/2)
      _ -> :error
    end
  end

  defp clear_session(session, :ok) do
    case Ash.update(session, %{}, action: :clear_step_up, authorize?: false) do
      {:ok, _} -> {:cont, :ok}
      _ -> {:halt, :error}
    end
  end

  defp unavailable(changeset),
    do: Changeset.add_error(changeset, message: "grant revocation unavailable")
end
