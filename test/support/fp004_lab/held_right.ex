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

      {:ok, {:busy, kind}} when retry? ->
        wait_and_recheck(credentials, id, kind)

      _ ->
        {:error, :unavailable}
    end
  end

  # Drop Identity locks before waiting behind a grant. Never reuse the
  # previous session or source decision after the wait.
  defp wait_and_recheck(credentials, id, kind) do
    case Ash.transact(Purchase, fn -> wait_for_source(kind, id) end) do
      {:ok, {:ok, _}} -> observe(credentials, id, false)
      _ -> {:error, :unavailable}
    end
  end

  defp wait_for_source(:plan, id), do: SyntheticCorrections.locked_p1_grant_scope(id)
  defp wait_for_source(:s1_fixture, id), do: Commerce.locked_hosted_component_source(id)
  defp wait_for_source(_, _), do: {:error, :unavailable}

  # Purchase replay takes Account first, while grant delivery takes Purchase
  # first. Do not wait for either while holding the other's required lock.
  defp observe_locked(credentials, id) do
    with {:ok, %{account_id: account_id}} <- Identity.authorize_canonical_session(credentials),
         {:ok, %PaymentConsequence{purchase_id: pid, delivery_kind: kind}} <-
           Ash.get(PaymentConsequence, id, authorize?: false) do
      purchase =
        Purchase
        |> Ash.Query.filter(id == ^pid)
        |> Ash.Query.select([:id])
        |> Ash.Query.lock("FOR UPDATE SKIP LOCKED")
        |> Ash.read_one(authorize?: false)

      case purchase do
        {:ok, %Purchase{}} -> classify(kind, account_id, credentials, id)
        {:ok, nil} -> {:busy, kind}
        _ -> {:error, :unavailable}
      end
    else
      _ -> {:error, :unavailable}
    end
  end

  # Bundle eligibility belongs to the hosted component owners. An Assessment
  # alone or a payment awaiting delivery cannot establish a held Plan.
  defp classify(:s1_fixture, account_id, _, id) do
    with {:ok, %{recipient_id: ^account_id, consequence: %{fulfilled_at: %DateTime{}}} = source} <-
           Commerce.locked_hosted_component_source(id),
         :ok <- bundle_component(source),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(account_id) do
      bundle_status(source)
    else
      _ -> {:error, :unavailable}
    end
  end

  defp classify(:plan, account_id, credentials, id) do
    with {:ok, %{recipient_id: ^account_id}} <- Commerce.paid_plan_source(id),
         {:ok, {:qualified, %{recipient_id: ^account_id} = scope}} <-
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

  defp bundle_component(%{components: components}) do
    if :plan in components and :assessment in components, do: :ok, else: :unavailable
  end

  defp bundle_status(%{recipient_id: recipient, purchase_id: purchase} = source) do
    case stored_right(source) do
      {:ok, %PlanRight{state: :ended}} ->
        :closed

      {:ok, %PlanRight{state: :held_unconsumed}} ->
        with {:ok, {^recipient, :bundle}} <- Entitlements.locked_declaration_source(purchase),
             do: :held

      _ ->
        {:error, :unavailable}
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
