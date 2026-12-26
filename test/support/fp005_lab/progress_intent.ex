defmodule FP005Lab.ProgressDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource FP005Lab.ProgressIntent
  end
end

defmodule FP005Lab.ProgressIntent do
  @moduledoc """
  Disposable TEST replay binding for ordinary and mixed progress. Only the
  submission type and behavioural fields contribute to the intent digest.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: FP005Lab.ProgressDomain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp005_lab_progress_intents"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:operation_id, :intent]
      upsert? true
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :operation_id, :uuid, primary_key?: true, allow_nil?: false, public?: false
    attribute :intent, :binary, allow_nil?: false, public?: false, sensitive?: true
  end

  def reconcile(operation_id, kind, period, value) do
    intent = :crypto.hash(:sha256, :erlang.term_to_binary({kind, period, value}))
    attrs = %{operation_id: operation_id, intent: intent}

    case Ash.create(__MODULE__, attrs, action: :record, authorize?: false) do
      {:ok, %{intent: ^intent}} -> :ok
      {:ok, %__MODULE__{}} -> :conflict
      {:error, _} = error -> error
    end
  end
end
