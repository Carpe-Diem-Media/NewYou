defmodule FP005Lab.WorkspaceDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource FP005Lab.WorkspaceStore
  end
end

defmodule FP005Lab.WorkspaceStore do
  @moduledoc "A single paid fixture aggregate. Only the disposable harness opens this store."
  use Ash.Resource,
    otp_app: :new_you,
    domain: FP005Lab.WorkspaceDomain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias NewYou.Commerce.{SyntheticCorrection, SyntheticCorrections}
  alias NewYou.Entitlements.{LabFulfilment, PlanRight}
  alias NewYou.Proof.PlanPaymentObservation
  require Ash.Query

  postgres do
    table "fp005_workspaces"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :open do
      public? false
      accept [:id, :subject, :grant, :snapshot]
    end

    update :save do
      public? false
      accept [:snapshot, :version]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :subject, :uuid, allow_nil?: false
    attribute :grant, :uuid, allow_nil?: false
    attribute :version, :integer, default: 0, allow_nil?: false
    attribute :snapshot, :binary, sensitive?: true, allow_nil?: false
  end

  def open(ctx, state) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    attrs = %{
      id: ctx.health.right,
      subject: ctx.subject,
      grant: ctx.grant,
      snapshot: encode(state)
    }

    with {:ok, _} <- Ash.create(__MODULE__, attrs, action: :open, authorize?: false), do: :ok
  end

  def run(ctx, version, handler),
    do: transaction(fn -> run_locked(ctx, version, handler, :product) end)

  # A pending refund belongs to Commerce even after ordinary product access ends.
  def commerce(ctx, version, handler),
    do: transaction(fn -> run_locked(ctx, version, handler, :commerce) end)

  @doc "Finish the disposable Health and library deletion together. The clock is an owner test seam."
  @spec complete_deletion(map(), String.t(), String.t(), (-> DateTime.t())) ::
          {:ok, :pending | :completed} | {:error, atom()}
  def complete_deletion(ctx, owner, id, clock \\ &DateTime.utc_now/0) do
    transaction(fn ->
      with {:ok, %__MODULE__{} = row} <- locked_workspace(ctx),
           {:ok, status} <- NewYou.FP004Lab.execute_deletion(ctx.subject, owner, id, clock) do
        complete(row, status)
      else
        _ -> {:error, :denied}
      end
    end)
  end

  defp complete(_, :pending), do: :pending

  defp complete(row, :completed) do
    case :erlang.binary_to_term(row.snapshot, [:safe]) do
      %{deleted: true} ->
        :completed

      state ->
        tombstone =
          if state.refund do
            state
            |> Map.take([:purchase_id, :refund, :entitlement, :status])
            |> Map.put(:deleted, true)
          else
            %{deleted: true}
          end

        case save_result(row.version, row, tombstone) do
          {:error, _} = error -> error
          _ -> :completed
        end
    end
  end

  defp transaction(fun) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    Ash.DataLayer.transaction(
      __MODULE__,
      fun,
      nil,
      %{type: :custom, metadata: %{}},
      rollback_on_error?: true
    )
    |> case do
      {:ok, :stale} -> {:error, :stale}
      {:error, reason} when is_atom(reason) -> {:error, reason}
      {:error, _} -> {:error, :unavailable}
      result -> result
    end
  end

  defp locked_workspace(ctx) do
    __MODULE__
    |> Ash.Query.filter(
      id == ^ctx.health.right and subject == ^ctx.subject and grant == ^ctx.grant
    )
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp allow_access(%{deleted: true}, _, _), do: {:error, :denied}
  defp allow_access(_, _, :commerce), do: :ok
  defp allow_access(_, subject, :product), do: NewYou.FP004Lab.account_open(subject)

  defp invoke(:product, state, row, _, handler), do: handler.(state, row.version)

  defp invoke(:commerce, state, row, version, handler) do
    keys = [:status, :refund, :entitlement, :purchase_id]

    with {:ok, result} <- handler.(Map.take(state, keys), row.version) do
      if version == :read,
        do: {:ok, result},
        else: {:ok, Map.merge(state, Map.take(result, [:status, :refund, :entitlement]))}
    end
  end

  defp run_locked(ctx, version, handler, mode) do
    with {:ok, %__MODULE__{} = row} <- locked_workspace(ctx),
         :ok <- if(version == :read or row.version == version, do: :ok, else: :stale),
         state = :erlang.binary_to_term(row.snapshot, [:safe]),
         :ok <- authorize_source(mode, state, ctx),
         {:ok, result} <- invoke(mode, state, row, version, handler) do
      save_result(version, row, result)
    else
      :stale -> :stale
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :denied}
    end
  end

  defp authorize_source(:commerce, %{refund: %{correction_digest: digest} = refund} = state, ctx)
       when is_binary(digest),
       do: authorize_signed_refund(state, refund, ctx)

  defp authorize_source(
         :commerce,
         %{assessment: %{}, refund: %{correction_digest: nil} = refund} = state,
         %{correction: nil} = ctx
       ),
       do: authorize_hosted_refund(state, refund, ctx)

  # A mismatched Commerce request cannot fall back to the participant path.
  defp authorize_source(:commerce, %{refund: %{}}, _), do: {:error, :denied}

  defp authorize_source(mode, state, ctx), do: authorize_participant_source(mode, state, ctx)

  # Only a recorded Plan-only obligation can use the signed Commerce observation
  # instead of participant credentials. Lock the original purchase before the right.
  defp authorize_signed_refund(state, refund, ctx) do
    with true <- state.purchase_id == ctx.purchase_id,
         %{grant: grant, component: :plan, amount_minor: amount, currency: :zar} <- refund,
         true <- grant == ctx.grant,
         {:ok, %{scope: :correction, component: :plan, amount_minor: ^amount} = fields} <-
           PlanPaymentObservation.verify(Map.get(ctx, :correction)),
         true <- :crypto.hash(:sha256, ctx.correction.signature) == refund.correction_digest,
         true <- fields.purchase_id == state.purchase_id and fields.source_id == state.purchase_id,
         true <- fields.recipient_id == ctx.subject,
         {:ok, {:qualified, scope}} <- SyntheticCorrections.locked_p1_grant_scope(grant),
         true <- scope.purchase_id == state.purchase_id and scope.recipient_id == ctx.subject,
         true <- :plan in scope.components,
         {:ok, nil} <- LabFulfilment.resolve(ctx) do
      allow_refund(state, ctx, scope)
    else
      _ -> {:error, :denied}
    end
  end

  # A hosted Bundle retains its recipient-session requirement. The hosted
  # settlement handler independently verifies acknowledgement and Plan amount.
  defp authorize_hosted_refund(state, refund, ctx) do
    with %{grant: grant, component: :plan, currency: :zar} <- refund,
         true <- grant == ctx.grant,
         :ok <- authorize_participant_source(:commerce, state, ctx),
         {:ok, %{purchase_id: purchase, recipient_id: recipient, components: components}} <-
           NewYou.Commerce.locked_hosted_component_source(grant),
         true <- purchase == ctx.purchase_id and recipient == ctx.subject,
         true <- :plan in components and :assessment in components do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

  defp authorize_participant_source(mode, state, ctx) do
    with {:ok, session} <- Map.fetch(ctx, :session),
         {:ok, right_state} <- NewYou.FP004Lab.HeldRight.observe(session, ctx.grant),
         :ok <- allow_access(state, ctx.subject, mode),
         true <- state.purchase_id == ctx.purchase_id,
         {:ok, consequence} <- LabFulfilment.resolve(ctx) do
      allow_source(state, right_state, consequence)
    else
      {:error, _} = error -> error
      _ -> {:error, :denied}
    end
  end

  defp allow_refund(%{status: :refund_pending, entitlement: :held}, ctx, scope) do
    with false <- MapSet.member?(scope.ended_components, :plan),
         {:ok, %{state: :held_unconsumed}} <-
           Ash.get(PlanRight, ctx.health.right, authorize?: false) do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

  defp allow_refund(%{status: status, refund: %{effect: id} = refund}, ctx, scope)
       when status in [:settling, :refunded] do
    with true <- MapSet.member?(scope.ended_components, :plan),
         {:ok, %{kind: :component_end, component: :plan} = effect} <-
           Ash.get(SyntheticCorrection, id, authorize?: false),
         true <- effect.source_id == scope.purchase_id,
         true <- effect.amount_minor == refund.amount_minor,
         true <- effect.receipt_id == ctx.correction.fields.receipt_id do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

  defp allow_refund(_, _, _), do: {:error, :denied}

  defp save_result(:read, _row, result), do: result

  defp save_result(_version, row, result) do
    case Ash.update(row, %{snapshot: encode(result), version: row.version + 1},
           action: :save,
           authorize?: false
         ) do
      {:ok, _} -> row.version + 1
      _ -> {:error, :write_failed}
    end
  end

  defp allow_source(%{status: :refund_pending, assessment: pin}, :closed, nil)
       when is_map(pin), do: :ok

  defp allow_source(%{status: status}, :closed, nil) when status in [:settling, :refunded],
    do: :ok

  defp allow_source(%{entitlement: :held}, :held, nil), do: :ok

  defp allow_source(
         %{entitlement: {:consumed, id}, request: request, history: history},
         :held,
         %LabFulfilment{receipt_id: id, request_id: request, plan: plan}
       ) do
    if List.last(history) == plan, do: :ok, else: {:error, :denied}
  end

  defp allow_source(_, _, _), do: {:error, :denied}
  # Only trusted local transitions construct snapshots. No request can supply a term.
  defp encode(state), do: :erlang.term_to_binary(state, [:compressed])
end

defmodule FP005Lab.WorkspaceMigration do
  use Ecto.Migration
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    create table(:fp005_workspaces, primary_key: false) do
      add(:id, :uuid, primary_key: true)
      add(:subject, :uuid, null: false)
      add(:grant, :uuid, null: false)
      add(:version, :integer, null: false, default: 0)
      add(:snapshot, :binary, null: false)
    end

    create table(:fp005_fulfilments, primary_key: false) do
      add :right_id, references(:entitlements_plan_rights, type: :uuid, on_delete: :delete_all),
        primary_key: true

      add :request_id, :uuid, null: false
      add :receipt_id, references(:fp005_initial_receipts, type: :uuid), null: false

      add :grant_id,
          references(:commerce_payment_consequences, type: :uuid, on_delete: :delete_all),
          null: false

      add :decision_id, references(:fp004_protocol_decisions, type: :uuid), null: false
      add :basis, :binary, null: false
      add :plan, :binary, null: false
      add :consumed_at, :utc_datetime_usec, null: false
    end

    create unique_index(:fp005_fulfilments, [:request_id])
    create unique_index(:fp005_fulfilments, [:receipt_id])
    create unique_index(:fp005_fulfilments, [:grant_id])
  end

  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    Sandbox.mode(Repo, :auto)

    try do
      result = Ecto.Migrator.up(Repo, 20_261_219_000_006, __MODULE__, log: false)
      true = result in [:ok, :already_up]
      :ok
    after
      Sandbox.mode(Repo, :manual)
    end
  end
end
