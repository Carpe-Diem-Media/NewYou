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

  alias NewYou.Entitlements.LabFulfilment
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

  def run(ctx, version, handler) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    Ash.DataLayer.transaction(
      __MODULE__,
      fn -> run_locked(ctx, version, handler) end,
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

  defp run_locked(ctx, version, handler) do
    with {:ok, %__MODULE__{} = row} <-
           __MODULE__
           |> Ash.Query.filter(
             id == ^ctx.health.right and subject == ^ctx.subject and grant == ^ctx.grant
           )
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         :ok <- if(version == :read or row.version == version, do: :ok, else: :stale),
         state = :erlang.binary_to_term(row.snapshot, [:safe]),
         {:ok, right_state} <- NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant),
         true <- state.purchase_id == ctx.purchase_id,
         {:ok, consequence} <- LabFulfilment.resolve(ctx),
         :ok <- allow_source(state, right_state, consequence),
         {:ok, result} <- handler.(state, row.version) do
      save_result(version, row, result)
    else
      :stale -> :stale
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :denied}
    end
  end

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
