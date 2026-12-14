defmodule NewYou.Repo.Migrations.Well211AllocationApproval do
  use Ecto.Migration

  def change do
    create table(:commerce_allocation_approvals, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :offer_id, references(:commerce_offer_versions, type: :uuid), null: false
      add :created_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create unique_index(:commerce_allocation_approvals, [:offer_id],
             name: :commerce_allocation_approvals_offer_index
           )
  end
end
