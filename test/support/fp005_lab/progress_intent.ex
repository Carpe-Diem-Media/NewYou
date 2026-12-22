defmodule FP005Lab.ProgressDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource FP005Lab.ProgressIntent
  end
end

defmodule FP005Lab.ProgressIntent do
  @moduledoc """
  Disposable TEST replay binding for the behavioural part of a mixed check-in.
  Health owns the observation and returns the same event ID on an exact retry.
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
      accept [:health_receipt, :intent]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :health_receipt, :uuid, primary_key?: true, allow_nil?: false, public?: false
    attribute :intent, :binary, allow_nil?: false, public?: false, sensitive?: true
  end

  def reconcile(receipt, period, value) do
    intent = :crypto.hash(:sha256, :erlang.term_to_binary({period, value}))

    case Ash.get(__MODULE__, receipt, authorize?: false, not_found_error?: false) do
      {:ok, nil} ->
        attrs = %{health_receipt: receipt, intent: intent}

        with {:ok, _} <- Ash.create(__MODULE__, attrs, action: :record, authorize?: false) do
          {:ok, receipt}
        end

      {:ok, %{intent: ^intent}} ->
        {:ok, receipt}

      {:ok, %__MODULE__{}} ->
        :conflict

      {:error, _} = error ->
        error
    end
  end
end
