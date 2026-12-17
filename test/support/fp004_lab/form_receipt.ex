defmodule NewYou.FP004Lab.FormReceipt do
  @moduledoc """
  Private TEST form command metadata. Records an authenticated command once,
  including unchanged submissions, without copying the answer into a receipt.
  Only the matching active event supplies the answer when replaying.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query

  postgres do
    table "fp004_lab_form_receipts"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:subject_id, :operation_id, :event_id, :basis, :unchanged]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :subject_id, :uuid, allow_nil?: false, public?: false
    attribute :operation_id, :uuid, allow_nil?: false, public?: false
    attribute :event_id, :uuid, allow_nil?: false, public?: false
    attribute :basis, :string, allow_nil?: false, public?: false, sensitive?: true
    attribute :unchanged, :boolean, allow_nil?: false, public?: false
  end

  identities do
    identity :command, [:subject_id, :operation_id]
  end

  @doc false
  def for_operation(subject, operation) do
    __MODULE__
    |> Ash.Query.filter(subject_id == ^subject and operation_id == ^operation)
  end
end
