defmodule NewYou.Entitlements do
  @moduledoc """
  Entitlements owns Plan rights. It grants a held right only for a committed
  Commerce source and permits the original recipient to read it through Identity.
  """
  use Ash.Domain, otp_app: :new_you

  alias NewYou.Identity
  alias NewYou.Entitlements.{AssessmentCreditEvidence, PlanRight}

  require Ash.Query

  resources do
    resource PlanRight
    resource AssessmentCreditEvidence
  end

  @doc """
  Read whether the canonical recipient has an unused ordinary paid Assessment
  credit. The caller must hold the recipient's current Privacy scope lock in
  this transaction. Premium credits and Plan rights do not enter the result.
  Explicit owner evidence is required for an authoritative absence.
  """
  @spec ordinary_assessment_credit(Ecto.UUID.t()) ::
          {:ok, :unused | :consumed | :none} | {:error, :credit_evidence_unavailable}
  if Mix.env() == :test do
    def ordinary_assessment_credit(recipient_id) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %{ordinary_state: state} = baseline} when state != :unavailable <-
             Ash.get(AssessmentCreditEvidence, recipient_id, authorize?: false, error?: false),
           {:ok, active?} <-
             PlanRight
             |> Ash.Query.filter(
               recipient_id == ^recipient_id and component == :assessment and
                 state in [:held_unconsumed, :suspended] and is_nil(consumed_delivery_id)
             )
             |> Ash.exists(authorize?: false),
           {:ok, native} <- latest_native_assessment_consumption(recipient_id) do
        ordinary_state(baseline, active?, native)
      else
        _ -> {:error, :credit_evidence_unavailable}
      end
    end

    defp ordinary_state(_, true, _), do: {:ok, :unused}

    defp ordinary_state(
           %{ordinary_state: state, credit_id: id, recipient_id: recipient},
           false,
           _
         )
         when state in [:available_unused, :held_unconsumed] do
      case Ash.get(PlanRight, id, authorize?: false, error?: false) do
        {:ok,
         %PlanRight{
           recipient_id: ^recipient,
           component: :assessment,
           consumed_delivery_id: delivery
         } = right}
        when not is_nil(delivery) ->
          case NewYou.Temperament.native_delivery_receipt_matches?(native_consumption(right)) do
            {:ok, true} -> {:ok, :consumed}
            _ -> {:error, :credit_evidence_unavailable}
          end

        {:ok, _} ->
          {:ok, :unused}

        _ ->
          {:error, :credit_evidence_unavailable}
      end
    end

    defp ordinary_state(%{ordinary_state: :consumed}, false, _), do: {:ok, :consumed}
    defp ordinary_state(_, false, %{}), do: {:ok, :consumed}
    defp ordinary_state(_, false, nil), do: {:ok, :none}

    @doc false
    # Read-only minimum immutable evidence from the actual native Entitlements
    # owner under the caller's recipient serialization; no historical source
    # right is relocked in reverse Purchase/Privacy order.
    def latest_native_assessment_consumption(recipient_id) do
      if Ash.DataLayer.in_transaction?(PlanRight) do
        query =
          PlanRight
          |> Ash.Query.filter(
            recipient_id == ^recipient_id and component == :assessment and
              not is_nil(consumed_delivery_id)
          )
          |> Ash.Query.sort(consumed_at: :desc, id: :desc)
          |> Ash.Query.limit(1)

        case Ash.read_one(query, authorize?: false) do
          {:ok, right} -> {:ok, native_consumption(right)}
          _ -> {:error, :credit_evidence_unavailable}
        end
      else
        {:error, :credit_evidence_unavailable}
      end
    end

    defp native_consumption(nil), do: nil

    defp native_consumption(right),
      do: %{
        right_id: right.id,
        delivery_id: right.consumed_delivery_id,
        consumed_at: right.consumed_at,
        claim_id: right.claim_id,
        purchase_id: right.purchase_id,
        recipient_id: right.recipient_id
      }
  else
    def ordinary_assessment_credit(_), do: {:error, :credit_evidence_unavailable}
  end

  @doc """
  Reconcile the exact existing Plan right against the current qualified TEST
  dispute, Privacy and Identity facts. An acknowledgement must use the
  version returned by this commit. Restoration never creates a right.
  """
  @spec apply_fixture_dispute(Ecto.UUID.t()) ::
          {:ok, pos_integer()} | {:error, :grant_unavailable}
  if Mix.env() == :test do
    def apply_fixture_dispute(id), do: NewYou.Entitlements.SyntheticRights.apply_dispute(id)
  else
    def apply_fixture_dispute(_), do: {:error, :grant_unavailable}
  end

  @doc false
  @spec apply_paystack_dispute(Ecto.UUID.t()) ::
          {:ok, pos_integer()} | {:error, :grant_unavailable}
  if Mix.env() == :test do
    def apply_paystack_dispute(id),
      do: NewYou.Entitlements.SyntheticRights.apply_paystack_dispute(id)
  else
    if Mix.env() == :dev do
      def apply_paystack_dispute(id), do: apply_dev_paystack_dispute(id)
    else
      def apply_paystack_dispute(_), do: {:error, :grant_unavailable}
    end
  end

  if Mix.env() == :dev do
    defp apply_dev_paystack_dispute(id) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(PlanRight, fn -> apply_locked_dev_paystack_dispute(id) end)
        end)

      case result do
        {:ok, version} when is_integer(version) -> {:ok, version}
        _ -> {:error, :grant_unavailable}
      end
    end

    defp apply_locked_dev_paystack_dispute(id) do
      with {:ok, scope, effect, version} <-
             NewYou.Commerce.PaystackDisputeCase.locked_effect(id),
           :ok <- apply_dev_paystack_effect(scope.payment_id, effect) do
        version
      end
    end

    defp apply_dev_paystack_effect(payment_id, effect)
         when effect in [:end, :suspend, :restore] do
      PlanRight
      |> Ash.Query.filter(
        payment_id == ^payment_id and state in [:held_unconsumed, :suspended, :consumed]
      )
      |> Ash.read!(authorize?: false)
      |> Enum.reduce_while(:ok, fn right, :ok ->
        case apply_dev_paystack_right(right, effect) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    defp apply_dev_paystack_effect(_payment_id, :withhold), do: {:error, :grant_unavailable}

    defp apply_dev_paystack_right(%PlanRight{state: state} = right, :suspend)
         when state in [:held_unconsumed, :consumed],
         do: update_paystack_right(right, :suspend_paystack_dispute)

    defp apply_dev_paystack_right(%PlanRight{state: :suspended} = right, :restore) do
      restore_dev_paystack_right(right)
    end

    defp apply_dev_paystack_right(%PlanRight{state: :held_unconsumed} = right, :restore) do
      restore_dev_paystack_right(right)
    end

    defp apply_dev_paystack_right(%PlanRight{} = right, :end),
      do: update_paystack_right(right, :end_paystack_dispute)

    defp apply_dev_paystack_right(_right, _effect), do: :ok

    defp restore_paystack_action(%PlanRight{consumed_delivery_id: nil}),
      do: :restore_paystack_dispute

    defp restore_paystack_action(%PlanRight{}), do: :restore_consumed_paystack_dispute

    defp restore_dev_paystack_right(right) do
      with {:ok, effect} <-
             NewYou.Commerce.paystack_dispute_right_effect_locked(
               right.payment_id,
               right.component
             ),
           :ok <- NewYou.Commerce.paystack_dispute_restore_clear_locked?(right.payment_id) do
        apply_dev_restoration(right, effect)
      else
        _ -> {:error, :grant_unavailable}
      end
    end

    defp apply_dev_restoration(right, :end),
      do: update_paystack_right(right, :end_paystack_dispute)

    defp apply_dev_restoration(_right, effect) when effect in [:suspend, :withhold], do: :ok

    defp apply_dev_restoration(%PlanRight{state: :suspended} = right, effect)
         when effect in [:available, :restore] do
      with {:ok, :allowed} <- Identity.locked_plan_recipient(right.recipient_id),
           do: update_paystack_right(right, restore_paystack_action(right))
    end

    defp apply_dev_restoration(_right, effect) when effect in [:available, :restore], do: :ok

    defp update_paystack_right(right, action) do
      case Ash.update(right, %{}, action: action, authorize?: false) do
        {:ok, _} -> :ok
        _ -> {:error, :grant_unavailable}
      end
    end
  else
    :ok
  end

  @doc """
  Apply or replay one Plan right for the given Commerce consequence. The
  executor cannot supply the recipient, component or paid purchase. Those
  fields come from the committed source. An Identity block, or missing TEST
  Privacy authority, leaves delivery open for retry. A committed TEST
  correction or suppression may withhold the grant. Call outside any existing
  transaction.
  """
  @spec grant_paid_plan(String.t()) ::
          {:ok, PlanRight.t() | :withheld} | {:error, :grant_unavailable}
  def grant_paid_plan(consequence_id) do
    if Ash.DataLayer.in_transaction?(PlanRight),
      do: {:error, :grant_unavailable},
      else: grant_current_plan(consequence_id)
  end

  @doc false
  @spec apply_hosted_fixture_components(Ecto.UUID.t()) ::
          {:ok, Ecto.UUID.t()} | {:error, :grant_unavailable}
  if Mix.env() == :test do
    def apply_hosted_fixture_components(id),
      do: NewYou.Entitlements.SyntheticRights.apply_hosted_components(id)
  else
    def apply_hosted_fixture_components(_), do: {:error, :grant_unavailable}
  end

  @doc """
  Apply the exact component ending authorized by a committed TEST refund.
  Entitlements resolves the source through Commerce under current Privacy
  authority. Replays cannot create a right or end a different component.
  """
  @spec apply_fixture_refund(Ecto.UUID.t()) :: :ok | {:error, :grant_unavailable}
  if Mix.env() == :test do
    def apply_fixture_refund(id), do: NewYou.Entitlements.SyntheticRights.apply_hosted_refund(id)
  else
    def apply_fixture_refund(_), do: {:error, :grant_unavailable}
  end

  if Mix.env() == :test do
    @doc """
    Resolve a single visible TEST Plan source for unbound declaration entry.
    Inspect at most a pair (one may be contested). A third held right means
    the evidence is incomplete, so no member of the prefix can be chosen.
    The caller must still check exercise authority under the purchase lock.
    """
    @spec declaration_purchase(map()) :: {:ok, Ecto.UUID.t()} | {:error, :rights_unavailable}
    def declaration_purchase(credentials), do: unique_visible_plan_purchase(credentials)

    @doc """
    Resolve exactly one visible original TEST Plan candidate for the private
    synthetic Health fixture screen. The Health owner must independently
    recheck current exercisability and its own Privacy purpose on every effect.
    No real Health permission or component consumption is implied.
    """
    @spec health_fixture_purchase(map()) :: {:ok, Ecto.UUID.t()} | {:error, :rights_unavailable}
    def health_fixture_purchase(credentials), do: unique_visible_plan_purchase(credentials)

    defp unique_visible_plan_purchase(credentials) do
      case Ash.transact(PlanRight, fn -> recipient_rights(credentials, 3) end) do
        {:ok, [%PlanRight{purchase_id: id}]} -> {:ok, id}
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc """
    Locate exactly one held TEST Assessment purchase for the current recipient.
    This selection does not grant exercise authority: the attempt owner must
    still verify the exact original component under its source lock.
    """
    @spec assessment_purchase(map()) :: {:ok, Ecto.UUID.t()} | {:error, :rights_unavailable}
    def assessment_purchase(credentials) do
      with {:ok, %{account_id: id}} <- Identity.authorize_canonical_session(credentials),
           {:ok, true} <- scope_visible?(id),
           {:ok, [%{purchase_id: purchase}]} <-
             PlanRight
             |> Ash.Query.filter(
               recipient_id == ^id and component == :assessment and state == :held_unconsumed
             )
             |> Ash.Query.select([:purchase_id])
             |> Ash.Query.limit(2)
             |> Ash.read(authorize?: false) do
        {:ok, purchase}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc "Return the exercisable Plan recipient under the caller’s TEST transaction."
    @spec locked_declaration_recipient(Ecto.UUID.t()) ::
            {:ok, Ecto.UUID.t()} | {:error, :rights_unavailable}
    def locked_declaration_recipient(id) do
      with {:ok, {recipient, _}} <- locked_declaration_source(id), do: {:ok, recipient}
    end

    @doc "Lock the original reconciled TEST Assessment component and reject outstanding corrections."
    @spec locked_attempt_source(Ecto.UUID.t()) ::
            {:ok, PlanRight.t()} | {:error, :rights_unavailable | :obsolete}
    def locked_attempt_source(id) do
      with {:ok, %{state: :held_unconsumed, payment_id: payment} = right, effect}
           when effect in [:available, :restore] <- locked_component(id, nil),
           {:ok, %{status: status}} when status in [:none, :processed] <-
             NewYou.Commerce.FixtureRefunds.assessment_exercise_correction(payment),
           {:ok, true} <- NewYou.Commerce.FixtureDisputes.refund_clear?(payment) do
        {:ok, right}
      else
        {:error, :obsolete} -> {:error, :obsolete}
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc "Protect an outstanding TEST claim without granting exercise during a restriction."
    @spec locked_attempt_claim(Ecto.UUID.t(), {Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()}) ::
            {:ok, :outstanding} | {:error, :rights_unavailable | :obsolete}
    def locked_attempt_claim(id, {_, _, cycle} = expected) when not is_nil(cycle) do
      with {:ok, _, _} <- locked_component(id, expected), do: {:ok, :outstanding}
    end

    @doc """
    Custody only for the exact original unconsumed held claim during a
    positively qualified local staff owed Assessment restriction. The actual
    owed fixture retains held state; bare suspension or another cause is not
    admitted and no exercisable authority is returned.
    """
    @spec locked_external_owed_claim(
            Ecto.UUID.t(),
            {Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()},
            Ecto.UUID.t()
          ) ::
            {:ok, PlanRight.t(), map()} | {:error, :rights_unavailable}
    def locked_external_owed_claim(id, {recipient, credit, cycle, payment}, refund_id)
        when is_binary(cycle) do
      with {:ok,
            %PlanRight{
              state: :held_unconsumed,
              payment_id: ^payment,
              consumed_delivery_id: nil,
              consumed_at: nil
            } = right, :available} <-
             locked_component(id, {recipient, credit, cycle}),
           {:ok, restriction} <-
             NewYou.Commerce.FixtureRefunds.owed_assessment_restriction_locked(
               id,
               payment,
               refund_id
             ) do
        {:ok, right, restriction}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    def locked_external_owed_claim(_, _, _), do: {:error, :rights_unavailable}

    @doc "Custody only for the exact original suspended unconsumed claim under a positively acknowledged initial TEST dispute."
    @spec locked_external_disputed_claim(
            Ecto.UUID.t(),
            {Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()},
            Ecto.UUID.t(),
            Ecto.UUID.t()
          ) ::
            {:ok, PlanRight.t(), map()} | {:error, :rights_unavailable}
    def locked_external_disputed_claim(
          id,
          {recipient, credit, cycle, payment},
          case_id,
          receipt_id
        )
        when is_binary(cycle) do
      with {:ok,
            %PlanRight{
              state: :suspended,
              payment_id: ^payment,
              consumed_delivery_id: nil,
              consumed_at: nil
            } = right, :suspend} <-
             locked_component(id, {recipient, credit, cycle}, [:suspended]),
           {:ok, restriction} <-
             NewYou.Commerce.FixtureDisputeCustody.acknowledged_assessment_locked(
               id,
               payment,
               case_id,
               receipt_id
             ) do
        {:ok, right, restriction}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    def locked_external_disputed_claim(_, _, _, _), do: {:error, :rights_unavailable}

    @doc """
    Resolve only the positively qualified terminal local TEST Assessment
    settlement for the exact original reconciled, unconsumed claim. This
    deliberately does not treat the generic obsolete result as evidence.
    """
    @spec locked_external_terminal_claim(
            Ecto.UUID.t(),
            {Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()},
            Ecto.UUID.t(),
            Ecto.UUID.t()
          ) ::
            {:ok, PlanRight.t(), map()} | {:error, :rights_unavailable}
    def locked_external_terminal_claim(id, expected, refund_id, receipt_id) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %{recipient_id: recipient} = purchase} <-
             NewYou.Commerce.FixtureCorrectionSource.lock_purchase(id),
           {:ok, %{product: product, components: %{assessment: _}}}
           when product in [:assessment, :bundle] <-
             NewYou.Commerce.OfferAdmission.accepted_terms(purchase),
           {:ok, %{state: :reconciled, recipient_id: ^recipient, resolution_id: credit}} <-
             Ash.get(NewYou.Commerce.AssessmentAdmission, id, authorize?: false),
           {:ok,
            %PlanRight{
              component: :assessment,
              recipient_id: ^recipient,
              purchase_id: ^id,
              payment_id: payment,
              claim_id: claim,
              state: :ended,
              consumed_delivery_id: nil,
              consumed_at: nil
            } = right} <-
             PlanRight
             |> Ash.Query.filter(id == ^credit)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- is_binary(claim) and expected == {recipient, credit, claim, payment},
           {:ok, nil} <- NewYou.Commerce.SyntheticCorrections.assessment_end_for_locked_source(id) do
        qualified_terminal_claim(right, refund_id, receipt_id)
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    defp qualified_terminal_claim(right, refund_id, receipt_id) do
      case NewYou.Commerce.FixtureRefunds.terminal_assessment_receipt_locked(
             right.purchase_id,
             right.payment_id,
             refund_id,
             receipt_id
           ) do
        {:ok, terminal} ->
          {:ok, right, terminal}

        _ ->
          # TEST-only proof checkpoint: the exact original Purchase and ended
          # claim are already locked, but the actual Commerce qualification
          # denied. Hold only the observer before the owner's final rollback.
          :telemetry.execute(
            [:new_you, :entitlements, :external_terminal, :checkpoint],
            %{count: 1},
            %{stage: :denied_before_rollback}
          )

          {:error, :rights_unavailable}
      end
    end

    @doc false
    def locked_delivery_source(id, {_, _, cycle} = expected) when not is_nil(cycle) do
      with {:ok, %PlanRight{payment_id: payment} = right, effect}
           when effect in [:available, :restore] <-
             locked_component(id, expected, [:held_unconsumed, :consumed]),
           {:ok, %{status: status}} when status in [:none, :processed] <-
             NewYou.Commerce.FixtureRefunds.assessment_exercise_correction(payment),
           {:ok, true} <- NewYou.Commerce.FixtureDisputes.refund_clear?(payment) do
        {:ok, right}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    def locked_delivery_source(_, _), do: {:error, :rights_unavailable}

    @doc "Consume only the original held claim after the exact Temperament qualifying availability and history fact."
    def consume_assessment_locked(right, delivery_id) do
      expected = {right.recipient_id, right.id, right.claim_id}

      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %PlanRight{state: :held_unconsumed, consumed_delivery_id: nil} = current} <-
             locked_delivery_source(right.purchase_id, expected),
           {:ok, %{successful_at: at}} <-
             NewYou.Temperament.delivery_fact_locked(delivery_id, current),
           {:ok, consumed} <-
             Ash.update(
               current,
               %{consumed_delivery_id: delivery_id, consumed_at: at, cycle: current.claim_id},
               action: :consume_assessment,
               authorize?: false
             ) do
        {:ok, consumed}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    defp locked_component(id, expected, allowed_states \\ [:held_unconsumed, :suspended]) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %{recipient_id: recipient} = purchase} <-
             NewYou.Commerce.FixtureCorrectionSource.lock_purchase(id),
           {:ok, %{product: product, components: %{assessment: _}}}
           when product in [:assessment, :bundle] <-
             NewYou.Commerce.OfferAdmission.accepted_terms(purchase),
           {:ok, %{state: :reconciled, recipient_id: ^recipient, resolution_id: credit}} <-
             Ash.get(NewYou.Commerce.AssessmentAdmission, id, authorize?: false),
           {:ok,
            %PlanRight{
              component: :assessment,
              recipient_id: ^recipient,
              purchase_id: ^id,
              payment_id: payment
            } = right} <-
             PlanRight
             |> Ash.Query.filter(id == ^credit)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- is_nil(expected) or expected == {recipient, credit, right.claim_id},
           :ok <- component_use_state(right, allowed_states),
           {:ok, nil} <- NewYou.Commerce.SyntheticCorrections.assessment_end_for_locked_source(id),
           {:ok, nil} <-
             NewYou.Commerce.FixtureRefunds.processed_component_refund(right, :assessment),
           {:ok, effect} when effect in [:available, :restore, :suspend, :withhold] <-
             NewYou.Commerce.paystack_dispute_right_effect_locked(payment, :assessment) do
        {:ok, right, effect}
      else
        :ended -> {:error, :obsolete}
        {:ok, :end} -> {:error, :obsolete}
        {:ok, %NewYou.Commerce.SyntheticCorrection{}} -> {:error, :obsolete}
        {:ok, %NewYou.Commerce.FixtureRefund{}} -> {:error, :obsolete}
        _ -> {:error, :rights_unavailable}
      end
    end

    defp component_use_state(%{state: :ended}, _), do: :ended

    defp component_use_state(right, allowed) do
      if right.state in allowed and (is_nil(right.consumed_delivery_id) or :consumed in allowed),
        do: :ok,
        else: :unavailable
    end

    @doc "Claim the exact locked TEST credit once. No answers or participant data cross this boundary."
    @spec claim_assessment(PlanRight.t(), Ecto.UUID.t()) :: :ok | {:error, :rights_unavailable}
    def claim_assessment(right, cycle) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, _} <- Ash.update(right, %{claim_id: cycle}, action: :claim, authorize?: false) do
        :ok
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc "Release only the matching original cycle. A correction always retains its commercial state."
    @spec release_assessment(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, :rights_unavailable}
    def release_assessment(id, cycle) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %PlanRight{component: :assessment, claim_id: ^cycle} = right} <-
             Ash.get(PlanRight, id, lock: :for_update, authorize?: false) do
        release_cycle(right, cycle)
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    defp release_cycle(%{consumed_delivery_id: delivery}, _) when not is_nil(delivery),
      do: {:error, :rights_unavailable}

    defp release_cycle(%{state: :ended}, _), do: :ok

    defp release_cycle(right, cycle) do
      with {:ok, _} <- Ash.update(right, %{cycle: cycle}, action: :release, authorize?: false),
           do: :ok
    end

    @doc """
    Lock a delivered TEST fixture purchase before Identity and Privacy, in grant order.
    Return its recipient and original offer only when the exact Plan component can be exercised.
    Visibility alone is insufficient. Withheld or ended rights deny use.
    """
    @spec locked_declaration_source(Ecto.UUID.t()) ::
            {:ok, {Ecto.UUID.t(), :plan | :bundle}} | {:error, :rights_unavailable}
    def locked_declaration_source(id) do
      with {:ok, right, product} <- locked_exercisable_fixture_plan(id),
           do: {:ok, {right.recipient_id, product}}
    end

    @doc """
    Lock the exact exercisable original TEST Plan source for the Health owner.
    This supplies only current commercial provenance, not Health consent,
    Safety admission, permission to disclose or authority to consume a right.
    """
    @spec locked_health_storage_source(Ecto.UUID.t()) ::
            {:ok,
             %{
               recipient_id: Ecto.UUID.t(),
               purchase_id: Ecto.UUID.t(),
               right_id: Ecto.UUID.t(),
               payment_id: Ecto.UUID.t()
             }}
            | {:error, :rights_unavailable}
    def locked_health_storage_source(id) do
      with {:ok, right, _product} <- locked_exercisable_fixture_plan(id) do
        {:ok,
         %{
           recipient_id: right.recipient_id,
           purchase_id: right.purchase_id,
           right_id: right.id,
           payment_id: right.payment_id
         }}
      end
    end

    defp locked_exercisable_fixture_plan(id) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, %{recipient_id: recipient} = purchase} <-
             NewYou.Commerce.FixtureCorrectionSource.lock_purchase(id),
           {:ok, %{product: product, components: %{plan: _}}} when product in [:plan, :bundle] <-
             NewYou.Commerce.OfferAdmission.accepted_terms(purchase),
           {:ok, %{payment_id: payment, outstanding?: false}} <-
             NewYou.Commerce.fixture_recipient_grant_source(id),
           {:ok, %PlanRight{} = right} <-
             PlanRight
             |> Ash.Query.filter(
               purchase_id == ^id and recipient_id == ^recipient and
                 payment_id == ^payment and component == :plan and state == :held_unconsumed
             )
             |> Ash.Query.lock("FOR SHARE")
             |> Ash.read_one(authorize?: false),
           {:ok, false} <- NewYou.Commerce.FixtureRefunds.plan_ended?(right),
           {:ok, effect} when effect in [:available, :restore] <- visible_plan_effect(payment) do
        {:ok, right, product}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    defp grant_current_plan(consequence_id),
      do: NewYou.Entitlements.SyntheticRights.grant_p1(consequence_id)

    defp scope_visible?(recipient_id) do
      case NewYou.Privacy.SyntheticSuppression.current_status(recipient_id) do
        {:ok, status} -> {:ok, status == :allowed}
        {:error, _} = error -> error
      end
    end

    defp visible_plan_rights(rights) do
      Enum.reduce_while(rights, [], fn right, visible ->
        case visible_plan_effect(right.payment_id) do
          {:ok, effect} when effect in [:available, :withhold, :restore] ->
            {:cont, [right | visible]}

          {:ok, _} ->
            {:cont, visible}

          {:error, _} = error ->
            {:halt, error}
        end
      end)
      |> case do
        visible when is_list(visible) -> Enum.reverse(visible)
        error -> error
      end
    end

    defp visible_plan_effect(payment_id) do
      with {:ok, fixture_effect} <-
             NewYou.Commerce.FixtureDisputes.right_effect(payment_id, :plan),
           {:ok, paystack_effect} <-
             NewYou.Commerce.paystack_dispute_visibility_effect(payment_id, :plan) do
        {:ok, combine_right_effects(fixture_effect, paystack_effect)}
      end
    end

    defp combine_right_effects(:end, _), do: :end
    defp combine_right_effects(_, :end), do: :end
    defp combine_right_effects(:suspend, _), do: :suspend
    defp combine_right_effects(_, :suspend), do: :suspend
    defp combine_right_effects(_, :withhold), do: :withhold
    defp combine_right_effects(:restore, _), do: :restore
    defp combine_right_effects(_, :restore), do: :restore
    defp combine_right_effects(_, _), do: :available
  else
    defp grant_current_plan(consequence_id) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(PlanRight, fn -> apply_current_plan(consequence_id) end)
        end)

      case result do
        {:ok, %PlanRight{} = right} -> {:ok, right}
        {:ok, :withheld} -> {:ok, :withheld}
        _ -> {:error, :grant_unavailable}
      end
    end

    defp apply_current_plan(consequence_id) do
      with {:ok, %{recipient_id: recipient_id, payment_id: payment_id} = source} <-
             NewYou.Commerce.paid_plan_source(consequence_id),
           {:ok, effect} <-
             NewYou.Commerce.paystack_dispute_right_effect_locked(payment_id, :plan) do
        apply_current_plan_effect(effect, source, recipient_id, payment_id)
      else
        _ -> {:error, :grant_unavailable}
      end
    end

    defp apply_current_plan_effect(:end, _source, _recipient_id, _payment_id), do: :withheld

    defp apply_current_plan_effect(effect, source, recipient_id, payment_id)
         when effect in [:available, :restore] do
      with {:ok, :allowed} <- Identity.locked_plan_recipient(recipient_id),
           {:ok, %PlanRight{recipient_id: ^recipient_id, payment_id: ^payment_id} = right} <-
             Ash.create(PlanRight, source, action: :grant, authorize?: false) do
        right
      else
        _ -> {:error, :grant_unavailable}
      end
    end

    defp apply_current_plan_effect(_, _, _, _), do: {:error, :grant_unavailable}

    defp scope_visible?(_), do: {:ok, true}

    defp visible_plan_rights(rights) do
      Enum.reduce_while(rights, [], fn right, visible ->
        case NewYou.Commerce.paystack_dispute_visibility_effect(right.payment_id, :plan) do
          {:ok, effect} when effect in [:available, :withhold, :restore] ->
            {:cont, [right | visible]}

          {:ok, _} ->
            {:cont, visible}

          {:error, _} = error ->
            {:halt, error}
        end
      end)
      |> case do
        visible when is_list(visible) -> Enum.reverse(visible)
        error -> error
      end
    end
  end

  @doc """
  Read the current recipient's component rights for one accepted fixture
  purchase. Only committed owner rights can produce an available credit or a
  held Plan right. The result carries no payment or other account details.
  """
  @spec fixture_purchase_rights(map(), Ecto.UUID.t()) ::
          {:ok, %{optional(:assessment | :plan) => atom()}} | {:error, :rights_unavailable}
  def fixture_purchase_rights(credentials, id) do
    with {:ok, %{rights: rights}} <- fixture_purchase_access(credentials, id), do: {:ok, rights}
  end

  @doc """
  Read source-bound recipient rights and whether the verified original
  purchase still has an open grant obligation. This projection grants no
  permission to read delivered content.
  """
  @spec fixture_purchase_access(map(), Ecto.UUID.t()) ::
          {:ok, %{rights: %{optional(:assessment | :plan) => atom()}, outstanding?: boolean()}}
          | {:error, :rights_unavailable}
  if Mix.env() == :test do
    def fixture_purchase_access(credentials, id) do
      case Ash.transact(PlanRight, fn -> fixture_rights(credentials, id) end) do
        {:ok, states} when is_map(states) -> {:ok, states}
        _ -> {:error, :rights_unavailable}
      end
    end

    defp fixture_rights(credentials, id) do
      with {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, %{recipient_id: ^recipient, terms: %{components: components}}} <-
             NewYou.Commerce.OfferAdmission.snapshot(credentials, id),
           {:ok, projection} <-
             fixture_commercial_right_status_locked(id, recipient, Map.keys(components)) do
        Map.take(projection, [:rights, :outstanding?])
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc "Read effective fixture rights and outstanding status inside the owner transaction."
    @spec fixture_commercial_right_status_locked(Ecto.UUID.t(), Ecto.UUID.t(), [atom()]) ::
            {:ok, %{rights: map(), outstanding?: boolean()}} | {:error, :rights_unavailable}
    def fixture_commercial_right_status_locked(id, recipient, components) do
      case fixture_commercial_right_projection_locked(id, recipient, components) do
        {:ok, projection, _stored_states} -> {:ok, projection}
        _ -> {:error, :rights_unavailable}
      end
    end

    @doc "Read stored and effective fixture rights for the authorized TEST operator projection."
    @spec fixture_commercial_operator_right_status_locked(
            Ecto.UUID.t(),
            Ecto.UUID.t(),
            [atom()]
          ) ::
            {:ok, %{rights: map(), outstanding?: boolean(), stored_rights: map()}}
            | {:error, :rights_unavailable}
    def fixture_commercial_operator_right_status_locked(id, recipient, components) do
      case fixture_commercial_right_projection_locked(id, recipient, components) do
        {:ok, projection, stored_states} ->
          {:ok, Map.put(projection, :stored_rights, stored_states)}

        _ ->
          {:error, :rights_unavailable}
      end
    end

    defp fixture_commercial_right_projection_locked(id, recipient, components) do
      with true <- Ash.DataLayer.in_transaction?(PlanRight),
           {:ok, source} <- NewYou.Commerce.fixture_recipient_grant_source(id),
           {:ok, rights} <-
             PlanRight
             |> Ash.Query.filter(purchase_id == ^id and recipient_id == ^recipient)
             |> Ash.read(authorize?: false),
           states when is_map(states) <-
             Enum.reduce_while(rights, %{}, &accumulate_fixture_right(&1, &2, source)),
           stored_states = Map.new(rights, &{&1.component, &1.state}),
           projection when is_map(projection) <-
             project_fixture_access(id, source, components, states) do
        {:ok, projection, stored_states}
      else
        _ -> {:error, :rights_unavailable}
      end
    end

    defp project_fixture_access(_, nil, _, rights), do: %{rights: rights, outstanding?: false}

    defp project_fixture_access(id, source, components, rights) do
      scope = %{purchase_id: id, payment_id: source.payment_id}
      missing = components -- Map.keys(rights)

      case Enum.reduce_while(missing, rights, &apply_missing_fixture_right(&1, &2, scope)) do
        states when is_map(states) ->
          %{
            rights: states,
            outstanding?: source.outstanding? and components -- Map.keys(states) != []
          }

        error ->
          error
      end
    end

    defp apply_missing_fixture_right(component, states, scope) do
      case NewYou.Commerce.FixtureRefunds.processed_component_refund(scope, component) do
        {:ok, nil} -> {:cont, states}
        {:ok, _} -> {:cont, Map.put(states, component, :ended)}
        error -> {:halt, error}
      end
    end

    defp accumulate_fixture_right(right, states, source) do
      case fixture_right_state(right, fixture_source?(right, source)) do
        {:ok, state} -> {:cont, Map.put(states, right.component, state)}
        error -> {:halt, error}
      end
    end

    # The verified fixture source has a fixture receipt; its database constraint
    # excludes the provider receipt required by Paystack dispute admission.
    defp fixture_source?(%PlanRight{payment_id: id}, %{payment_id: id}), do: true
    defp fixture_source?(_, _), do: false

    defp fixture_right_state(%PlanRight{state: :ended}, _fixture_source?), do: {:ok, :ended}

    defp fixture_right_state(%PlanRight{component: component} = right, fixture_source?) do
      with {:ok, refund} <-
             NewYou.Commerce.FixtureRefunds.processed_component_refund(right, component) do
        if refund, do: {:ok, :ended}, else: fixture_uncorrected_state(right, fixture_source?)
      end
    end

    defp fixture_uncorrected_state(%PlanRight{} = right, true) do
      with {:ok, fixture_effect} <- fixture_effect(right),
           do: fixture_effect_state(fixture_effect, right)
    end

    defp fixture_uncorrected_state(%PlanRight{component: component} = right, false)
         when component in [:plan, :assessment] and
                right.state in [:held_unconsumed, :suspended, :consumed] do
      with {:ok, paystack_effect} <-
             NewYou.Commerce.paystack_dispute_visibility_effect(right.payment_id, component),
           {:ok, fixture_effect} <- fixture_effect(right) do
        fixture_effect_state(combine_right_effects(fixture_effect, paystack_effect), right)
      end
    end

    defp fixture_uncorrected_state(_, _), do: {:error, :rights_unavailable}

    defp fixture_effect_state(:end, _right), do: {:ok, :ended}
    defp fixture_effect_state(:suspend, _right), do: {:ok, :suspended}
    defp fixture_effect_state(_effect, %PlanRight{state: :suspended}), do: {:ok, :suspended}

    defp fixture_effect_state(:withhold, %PlanRight{consumed_delivery_id: delivery})
         when not is_nil(delivery), do: {:ok, :suspended}

    defp fixture_effect_state(effect, %PlanRight{consumed_delivery_id: delivery})
         when not is_nil(delivery) and effect in [:available, :restore], do: {:ok, :consumed}

    defp fixture_effect_state(effect, %PlanRight{component: :assessment, claim_id: cycle})
         when not is_nil(cycle) and effect in [:withhold, :restore, :available],
         do: {:ok, :held_unconsumed}

    defp fixture_effect_state(effect, %PlanRight{component: :assessment, state: :held_unconsumed})
         when effect in [:withhold, :restore, :available], do: {:ok, :available_unused}

    defp fixture_effect_state(:withhold, %PlanRight{component: :plan, state: :held_unconsumed}),
      do: {:ok, :held_unconsumed}

    defp fixture_effect_state(:restore, %PlanRight{component: :plan, state: :held_unconsumed}),
      do: {:ok, :restored}

    defp fixture_effect_state(:available, right), do: {:ok, right.state}

    defp fixture_effect(%PlanRight{component: :plan} = right),
      do: NewYou.Commerce.FixtureDisputes.right_effect(right.payment_id, :plan)

    defp fixture_effect(%PlanRight{}), do: {:ok, :available}
  else
    def fixture_purchase_access(_, _), do: {:error, :rights_unavailable}
  end

  @doc """
  List held Plan rights for the canonical Account on the current session.
  A held right supplies no permission to read delivered Plan content.
  """
  @spec plan_rights(map()) :: {:ok, [PlanRight.t()]} | {:error, :rights_unavailable}
  def plan_rights(credentials) do
    case Ash.transact(PlanRight, fn -> recipient_rights(credentials) end) do
      {:ok, rights} when is_list(rights) -> {:ok, rights}
      _ -> {:error, :rights_unavailable}
    end
  end

  defp recipient_rights(credentials, limit \\ nil) do
    with {:ok, %{account_id: recipient_id}} <-
           Identity.authorize_canonical_session(credentials),
         {:ok, true} <- scope_visible?(recipient_id),
         {:ok, rights} <-
           PlanRight
           |> Ash.Query.filter(
             recipient_id == ^recipient_id and component == :plan and state == :held_unconsumed
           )
           |> Ash.Query.limit(limit)
           |> Ash.read(authorize?: false) do
      if limit && length(rights) == limit,
        do: {:error, :rights_unavailable},
        else: visible_plan_rights(rights)
    else
      {:ok, false} -> []
      {:error, _} = error -> error
    end
  end

  @doc """
  Review an Identity reconciliation pair for an empty Entitlements scope.
  A recorded right or Assessment credit observation requires separately
  governed reconciliation.
  """
  @spec review_identity_reconciliation(String.t(), String.t()) ::
          {:ok, map()} | {:error, :entitlements_scope_unavailable}
  def review_identity_reconciliation(candidate_id, canonical_id)
      when candidate_id != canonical_id do
    recipients = [candidate_id, canonical_id]
    rights = Ash.Query.filter(PlanRight, recipient_id in ^recipients)
    evidence = Ash.Query.filter(AssessmentCreditEvidence, recipient_id in ^recipients)

    with {:ok, false} <- Ash.exists(rights, authorize?: false),
         {:ok, false} <- Ash.exists(evidence, authorize?: false) do
      {:ok,
       %{
         "candidate_id" => candidate_id,
         "canonical_id" => canonical_id,
         "policy" => "empty_entitlements_scope",
         "commands" => []
       }}
    else
      _ ->
        {:error, :entitlements_scope_unavailable}
    end
  end

  def review_identity_reconciliation(_, _), do: {:error, :entitlements_scope_unavailable}
end
