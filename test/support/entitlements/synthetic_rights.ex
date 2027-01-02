defmodule NewYou.Entitlements.SyntheticRights do
  @moduledoc """
  Entitlements' TEST-only convergence boundary. A correction affects only its
  paid source and component. Source and Privacy locks remain held until the
  Entitlements commit.
  """
  alias NewYou.Commerce.{FixtureDisputes, FixtureRefunds, SyntheticCorrections}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.{Identity, Repo}
  alias NewYou.Privacy.SyntheticSuppression
  require Ash.Query

  @doc """
  Converge the current right set from committed Commerce and Privacy facts.
  Suppressed sources create no rights. Missing Privacy authority fails closed.
  """
  @spec converge(String.t()) :: {:ok, [PlanRight.t()]} | {:error, :grant_unavailable}
  def converge(id) do
    with false <- Ash.DataLayer.in_transaction?(PlanRight),
         {:ok, rights} when is_list(rights) <-
           Ash.transact(PlanRight, fn -> converge_from_source(id) end) do
      {:ok, rights}
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  @doc """
  Apply only the effect committed by Commerce. A correction may end an
  existing right or leave it absent. Suppression still permits ending an
  existing right. Only the original grant may create rights.
  """
  @spec apply_correction(String.t()) :: :ok | {:error, :grant_unavailable}
  def apply_correction(id) do
    with false <- Ash.DataLayer.in_transaction?(PlanRight),
         {:ok, :ok} <-
           Ash.transact(PlanRight, fn -> apply_current_effect(id) end) do
      :ok
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  @doc false
  @spec apply_hosted_refund(Ecto.UUID.t()) :: :ok | {:error, :grant_unavailable}
  def apply_hosted_refund(id) do
    with false <- Ash.DataLayer.in_transaction?(PlanRight),
         {:ok, :ok} <- transact_hosted_effect(id) do
      :ok
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  @doc false
  @spec apply_dispute(Ecto.UUID.t()) :: {:ok, pos_integer()} | {:error, :grant_unavailable}
  def apply_dispute(id) do
    with false <- Ash.DataLayer.in_transaction?(PlanRight),
         {:ok, version} <- transact_dispute_effect(id) do
      {:ok, version}
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  @doc false
  @spec apply_paystack_dispute(Ecto.UUID.t()) ::
          {:ok, pos_integer()} | {:error, :grant_unavailable}
  def apply_paystack_dispute(id) do
    with false <- Ash.DataLayer.in_transaction?(PlanRight),
         {:ok, version} <-
           transact_paystack_dispute(id) do
      {:ok, version}
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  defp transact_paystack_dispute(id) do
    Repo.without_query_telemetry(fn ->
      Ash.transact(PlanRight, fn -> apply_locked_paystack_dispute(id) end)
    end)
  end

  defp apply_locked_paystack_dispute(id) do
    with {:ok, scope, effect, version} <- NewYou.Commerce.PaystackDisputeCase.locked_effect(id),
         :ok <- apply_paystack_effect(scope, effect) do
      version
    end
  end

  defp apply_paystack_effect(%{payment_id: payment_id}, effect)
       when effect in [:end, :suspend, :restore] do
    with :ok <- restore_scope_clear(payment_id, effect) do
      PlanRight
      |> Ash.Query.filter(
        payment_id == ^payment_id and state in [:held_unconsumed, :suspended, :consumed]
      )
      |> Ash.read!(authorize?: false)
      |> Enum.reduce_while(:ok, &reduce_paystack_right(&1, &2, effect))
    end
  end

  defp apply_paystack_effect(_scope, :withhold), do: {:error, :grant_unavailable}

  defp reduce_paystack_right(right, :ok, effect) do
    case apply_paystack_right(right, effect) do
      :ok -> {:cont, :ok}
      error -> {:halt, error}
    end
  end

  defp restore_scope_clear(_payment_id, effect) when effect != :restore, do: :ok

  defp restore_scope_clear(payment_id, :restore),
    do: NewYou.Commerce.paystack_dispute_restore_clear_locked?(payment_id)

  defp apply_paystack_right(%PlanRight{state: state} = right, :suspend)
       when state in [:held_unconsumed, :consumed],
       do: update_paystack_right(right, :suspend_paystack_dispute)

  defp apply_paystack_right(%PlanRight{state: :suspended} = right, :restore) do
    restore_paystack_right(right)
  end

  defp apply_paystack_right(%PlanRight{state: :held_unconsumed} = right, :restore) do
    restore_paystack_right(right)
  end

  defp apply_paystack_right(%PlanRight{} = right, :end),
    do: update_paystack_right(right, :end_paystack_dispute)

  defp apply_paystack_right(_right, _effect), do: :ok

  defp restore_paystack_right(right) do
    with :ok <- NewYou.Commerce.paystack_dispute_restore_clear_locked?(right.payment_id),
         {:ok, effect} <-
           NewYou.Commerce.paystack_dispute_right_effect_locked(
             right.payment_id,
             right.component
           ),
         {:ok, fixture_effect} <- fixture_dispute_effect(right) do
      apply_paystack_restoration(right, combine_access_effect(effect, fixture_effect))
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  defp apply_paystack_restoration(right, :end),
    do: update_paystack_right(right, :end_paystack_dispute)

  defp apply_paystack_restoration(_right, effect) when effect in [:suspend, :withhold], do: :ok

  defp apply_paystack_restoration(%PlanRight{state: :suspended} = right, effect)
       when effect in [:available, :restore] do
    with {:ok, :allowed} <- Identity.locked_fixture_recipient(right.recipient_id),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(right.recipient_id) do
      update_paystack_right(right, restore_paystack_action(right))
    else
      {:ok, :suppressed} -> :ok
      _ -> {:error, :grant_unavailable}
    end
  end

  defp apply_paystack_restoration(_right, effect) when effect in [:available, :restore], do: :ok

  defp restore_paystack_action(%PlanRight{consumed_delivery_id: nil}),
    do: :restore_paystack_dispute

  defp restore_paystack_action(%PlanRight{}), do: :restore_consumed_paystack_dispute

  defp fixture_dispute_effect(%PlanRight{component: :plan, payment_id: payment_id}),
    do: NewYou.Commerce.FixtureDisputes.right_effect(payment_id, :plan)

  defp fixture_dispute_effect(%PlanRight{}), do: {:ok, :available}

  defp update_paystack_right(right, action) do
    case Ash.update(right, %{}, action: action, authorize?: false) do
      {:ok, _} -> :ok
      _ -> {:error, :grant_unavailable}
    end
  end

  defp transact_dispute_effect(id) do
    Repo.without_query_telemetry(fn ->
      Ash.transact(PlanRight, fn -> apply_locked_dispute_effect(id) end)
    end)
  end

  defp apply_locked_dispute_effect(id) do
    with {:ok, scope, effect, version} <- FixtureDisputes.locked_effect(id),
         {:ok, _} <- apply_dispute_effect(scope, effect) do
      version
    end
  end

  defp apply_dispute_effect(_scope, :none), do: {:ok, nil}

  defp apply_dispute_effect(scope, :end), do: end_component(scope, :plan)

  defp apply_dispute_effect(scope, :suspend) do
    change_right(scope, :plan, [:held_unconsumed], :suspend_component)
  end

  defp apply_dispute_effect(scope, :restore) do
    with :ok <- allow_plan_recipient(scope),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(scope.recipient_id) do
      change_right(scope, :plan, [:suspended], :restore_component)
    else
      {:ok, :suppressed} -> {:ok, nil}
      _ -> {:error, :grant_unavailable}
    end
  end

  defp allow_plan_recipient(scope) do
    Repo.without_query_telemetry(fn ->
      case Identity.locked_fixture_recipient(scope.recipient_id) do
        {:ok, :allowed} -> :ok
        _ -> {:error, :grant_unavailable}
      end
    end)
  end

  defp transact_hosted_effect(id) do
    NewYou.Repo.without_query_telemetry(fn ->
      Ash.transact(PlanRight, fn -> apply_hosted_effect(id) end)
    end)
  end

  defp apply_hosted_effect(id) do
    with {:ok, scope, component} <- FixtureRefunds.locked_component_effect(id) do
      apply_effect(scope, %{kind: :component_end, component: component})
    end
  end

  defp converge_from_source(id) do
    case SyntheticCorrections.locked_paid_scope(id) do
      {:ok, %{materialize?: true} = scope} -> converge_locked(scope)
      _ -> {:error, :grant_unavailable}
    end
  end

  defp apply_current_effect(id) do
    with {:ok, scope, effect} <- SyntheticCorrections.locked_effect(id),
         do: apply_effect(scope, effect)
  end

  defp apply_current_p1(id) do
    with {:ok, {_, %{payment_id: payment_id}} = scope} <-
           SyntheticCorrections.locked_p1_grant_scope(id),
         {:ok, effect} <-
           NewYou.Commerce.paystack_dispute_right_effect_locked(payment_id, :plan) do
      case effect do
        :available ->
          apply_p1(scope)

        :restore ->
          apply_restored_p1(scope, payment_id)

        :end ->
          :withheld

        effect when effect in [:suspend, :withhold] ->
          {:error, :grant_unavailable}
      end
    end
  end

  defp apply_restored_p1(scope, payment_id) do
    with :ok <- restore_scope_clear(payment_id, :restore), do: apply_p1(scope)
  end

  defp apply_effect(scope, effect) do
    case SyntheticSuppression.locked_status(scope.recipient_id) do
      {:ok, status} when status in [:allowed, :suppressed] ->
        apply_committed_effect(scope, effect)

      _ ->
        {:error, :grant_unavailable}
    end
  end

  defp apply_committed_effect(scope, %{kind: :component_end, component: component}) do
    if MapSet.member?(scope.ended_components, component) do
      with {:ok, _} <- end_component(scope, component), do: :ok
    else
      {:error, :grant_unavailable}
    end
  end

  defp apply_committed_effect(_scope, %{kind: :excess_satisfied}), do: :ok

  @doc "Apply the original P1 grant under the current Commerce, Identity and Privacy authority."
  @spec grant_p1(String.t()) :: {:ok, PlanRight.t() | :withheld} | {:error, :grant_unavailable}
  def grant_p1(consequence_id) do
    case Ash.transact(PlanRight, fn -> apply_current_p1(consequence_id) end) do
      {:ok, outcome} when outcome == :withheld or is_struct(outcome, PlanRight) -> {:ok, outcome}
      _ -> {:error, :grant_unavailable}
    end
  end

  defp apply_p1({:qualified, scope}) do
    case converge_locked(scope) do
      [] -> :withheld
      [right] -> right
      error -> error
    end
  end

  defp apply_p1({:hosted_ended, scope}) do
    scope = Map.put(scope, :ended_components, MapSet.new([:plan]))

    with :ok <- apply_effect(scope, %{kind: :component_end, component: :plan}), do: :withheld
  end

  defp apply_p1({:hosted_suspended, scope}) do
    case apply_p1({:legacy, scope}) do
      %PlanRight{} ->
        with {:ok, right} <- apply_dispute_effect(scope, :suspend), do: right

      result ->
        result
    end
  end

  defp apply_p1({kind, scope}) when kind in [:legacy, :hosted_restored] do
    with :ok <- allow_plan_recipient(scope),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(scope.recipient_id),
         {:ok, right} <- Ash.create(PlanRight, scope, action: :grant, authorize?: false) do
      right
    else
      {:ok, :suppressed} -> :withheld
      _ -> {:error, :grant_unavailable}
    end
  end

  @doc false
  def apply_hosted_components(id) do
    with {:ok, %{components: components, consequence: %{fulfilled_at: nil}} = source} <-
           NewYou.Commerce.locked_hosted_component_source(id),
         {:ok, :allowed} <- NewYou.Identity.locked_fixture_recipient(source.recipient_id),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(source.recipient_id),
         {:ok, resolution_id} <- apply_hosted_components_for_effect(source, components) do
      {:ok, resolution_id}
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  defp apply_hosted_components_for_effect(source, components) do
    deliver_hosted_components(source, components)
  end

  defp deliver_hosted_components(source, components) do
    with {:ok, assessment_id} <- apply_hosted_component(source, :assessment),
         :ok <- maybe_apply_hosted_plan(source, components) do
      {:ok, assessment_id}
    end
  end

  defp maybe_apply_hosted_plan(source, components) do
    if :plan in components do
      with {:ok, _} <- apply_hosted_component(source, :plan), do: :ok
    else
      :ok
    end
  end

  defp apply_hosted_component(source, component) do
    case FixtureRefunds.processed_component_refund(source, component) do
      {:ok, nil} ->
        grant_hosted_component(source, component)

      {:ok, refund} ->
        with {:ok, _} <- end_component(source, component), do: {:ok, refund.id}

      error ->
        error
    end
  end

  defp grant_hosted_component(source, :assessment) do
    with {:ok, effect} <-
           NewYou.Commerce.paystack_dispute_right_effect_locked(source.payment_id, :assessment),
         true <- effect in [:available, :restore],
         :ok <- restore_scope_clear(source.payment_id, effect),
         {:ok, right} <-
           grant_or_reuse_hosted_assessment(source) do
      {:ok, right.id}
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  defp grant_hosted_component(source, :plan) do
    with {:ok, effect} <- hosted_plan_effect(source) do
      grant_plan_for_effect(source, effect)
    end
  end

  defp hosted_plan_effect(source) do
    with {:ok, fixture_effect} <-
           NewYou.Commerce.FixtureDisputes.right_effect(source.payment_id, :plan),
         {:ok, paystack_effect} <-
           NewYou.Commerce.paystack_dispute_right_effect_locked(source.payment_id, :plan) do
      {:ok, combine_access_effect(fixture_effect, paystack_effect)}
    end
  end

  defp grant_plan_for_effect(source, :available), do: grant_component(source, :plan)

  defp grant_plan_for_effect(source, :restore) do
    with :ok <- restore_scope_clear(source.payment_id, :restore),
         do: grant_component(source, :plan)
  end

  # A final loss before delivery converges the held component to ended.
  defp grant_plan_for_effect(source, :end) do
    with {:ok, _} <- end_component(source, :plan), do: {:ok, nil}
  end

  defp grant_plan_for_effect(_source, _effect), do: {:error, :grant_unavailable}

  defp combine_access_effect(:end, _), do: :end
  defp combine_access_effect(_, :end), do: :end
  defp combine_access_effect(:suspend, _), do: :suspend
  defp combine_access_effect(_, :suspend), do: :suspend
  defp combine_access_effect(:withhold, _), do: :withhold
  defp combine_access_effect(_, :withhold), do: :withhold
  defp combine_access_effect(:restore, _), do: :restore
  defp combine_access_effect(_, :restore), do: :restore
  defp combine_access_effect(_, _), do: :available

  defp converge_locked(scope) do
    with :ok <- allow_eligible_plan_component(scope),
         {:ok, :allowed} <- SyntheticSuppression.locked_status(scope.recipient_id) do
      converge_components(scope)
    else
      {:ok, :suppressed} -> []
      _ -> {:error, :grant_unavailable}
    end
  end

  defp allow_eligible_plan_component(scope) do
    if :plan in scope.components and not MapSet.member?(scope.ended_components, :plan),
      do: allow_plan_recipient(scope),
      else: :ok
  end

  defp converge_components(scope) do
    Enum.reduce_while(scope.components, [], fn component, rights ->
      case apply_component(scope, component) do
        {:ok, nil} -> {:cont, rights}
        {:ok, right} -> {:cont, [right | rights]}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      rights when is_list(rights) -> Enum.reverse(rights)
      error -> error
    end
  end

  defp apply_component(scope, component) do
    if MapSet.member?(scope.ended_components, component) do
      end_component(scope, component)
    else
      grant_component(scope, component)
    end
  end

  defp grant_component(scope, component) do
    attrs = Map.take(scope, [:purchase_id, :payment_id, :recipient_id])

    Ash.create(PlanRight, Map.put(attrs, :component, component),
      action: :grant,
      authorize?: false
    )
  end

  defp grant_or_reuse_hosted_assessment(source) do
    query =
      Ash.Query.filter(
        PlanRight,
        purchase_id == ^source.purchase_id and payment_id == ^source.payment_id and
          recipient_id == ^source.recipient_id and component == :assessment
      )

    case Ash.read_one(query, authorize?: false) do
      {:ok, %PlanRight{state: state} = right}
      when state in [:held_unconsumed, :suspended, :consumed] ->
        {:ok, right}

      {:ok, nil} ->
        with {:ok, credit} when credit in [:none, :consumed] <-
               NewYou.Entitlements.ordinary_assessment_credit(source.recipient_id),
             do: grant_component(source, :assessment)

      _ ->
        {:error, :grant_unavailable}
    end
  end

  defp end_component(scope, component) do
    change_right(scope, component, [:held_unconsumed, :suspended, :consumed], :end_component)
  end

  defp change_right(scope, component, states, action) do
    query =
      Ash.Query.filter(
        PlanRight,
        purchase_id == ^scope.purchase_id and payment_id == ^scope.payment_id and
          recipient_id == ^scope.recipient_id and component == ^component
      )

    case Ash.read_one(query, authorize?: false) do
      {:ok, %PlanRight{state: state} = right} ->
        if state in states do
          Ash.update(right, %{}, action: action, authorize?: false)
        else
          {:ok, right}
        end

      result ->
        result
    end
  end
end
