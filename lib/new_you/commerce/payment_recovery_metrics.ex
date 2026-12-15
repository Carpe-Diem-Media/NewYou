defmodule NewYou.Commerce.PaymentRecoveryMetrics do
  @moduledoc false

  if Mix.env() == :dev do
    alias NewYou.Commerce.{HostedDispatch, PaymentConsequence, Purchase, VerifiedPayment}

    require Ash.Query

    @event [:new_you, :commerce, :payment_recovery]

    @doc """
    Publish aggregate Paystack TEST recovery measurements from durable Commerce records.

    Verify age starts at purchase acceptance. Plan delivery age starts when Commerce
    establishes the consequence. Read failures report availability without clearing
    the last measured counts. Measurements never contain source identifiers.
    """
    @spec publish() :: :ok
    def publish do
      case sample() do
        {:ok, measurements} ->
          :telemetry.execute(@event ++ [:sample], measurements, %{})
          :telemetry.execute(@event ++ [:status], %{available: 1}, %{})

        {:error, _} ->
          :telemetry.execute(@event ++ [:status], %{available: 0}, %{})
      end
    rescue
      _ -> :telemetry.execute(@event ++ [:status], %{available: 0}, %{})
    end

    defp sample do
      awaiting_verify =
        Ash.Query.filter(
          Purchase,
          exists(
            HostedDispatch,
            attempt_id == parent(attempt_id) and integration == :voelgoedwinkel and
              not is_nil(claim_id)
          ) and
            not exists(VerifiedPayment, purchase_id == parent(id) and collection_kind == :primary)
        )

      awaiting_plan =
        Ash.Query.filter(
          PaymentConsequence,
          delivery_kind == :plan and is_nil(fulfilled_at) and
            payment.provider_receipt.integration == :voelgoedwinkel
        )

      with {:ok, verify} <- aggregate(awaiting_verify, :accepted_at),
           {:ok, plan} <- aggregate(awaiting_plan, :established_at) do
        now = DateTime.utc_now()

        {:ok,
         %{
           verify_open_count: verify.open_count,
           verify_oldest_age_seconds: age(now, verify.oldest),
           plan_open_count: plan.open_count,
           plan_oldest_age_seconds: age(now, plan.oldest)
         }}
      end
    end

    defp aggregate(query, timestamp) do
      Ash.aggregate(query, [{:open_count, :count}, {:oldest, :min, field: timestamp}],
        authorize?: false,
        timeout: 2_000
      )
    end

    defp age(_now, nil), do: 0
    defp age(now, oldest), do: max(DateTime.diff(now, oldest), 0)
  end
end
