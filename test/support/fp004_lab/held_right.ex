defmodule NewYou.FP004Lab.HeldRight do
  @moduledoc false

  alias NewYou.{Commerce, Entitlements, Identity}
  alias NewYou.Commerce.{PaymentConsequence, Purchase, SyntheticCorrection, SyntheticCorrections}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  require Ash.Query

  # This is a TEST observation, not a grant or permission to use a Plan.
  def observe(credentials, consequence_id) do
    observe(credentials, consequence_id, not Ash.DataLayer.in_transaction?(Purchase))
  end

  defp observe(credentials, id, retry?) do
    case Ash.transact(SyntheticCorrection, fn -> observe_locked(credentials, id) end) do
      {:ok, status} when status in [:pending, :held, :closed] ->
        {:ok, status}

      {:ok, :busy} when retry? ->
        wait_and_recheck(credentials, id)

      _ ->
        {:error, :unavailable}
    end
  end

  # Drop Identity locks before waiting behind a grant. Never reuse the
  # previous session or source decision after the wait.
  defp wait_and_recheck(credentials, id) do
    case Ash.transact(Purchase, fn -> SyntheticCorrections.locked_p1_grant_scope(id) end) do
      {:ok, {:ok, _}} -> observe(credentials, id, false)
      _ -> {:error, :unavailable}
    end
  end

  # Purchase replay takes Account first, while grant delivery takes Purchase
  # first. Do not wait for either while holding the other's required lock.
  defp observe_locked(credentials, id) do
    with {:ok, %{account_id: account_id}} <- Identity.authorize_canonical_session(credentials),
         {:ok, %{recipient_id: ^account_id, purchase_id: pid}} <- Commerce.paid_plan_source(id),
         {:ok, %Purchase{}} <-
           Purchase
           |> Ash.Query.filter(id == ^pid)
           |> Ash.Query.select([:id])
           |> Ash.Query.lock("FOR UPDATE SKIP LOCKED")
           |> Ash.read_one(authorize?: false) do
      classify(account_id, credentials, id)
    else
      {:ok, nil} -> :busy
      _ -> {:error, :unavailable}
    end
  end

  defp classify(account_id, credentials, id) do
    with {:ok, {:qualified, %{recipient_id: ^account_id} = scope}} <-
           SyntheticCorrections.locked_p1_grant_scope(id),
         true <- :plan in scope.components,
         {:ok, %PaymentConsequence{} = consequence} <-
           Ash.get(PaymentConsequence, id, authorize?: false),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(account_id),
         {:ok, rights} <- Entitlements.plan_rights(credentials),
         {:ok, right} <- stored_right(scope) do
      cond do
        MapSet.member?(scope.ended_components, :plan) -> :closed
        right && Enum.any?(rights, &(&1.id == right.id)) -> :held
        match?(%PlanRight{state: :ended}, right) -> :closed
        is_nil(right) and is_nil(consequence.fulfilled_at) -> :pending
        # Temporary invisibility or incomplete owner evidence is not a terminal closure.
        true -> {:error, :unavailable}
      end
    else
      _ -> {:error, :unavailable}
    end
  end

  defp stored_right(scope) do
    PlanRight
    |> Ash.Query.filter(
      purchase_id == ^scope.purchase_id and payment_id == ^scope.payment_id and
        recipient_id == ^scope.recipient_id and component == :plan
    )
    |> Ash.read_one(authorize?: false)
  end
end
