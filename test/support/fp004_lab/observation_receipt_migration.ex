defmodule NewYou.FP004Lab.ObservationReceiptMigration do
  use Ecto.Migration

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    alter table(:fp004_export_observations) do
      add :sink_receipt_id, :uuid
    end
  end
end
