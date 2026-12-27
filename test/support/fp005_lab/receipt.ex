defmodule FP005Lab.ReceiptDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource FP005Lab.Receipt
  end
end

defmodule FP005Lab.Receipt do
  @moduledoc "Disposable initial-delivery receipt. No native entitlement effect."
  use Ash.Resource,
    otp_app: :new_you,
    domain: FP005Lab.ReceiptDomain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp005_initial_receipts"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:right_id, :fingerprint]
      upsert? true
      upsert_identity :initial_right
      upsert_fields []
      return_skipped_upsert? true
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :right_id, :uuid, allow_nil?: false
    attribute :fingerprint, :string, allow_nil?: false
  end

  identities do
    identity :initial_right, [:right_id]
  end

  def record({_, right, _, _, _} = binding) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    fingerprint =
      :crypto.hash(:sha256, :erlang.term_to_binary(binding, [:deterministic])) |> Base.encode16()

    case Ash.create(__MODULE__, %{right_id: right, fingerprint: fingerprint},
           action: :record,
           authorize?: false
         ) do
      {:ok, %{fingerprint: ^fingerprint, id: id}} -> {:ok, id}
      {:ok, _} -> {:error, :conflict}
      {:error, _} -> {:error, :unavailable}
    end
  end
end

defmodule FP005Lab.ReceiptMigration do
  use Ecto.Migration
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    create table(:fp005_initial_receipts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :right_id, :uuid, null: false
      add :fingerprint, :text, null: false
    end

    create unique_index(:fp005_initial_receipts, [:right_id])
  end

  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    Sandbox.mode(Repo, :auto)

    try do
      result = Ecto.Migrator.up(Repo, 20_261_219_000_005, __MODULE__, log: false)
      true = result in [:ok, :already_up]
      :ok
    after
      Sandbox.mode(Repo, :manual)
    end
  end
end
