defmodule NewYou.Audit.StudioEvent do
  @moduledoc "Restricted, append-only evidence for the synthetic Studio proof."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_studio_events"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :record do
        public? false

        accept [
          :attempt_id,
          :operation,
          :actor_id,
          :programme_id,
          :authority_id,
          :reference_id,
          :outcome,
          :reason
        ]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :attempt_id, :uuid, allow_nil?: false

    attribute :operation, :atom,
      allow_nil?: false,
      constraints: [
        one_of: [
          :approve,
          :issue,
          :revoke,
          :withdraw,
          :read,
          :rename,
          :studio_authoring,
          :studio_management,
          :provision_approve,
          :provision_revoke,
          :expire
        ]
      ]

    attribute :actor_id, :uuid
    attribute :programme_id, :uuid
    attribute :authority_id, :uuid
    attribute :reference_id, :uuid

    attribute :outcome, :atom,
      allow_nil?: false,
      constraints: [one_of: [:admitted, :succeeded, :denied, :denial_due]]

    attribute :reason, :atom,
      allow_nil?: false,
      constraints: [one_of: [:security_review, :access_denied]]

    attribute :retention_category, :string, allow_nil?: false, default: "security"
    create_timestamp :created_at
  end

  identities do
    identity :assertion, [:attempt_id, :outcome]
  end

  if Mix.env() == :test do
    @e1 [:issue, :provision_approve, :provision_revoke, :studio_authoring, :studio_management]

    @doc "Commit E1 before elevation or activation. Other calls only allocate correlation."
    def start(operation, actor, programme, authority, reference) do
      event = %{
        attempt_id: Ecto.UUID.generate(),
        operation: operation,
        actor_id: actor,
        programme_id: programme,
        authority_id: authority,
        reference_id: reference
      }

      if operation in @e1 do
        with false <- Ash.DataLayer.in_transaction?(__MODULE__),
             true <- is_binary(actor),
             :ok <- record(event, :admitted) do
          {:ok, event}
        else
          _ -> {:error, :forbidden}
        end
      else
        {:ok, event}
      end
    end

    require Ash.Query
    @binding [:attempt_id, :operation, :actor_id, :programme_id, :authority_id, :reference_id]

    @doc "Retain a known rejection when the denial assertion cannot be delivered."
    def deny(event) do
      case record(event, :denied) do
        :ok ->
          :ok

        {:error, _} ->
          if record(event, :denial_due) != :ok and event.operation in @e1 do
            # If the source store is also unavailable the admission stays unresolved.
            NewYou.Identity.StudioRejection.confirm(event.attempt_id)
          end

          {:error, :evidence_unavailable}
      end
    end

    @doc "Page through outstanding admissions. A missing result never establishes rejection."
    def incomplete_admissions(actor, after_id \\ nil) do
      query =
        __MODULE__
        |> Ash.Query.filter(
          actor_id == ^actor and outcome == :admitted and
            not exists(
              NewYou.Audit.StudioEvent,
              attempt_id == parent(attempt_id) and outcome in [:denied, :succeeded]
            )
        )
        |> Ash.Query.select([:id, :attempt_id])
        |> Ash.Query.sort(:id)
        |> Ash.Query.limit(50)

      query = if after_id, do: Ash.Query.filter(query, id > ^after_id), else: query

      with {:ok, rows} <- Ash.read(query, authorize?: false) do
        {:ok, Enum.map(rows, &Map.take(&1, [:id, :attempt_id]))}
      end
    end

    @doc "Reconcile confirmed denials without invoking the protected operation."
    def recover_denial(attempt) do
      query = Ash.Query.filter(__MODULE__, attempt_id == ^attempt)

      with {:ok, records} <- Ash.read(query, authorize?: false) do
        by_outcome = Map.new(records, &{&1.outcome, &1})

        cond do
          by_outcome[:succeeded] ->
            {:error, :already_succeeded}

          by_outcome[:denied] ->
            :ok

          by_outcome[:denial_due] ->
            record(Map.take(by_outcome.denial_due, @binding), :denied)

          by_outcome[:admitted] && NewYou.Identity.StudioRejection.confirmed?(attempt) ->
            record(Map.take(by_outcome.admitted, @binding), :denied)

          true ->
            {:error, :unresolved}
        end
      end
    end

    def record(event, outcome) do
      NewYou.Proof.AuditSeam.checkpoint(
        case outcome do
          :admitted -> :studio_admission
          :succeeded -> :studio_outcome
          :denied -> :studio_denial
          :denial_due -> :studio_denial_due
        end
      )

      reason = if outcome in [:denied, :denial_due], do: :access_denied, else: :security_review
      attrs = Map.merge(event, %{outcome: outcome, reason: reason})

      case Ash.create(__MODULE__, attrs, action: :record, authorize?: false) do
        {:ok, _} -> :ok
        _ -> {:error, :evidence_unavailable}
      end
    rescue
      _ -> {:error, :evidence_unavailable}
    end
  end
end
