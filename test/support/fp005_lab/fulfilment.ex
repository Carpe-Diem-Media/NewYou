defmodule NewYou.Entitlements.LabDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource NewYou.Entitlements.LabFulfilment
  end
end

defmodule NewYou.Entitlements.LabFulfilment do
  @moduledoc """
  Disposable extension of the paid Plan right. Payment state remains native.
  The workspace transaction owns the purchase lock and rechecks the session,
  Privacy and current source before reading or committing this consequence.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Entitlements.LabDomain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias NewYou.Commerce.PaymentConsequence
  alias NewYou.Entitlements.PlanRight
  require Ash.Query

  postgres do
    table "fp005_fulfilments"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :consume do
      public? false
      accept [:right_id, :request_id, :receipt_id, :grant_id, :decision_id, :basis, :plan]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :right_id, :uuid, primary_key?: true, allow_nil?: false
    attribute :request_id, :uuid, allow_nil?: false
    attribute :receipt_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :decision_id, :uuid, allow_nil?: false
    attribute :basis, :binary, sensitive?: true, allow_nil?: false
    attribute :plan, :binary, sensitive?: true, allow_nil?: false
    create_timestamp :consumed_at
  end

  def resolve(ctx) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    with true <- Ash.DataLayer.in_transaction?(__MODULE__),
         {:ok, %{purchase_id: purchase, payment_id: payment}} when purchase == ctx.purchase_id <-
           Ash.get(PaymentConsequence, ctx.grant, authorize?: false),
         {:ok, %PlanRight{}} <-
           PlanRight
           |> Ash.Query.filter(
             id == ^ctx.health.right and component == :plan and
               recipient_id == ^ctx.subject and purchase_id == ^purchase and
               payment_id == ^payment
           )
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         {:ok, row} <-
           Ash.get(__MODULE__, ctx.health.right, authorize?: false, not_found_error?: false) do
      {:ok, row}
    else
      _ -> {:error, :denied}
    end
  end

  def consume(ctx, request, receipt, plan) do
    attrs = %{
      right_id: ctx.health.right,
      grant_id: ctx.grant,
      request_id: request.request,
      receipt_id: receipt,
      decision_id: request.decision,
      basis: request.basis,
      plan: plan
    }

    with {:ok, nil} <- resolve(ctx),
         {:ok, _} <- Ash.create(__MODULE__, attrs, action: :consume, authorize?: false) do
      :ok
    else
      {:ok, %__MODULE__{}} -> {:error, :conflict}
      {:error, :denied} -> {:error, :denied}
      {:error, _} -> {:error, :unavailable}
    end
  end
end
