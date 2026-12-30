defmodule NewYou.Programmes do
  @moduledoc "Owns Programme structure and private working names."
  use Ash.Domain, otp_app: :new_you
  alias NewYou.Programmes.Programme

  resources do
    resource Programme
    resource NewYou.Programmes.RenameReceipt
  end

  if Mix.env() == :test do
    @doc "Establish one empty synthetic Programme without changing an existing record."
    @spec establish_fixture(Ecto.UUID.t()) :: {:ok, Ecto.UUID.t()} | {:error, term()}
    def establish_fixture(id) do
      if NewYou.Identity.Studio.enabled?(), do: establish(id), else: {:error, :forbidden}
    end

    defp establish(id) do
      with {:ok, nil} <- Ash.get(Programme, id, authorize?: false, not_found_error?: false),
           {:ok, _} <- Ash.create(Programme, %{id: id}, action: :establish, authorize?: false) do
        {:ok, id}
      else
        {:ok, %Programme{id: ^id}} -> {:ok, id}
        error -> error
      end
    end

    @doc false
    def fixture_state(id), do: Ash.get(Programme, id, authorize?: false, not_found_error?: false)

    require Ash.Query

    alias NewYou.Audit.StudioEvent
    alias NewYou.Identity.PrivilegedAccess

    @doc false
    def change_eligibility(id, empty) do
      with true <- NewYou.Identity.Studio.enabled?(),
           {:ok, %Programme{} = programme} <- fixture_state(id) do
        Ash.update(programme, %{empty: empty}, action: :change_eligibility, authorize?: false)
      end
    end

    @doc false
    def with_programme(id, operation, credentials, authority, reference, fun) do
      run(id, operation, credentials, authority, reference, fn _ -> fun.(id) end)
    end

    defp run(id, operation, credentials, authority, reference, fun) do
      actor =
        if operation in [:provision_approve, :provision_revoke],
          do: credentials,
          else: PrivilegedAccess.authenticated_actor_id(credentials)

      with true <- NewYou.Identity.Studio.enabled?(),
           {:ok, event} <- StudioEvent.start(operation, actor, id, authority, reference) do
        case locked(id, event, credentials, fun) do
          {:ok, value} ->
            {:ok, value}

          _ ->
            denial(event)
        end
      else
        _ -> {:error, :forbidden}
      end
    end

    defp denial(event) do
      with :ok <- StudioEvent.deny(event), do: {:error, :forbidden}
    end

    defp locked(id, event, credentials, fun) do
      # Lock structure first for both Identity transitions and owner writes.
      # Repeat time-sensitive checks after the last potentially blocking insert.
      result =
        Ash.transact(Programme, fn ->
          with {:ok, %Programme{} = programme} <- lock(id),
               true <- eligible?(programme, event.operation),
               :ok <- NewYou.Proof.AuditSeam.checkpoint(:studio_locked),
               {:ok, value} <- fun.(programme),
               :ok <- StudioEvent.record(outcome_event(event, value), :succeeded),
               true <- NewYou.Identity.Studio.enabled?(),
               true <- NewYou.Identity.Studio.final_check(event, credentials, value) do
            {:ok, value}
          else
            _ -> {:error, :forbidden}
          end
        end)

      case result do
        {:ok, {:ok, value}} -> {:ok, value}
        _ -> {:error, :forbidden}
      end
    end

    defp outcome_event(%{operation: operation} = event, value)
         when operation in [:approve, :issue, :provision_approve, :provision_revoke],
         do: %{event | reference_id: value}

    defp outcome_event(event, _), do: event

    # Losing edit eligibility must never prevent Identity from narrowing a grant.
    defp eligible?(_, operation) when operation in [:revoke, :withdraw, :expire], do: true
    defp eligible?(programme, _), do: programme.empty and not programme.published

    defp lock(id) do
      Programme
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    @doc "List only the current author’s empty, unpublished Programmes."
    @spec list_assigned(map()) :: {:ok, [map()]} | {:error, :forbidden}
    def list_assigned(credentials) do
      with {:ok, ids} <- NewYou.Identity.Studio.assigned_ids(credentials) do
        {:ok, for(id <- ids, {:ok, view} <- [read_assigned(credentials, id)], do: view)}
      end
    end

    defp view(programme),
      do: %{id: programme.id, working_name: programme.working_name, actions: [:read, :rename]}

    @doc "Read an eligible Programme through current Identity authority."
    @spec read_assigned(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :forbidden}
    def read_assigned(credentials, id) do
      run(id, :read, credentials, nil, nil, fn programme ->
        with {:ok, _} <- NewYou.Identity.Studio.author(credentials, id) do
          {:ok, view(programme)}
        end
      end)
    end

    @doc "Set only the private name. Bind retries to the current grant and original input."
    @spec rename(map(), Ecto.UUID.t(), map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :forbidden}
    def rename(credentials, id, %{working_name: name} = params, request)
        when map_size(params) == 1 and is_binary(name) do
      with {:ok, ^request} <- Ecto.UUID.cast(request),
           true <- String.valid?(name) and String.trim(name) != "" and String.length(name) <= 120,
           false <- Regex.match?(~r/[[:cntrl:]<>]/u, name) do
        run(
          id,
          :rename,
          credentials,
          nil,
          request,
          &rename_locked(&1, credentials, request, name)
        )
      else
        _ -> {:error, :forbidden}
      end
    end

    def rename(_, _, _, _), do: {:error, :forbidden}

    defp rename_locked(programme, credentials, request, name) do
      with {:ok, grant} <- NewYou.Identity.Studio.author(credentials, programme.id),
           {:ok, result} <- apply_name(programme, grant, request, name) do
        {:ok, view(result)}
      else
        _ -> {:error, :forbidden}
      end
    end

    defp apply_name(programme, grant, request, name) do
      alias NewYou.Programmes.RenameReceipt

      binding = %{
        id: request,
        programme_id: programme.id,
        grant_id: grant.id,
        digest: :crypto.hash(:sha256, name)
      }

      case Ash.get(RenameReceipt, request, authorize?: false, not_found_error?: false) do
        {:ok, nil} ->
          with {:ok, _} <- Ash.create(RenameReceipt, binding, action: :record, authorize?: false) do
            Ash.update(programme, %{working_name: name}, action: :rename, authorize?: false)
          end

        {:ok, receipt} ->
          if Map.take(receipt, Map.keys(binding)) == binding,
            do: {:ok, programme},
            else: {:error, :forbidden}

        _ ->
          {:error, :forbidden}
      end
    end
  end
end
