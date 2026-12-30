defmodule NewYou.Identity.Studio do
  @moduledoc "TEST-only Programme grants and independent approval decisions owned by Identity."

  if Mix.env() == :test do
    alias NewYou.Identity.{IdentityGrant, PrivilegedAccess, StudioDecision}
    alias NewYou.Programmes
    require Ash.Query

    @doc false
    def enabled?,
      do:
        Application.get_env(:new_you, :studio_proof_enabled, false) == true and
          is_binary(System.get_env("NEWYOU_DISPOSABLE_TEST_ID"))

    @doc false
    def now, do: Process.get(:studio_time, DateTime.utc_now())

    @doc false
    def final_check(%{operation: op}, _, _) when op in [:provision_approve, :provision_revoke],
      do: true

    def final_check(%{operation: op, programme_id: id}, credentials, _)
        when op in [:rename, :read],
        do: match?({:ok, _}, author(credentials, id))

    def final_check(event, credentials, value) do
      op = if event.operation in [:revoke, :expire], do: :revoke, else: :approve

      with {:ok, actor} <- manager(credentials, event.authority_id, event.programme_id, op),
           true <- actor == event.actor_id do
        case event.operation do
          :approve -> match?({:ok, _}, decision(value, event.programme_id))
          :issue -> match?({:ok, _}, decision(event.reference_id, event.programme_id))
          _ -> true
        end
      else
        _ -> false
      end
    end

    @doc "Establish a separate synthetic manager assignment for one Programme and operation."
    @spec provision(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), :approve | :revoke) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    @spec provision(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), :approve | :revoke, 1..3600) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def provision(actor, root, programme, scope, seconds \\ 3600)
        when scope in [:approve, :revoke] and seconds in 1..3600 do
      operation = if scope == :approve, do: :provision_approve, else: :provision_revoke

      Programmes.with_programme(programme, operation, root, nil, actor, fn _ ->
        assign(
          actor,
          root,
          programme,
          :programme_grant_approver,
          scope,
          DateTime.add(DateTime.utc_now(), seconds),
          nil,
          nil
        )
      end)
    end

    @doc "Bind one independent decision to the exact author, Programme and validity period."
    @spec approve(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), DateTime.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def approve(credentials, authority, subject, programme, expires) do
      Programmes.with_programme(programme, :approve, credentials, authority, subject, fn _ ->
        with {:ok, actor} <- manager(credentials, authority, programme, :approve),
             true <- actor != subject and match?(%DateTime{}, expires) and future?(expires),
             :ok <- supersede_pending(subject, programme),
             {:ok, decision} <-
               Ash.create(
                 StudioDecision,
                 %{
                   approver_id: actor,
                   subject_id: subject,
                   authority_id: authority,
                   programme_id: programme,
                   expires_at: expires
                 },
                 action: :approve,
                 authorize?: false
               ),
             {:ok, ^actor} <- manager(credentials, authority, programme, :approve) do
          {:ok, decision.id}
        else
          _ -> denied()
        end
      end)
    end

    # The Programme lock serializes competing decisions. An issued decision
    # remains historical and can never be used for a replacement grant.
    defp supersede_pending(subject, programme) do
      pending =
        StudioDecision
        |> Ash.Query.filter(
          subject_id == ^subject and programme_id == ^programme and
            is_nil(withdrawn_at)
        )
        |> Ash.read!(authorize?: false)

      Enum.reduce_while(pending, :ok, &retire_decision/2)
    end

    defp retire_decision(old, _) do
      grants = Ash.Query.filter(IdentityGrant, studio_decision_id == ^old.id)

      with {:ok, nil} <- Ash.read_one(grants, authorize?: false),
           {:ok, _} <- Ash.update(old, %{}, action: :withdraw, authorize?: false) do
        {:cont, :ok}
      else
        {:ok, %{state: :revoked}} -> {:cont, :ok}
        _ -> {:halt, denied()}
      end
    end

    @doc "Activate an approved assignment under current management scope."
    @spec issue(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def issue(credentials, authority, id, programme) do
      Programmes.with_programme(programme, :issue, credentials, authority, id, fn _ ->
        with {:ok, actor} <- manager(credentials, authority, programme, :approve),
             {:ok,
              %{approver_id: ^actor, authority_id: ^authority, subject_id: subject} = decision} <-
               decision(id, programme),
             true <- actor != subject,
             {:ok, grant} <-
               assign(
                 subject,
                 actor,
                 programme,
                 :programme_author,
                 :studio_authoring,
                 decision.expires_at,
                 authority,
                 id
               ),
             {:ok, ^actor} <- manager(credentials, authority, programme, :approve),
             true <- future?(decision.expires_at) do
          {:ok, grant}
        else
          _ -> denied()
        end
      end)
    end

    @doc "Withdraw the current decision and narrow any active grant in the same transaction."
    @spec withdraw(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def withdraw(credentials, authority, id, programme) do
      Programmes.with_programme(programme, :withdraw, credentials, authority, id, fn _ ->
        with {:ok, actor} <- manager(credentials, authority, programme, :approve),
             {:ok, %{approver_id: ^actor, authority_id: ^authority} = approval} <-
               decision(id, programme),
             {:ok, _} <- Ash.update(approval, %{}, action: :withdraw, authorize?: false),
             {:ok, grant} <-
               IdentityGrant
               |> Ash.Query.filter(studio_decision_id == ^id and state == :active)
               |> Ash.read_one(authorize?: false),
             :ok <- narrow(grant, actor),
             {:ok, ^actor} <- manager(credentials, authority, programme, :approve) do
          {:ok, id}
        else
          _ -> denied()
        end
      end)
    end

    defp narrow(nil, _actor), do: :ok

    defp narrow(grant, actor) do
      with {:ok, _} <-
             Ash.update(grant, %{actor_id: actor, reason_code: :security_review},
               action: :revoke,
               authorize?: false
             ),
           do: :ok
    end

    @doc "Require live revocation scope even for a previously completed revocation."
    @spec revoke(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def revoke(credentials, authority, grant_id, programme),
      do: end_grant(:revoke, credentials, authority, grant_id, programme)

    @doc "Reconcile an elapsed grant under revoker scope. Time already bars its use."
    @spec expire(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :forbidden | :evidence_unavailable}
    def expire(credentials, authority, grant_id, programme),
      do: end_grant(:expire, credentials, authority, grant_id, programme)

    defp end_grant(operation, credentials, authority, grant_id, programme) do
      Programmes.with_programme(programme, operation, credentials, authority, grant_id, fn _ ->
        with {:ok, actor} <- manager(credentials, authority, programme, :revoke),
             {:ok, %IdentityGrant{subject_account_id: subject} = grant} <-
               IdentityGrant
               |> Ash.Query.filter(
                 id == ^grant_id and programme_id == ^programme and role == :programme_author
               )
               |> Ash.read_one(authorize?: false),
             true <- actor != subject,
             true <- operation == :revoke or not future?(grant.expires_at),
             :ok <- narrow(grant, actor),
             {:ok, ^actor} <- manager(credentials, authority, programme, :revoke) do
          {:ok, grant_id}
        else
          _ -> denied()
        end
      end)
    end

    defp assign(subject, actor, programme, role, scope, expires, authority, decision) do
      with {:ok, grant} <-
             Ash.create(
               IdentityGrant,
               %{
                 subject_account_id: subject,
                 target_account_id: subject,
                 approver_account_id: actor,
                 programme_id: programme,
                 role: role,
                 scope: scope,
                 starts_at: DateTime.utc_now(),
                 expires_at: expires,
                 approval_grant_id: authority,
                 studio_decision_id: decision
               },
               action: :assign_programme,
               authorize?: false
             ) do
        {:ok, grant.id}
      end
    end

    defp manager(credentials, id, programme, scope) do
      with {:ok, actor} <- PrivilegedAccess.studio_session(credentials, :studio_management),
           {:ok, %IdentityGrant{} = grant} <-
             IdentityGrant
             |> Ash.Query.filter(
               id == ^id and subject_account_id == ^actor and programme_id == ^programme and
                 role == :programme_grant_approver and scope == ^scope
             )
             |> locked(),
           true <- active?(grant) do
        {:ok, actor}
      else
        _ -> denied()
      end
    end

    @doc "Return candidate references only. Programmes repeats current authorization for every result."
    @spec assigned_ids(map()) ::
            {:ok, [Ecto.UUID.t()]} | {:error, :forbidden | :evidence_unavailable}
    def assigned_ids(credentials) do
      result =
        Ash.transact(IdentityGrant, fn ->
          with {:ok, actor} <- PrivilegedAccess.studio_session(credentials, :studio_authoring),
               {:ok, grants} <-
                 IdentityGrant
                 |> Ash.Query.filter(
                   subject_account_id == ^actor and role == :programme_author and state == :active
                 )
                 |> Ash.Query.select([:programme_id])
                 |> Ash.read(authorize?: false) do
            {:ok, Enum.map(grants, & &1.programme_id)}
          end
        end)

      case result do
        {:ok, {:ok, ids}} -> {:ok, ids}
        _ -> denied()
      end
    end

    @doc false
    def author(credentials, programme) do
      with {:ok, actor} <- PrivilegedAccess.studio_session(credentials, :studio_authoring),
           {:ok, %IdentityGrant{} = grant} <-
             IdentityGrant
             |> Ash.Query.filter(
               subject_account_id == ^actor and programme_id == ^programme and
                 role == :programme_author and scope == :studio_authoring and state == :active
             )
             |> locked(),
           {:ok, decision} <- decision(grant.studio_decision_id, programme),
           true <-
             decision.subject_id == actor and decision.approver_id == grant.approver_account_id and
               decision.authority_id == grant.approval_grant_id,
           true <- active?(grant) do
        {:ok, grant}
      else
        _ -> denied()
      end
    end

    defp decision(id, programme) do
      with {:ok, %{withdrawn_at: nil} = decision} <-
             StudioDecision
             |> Ash.Query.filter(id == ^id and programme_id == ^programme)
             |> locked(),
           true <- future?(decision.expires_at) do
        {:ok, decision}
      else
        _ -> denied()
      end
    end

    defp locked(query),
      do: query |> Ash.Query.lock(:for_update) |> Ash.read_one(authorize?: false)

    defp active?(%{state: :active, starts_at: start, expires_at: expiry}),
      do: not future?(start) and future?(expiry)

    defp active?(_), do: false
    defp future?(time), do: DateTime.after?(time, now())
    defp denied, do: {:error, :forbidden}
  end
end
