defmodule NewYou.Commerce do
  @moduledoc """
  Commerce owns accepted purchases, payment application, and the
  obligation to hand the resulting source to Entitlements. Qualified TEST
  collections may also establish a source-bound excess claim.
  """
  use Ash.Domain, otp_app: :new_you

  alias NewYou.Commerce.{OfferAdmission, PaymentConsequence, Purchase, VerifiedPayment}

  alias NewYou.Entitlements

  require Ash.Query

  resources do
    resource Purchase
    resource NewYou.Commerce.HostedDispatch
    resource NewYou.Commerce.HostedPaymentReceipt
    resource NewYou.Commerce.PaystackVerifyGate
    resource NewYou.Commerce.OfferVersion
    resource NewYou.Commerce.AllocationApproval
    resource NewYou.Commerce.PurchaseQuote
    resource NewYou.Commerce.AssessmentAdmission
    resource VerifiedPayment
    resource NewYou.Commerce.FixtureRefund
    resource NewYou.Commerce.FixtureRefundReceipt
    resource NewYou.Commerce.FixtureCommercialDecision
    resource NewYou.Commerce.FixtureDispute
    resource NewYou.Commerce.FixtureDisputeReceipt
    resource NewYou.Commerce.ReconciliationWindow
    resource NewYou.Commerce.ReconciliationObservation
    resource PaymentConsequence
    resource NewYou.Commerce.SyntheticCollection
    resource NewYou.Commerce.SyntheticCollectionReceipt
    resource NewYou.Commerce.SyntheticExcessClaim
    resource NewYou.Commerce.SyntheticOrder
    resource NewYou.Commerce.SyntheticCorrection
    resource NewYou.Commerce.SyntheticCorrectionReceipt
    resource NewYou.Commerce.PaystackExcessBinding
    resource NewYou.Commerce.PaystackExcessVerifyClaim
    resource NewYou.Commerce.PaystackRefundIntent
    resource NewYou.Commerce.PaystackRefundReceipt
    resource NewYou.Commerce.PaystackRefundUnresolvedObservation
    resource NewYou.Commerce.PaystackDisputeReceipt
    resource NewYou.Commerce.PaystackDisputeException
    resource NewYou.Commerce.PaystackDisputeCase
  end

  @doc "Propose an exact qualifying TEST correction. A proposal creates no refund or right effect."
  @spec propose_fixture_commercial_correction(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          map()
        ) ::
          {:ok, map()} | {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def propose_fixture_commercial_correction(credentials, grant, request),
      do: NewYou.Commerce.FixtureCommercialDecisions.propose(credentials, grant, request)
  else
    def propose_fixture_commercial_correction(_, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc "Approve or reject a TEST proposal as a distinct current checker, or withdraw it as its maker."
  @spec review_fixture_commercial_correction(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          :approve | :reject | :withdraw
        ) ::
          {:ok, map()} | {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def review_fixture_commercial_correction(credentials, grant, id, decision),
      do: NewYou.Commerce.FixtureCommercialDecisions.review(credentials, grant, id, decision)
  else
    def review_fixture_commercial_correction(_, _, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc """
  Reconcile one TEST decision to its current owner outcome, or close it after
  the qualified refund and any required right consequence are complete.
  Neither operation creates a monetary effect or dispatches provider work.
  """
  @spec finish_fixture_commercial_correction(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          :reconcile | :close
        ) :: {:ok, map()} | {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def finish_fixture_commercial_correction(credentials, grant, id, action),
      do: NewYou.Commerce.FixtureCommercialDecisions.finish(credentials, grant, id, action)
  else
    def finish_fixture_commercial_correction(_, _, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc """
  Consume a current independent approval and commit its exact TEST obligation.
  Replay or invalid authority yields a neutral conflict. No provider request
  or direct Entitlements mutation occurs through this operation.
  """
  @spec apply_fixture_commercial_correction(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t()
        ) ::
          {:ok, map()} | {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def apply_fixture_commercial_correction(credentials, grant, id),
      do: NewYou.Commerce.FixtureCommercialDecisions.apply_approval(credentials, grant, id)
  else
    def apply_fixture_commercial_correction(_, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc """
  Refuse one TEST operator mutation that the browser view cannot bind to an
  authorised Finance decision. Records bounded denial evidence for the current
  canonical actor and changes no commercial state.
  """
  @spec refuse_fixture_operator_action(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t() | nil,
          Ecto.UUID.t() | nil,
          {atom(), String.t()}
        ) :: {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def refuse_fixture_operator_action(credentials, reference, grant, {intent, view}),
      do:
        NewYou.Commerce.FixtureCommercialDecisions.refuse_operator(
          credentials,
          reference,
          grant,
          intent,
          view
        )
  else
    def refuse_fixture_operator_action(_, _, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc "Read the current payer's qualified local fixture component refunds."
  @spec read_fixture_payer_refund_history(map(), Ecto.UUID.t()) ::
          {:ok, [map()]}
          | {:error,
             :refund_history_unavailable
             | :refund_history_not_disclosed
             | :refund_history_unproven}
  if Mix.env() == :test do
    def read_fixture_payer_refund_history(credentials, id),
      do: NewYou.Commerce.FixtureCommercialCases.read_payer_refunds(credentials, id)
  else
    def read_fixture_payer_refund_history(_, _), do: {:error, :refund_history_unavailable}
  end

  @doc """
  Read one accepted synthetic commercial case through the current actor's view.
  The projection requires case purpose and commits selected disclosure evidence
  before returning. All unavailable cases use the same error.
  """
  @spec read_fixture_commercial_case(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          :payer | :recipient | {:finance | :support, Ecto.UUID.t()}
        ) :: {:ok, map()} | {:error, :commercial_case_unavailable}
  if Mix.env() == :test do
    def read_fixture_commercial_case(credentials, id, view),
      do: NewYou.Commerce.FixtureCommercialCases.read(credentials, id, view)
  else
    def read_fixture_commercial_case(_, _, _), do: {:error, :commercial_case_unavailable}
  end

  @doc """
  Read one Finance or Support operator case. Provider-backed admission is
  limited to an exact qualified Paystack TEST receipt and standalone Plan.
  Denials use the same error and Audit evidence as
  `read_fixture_commercial_case/3`. `listing` may carry a
  `:before` decision cursor for older open decisions and a `:focus` decision
  to keep listed; both are confined to the case.
  """
  @spec read_fixture_operator_case(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          {:finance | :support, Ecto.UUID.t()}
        ) :: {:ok, map()} | {:error, :commercial_case_unavailable}
  @spec read_fixture_operator_case(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          {:finance | :support, Ecto.UUID.t()},
          %{optional(:before) => Ecto.UUID.t() | nil, optional(:focus) => Ecto.UUID.t() | nil}
        ) :: {:ok, map()} | {:error, :commercial_case_unavailable}
  if Mix.env() == :test do
    def read_fixture_operator_case(credentials, id, view, listing \\ %{}),
      do: NewYou.Commerce.FixtureCommercialCases.read_operator(credentials, id, view, listing)
  else
    def read_fixture_operator_case(_, _, _, _ \\ %{}), do: {:error, :commercial_case_unavailable}
  end

  @doc "Run a TEST browser correction after Commerce checks the current case source under its Purchase lock."
  @spec fixture_operator_commercial_case_action(
          NewYou.Identity.session_credentials(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          :propose | :approve | :reject | :withdraw | :apply | :reconcile | :close,
          map()
        ) :: {:ok, map()} | {:error, :commercial_correction_unavailable}
  if Mix.env() == :test do
    def fixture_operator_commercial_case_action(credentials, grant, case_id, action, request),
      do:
        NewYou.Commerce.FixtureCommercialDecisions.operator_action(
          credentials,
          grant,
          case_id,
          action,
          request
        )
  else
    def fixture_operator_commercial_case_action(_, _, _, _, _),
      do: {:error, :commercial_correction_unavailable}
  end

  @doc """
  Qualify a committed TEST dispute receipt against the accepted collection.
  Repeated processing preserves the receipt and its single classification.
  """
  @spec apply_fixture_dispute_receipt(Ecto.UUID.t()) :: :ok | {:error, :dispute_unavailable}
  if Mix.env() == :test do
    def apply_fixture_dispute_receipt(id), do: NewYou.Commerce.FixtureDisputes.apply_receipt(id)
  else
    def apply_fixture_dispute_receipt(_), do: {:error, :dispute_unavailable}
  end

  @doc """
  Receive an independently signed synthetic settlement for one exact
  provider-disabled obligation. The receipt still requires Commerce
  qualification and cannot dispatch provider I/O.
  """
  @spec receive_fixture_commercial_settlement(term()) ::
          {:ok, Ecto.UUID.t()} | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def receive_fixture_commercial_settlement(proof),
      do: NewYou.Commerce.FixtureRefunds.receive_commercial_settlement(proof)
  else
    def receive_fixture_commercial_settlement(_), do: {:error, :refund_unavailable}
  end

  @doc """
  Retry the current qualified TEST dispute consequence for an exact case.
  Commerce acknowledges only the version committed by Entitlements.
  """
  @spec deliver_fixture_dispute(Ecto.UUID.t()) :: :ok | {:error, :dispute_unavailable}
  if Mix.env() == :test do
    def deliver_fixture_dispute(id), do: NewYou.Commerce.FixtureDisputes.deliver(id)
  else
    def deliver_fixture_dispute(_), do: {:error, :dispute_unavailable}
  end

  @doc false
  @spec deliver_paystack_dispute(Ecto.UUID.t()) :: :ok | {:error, :dispute_unavailable}
  if Mix.env() in [:dev, :test] do
    def deliver_paystack_dispute(id),
      do: NewYou.Commerce.PaystackDisputeReconciliation.deliver(id)
  else
    def deliver_paystack_dispute(_), do: {:error, :dispute_unavailable}
  end

  @doc false
  @spec paystack_dispute_right_effect_locked(Ecto.UUID.t(), :plan | :assessment) ::
          {:ok, :available | :withhold | :restore | :suspend | :end}
          | {:error, :dispute_unavailable}
  if Mix.env() in [:dev, :test] do
    def paystack_dispute_right_effect_locked(payment_id, component),
      do: paystack_dispute_effect_with_privacy(payment_id, component)

    def paystack_dispute_refresh_effect_locked(payment_id),
      do: NewYou.Commerce.PaystackDisputeCase.refresh_effect_locked(payment_id)
  else
    # Dispute observation and reconciliation are TEST/DEV-only in this
    # integration. Production keeps the pre-dispute paid grant behavior.
    def paystack_dispute_right_effect_locked(_, _), do: {:ok, :available}
    def paystack_dispute_refresh_effect_locked(_), do: {:error, :dispute_unavailable}
  end

  @doc false
  @spec paystack_dispute_visibility_effect(Ecto.UUID.t(), :plan | :assessment) ::
          {:ok, :available | :withhold | :restore | :suspend | :end}
          | {:error, :dispute_unavailable}
  if Mix.env() in [:dev, :test] do
    def paystack_dispute_visibility_effect(payment_id, component) do
      case NewYou.Commerce.PaystackDisputeFence.component_visibility_effect(payment_id, component) do
        {:ok, :available} ->
          {:ok, :available}

        {:ok, effect} when effect in [:withhold, :restore] ->
          with {:ok, restored?} <-
                 NewYou.Commerce.PaystackDisputeCase.restored_lineage?(payment_id),
               :ok <- paystack_projection_privacy_if_restored(payment_id, restored?) do
            {:ok, effect}
          else
            _ -> {:error, :dispute_unavailable}
          end

        result ->
          result
      end
    end

    defp paystack_projection_privacy_if_restored(_payment_id, false), do: :ok

    defp paystack_projection_privacy_if_restored(payment_id, true) do
      with {:ok, %VerifiedPayment{purchase_id: id}} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, %Purchase{} = purchase} <- Ash.get(Purchase, id, authorize?: false),
           :ok <- paystack_projection_privacy(purchase) do
        :ok
      else
        _ -> {:error, :dispute_unavailable}
      end
    end

    if Mix.env() == :dev do
      defp paystack_projection_privacy(purchase),
        do: OfferAdmission.current_reconciliation_projection_privacy(purchase)
    else
      defp paystack_projection_privacy(purchase) do
        [purchase.payer_id, purchase.recipient_id]
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.reduce_while(:ok, fn id, :ok ->
          case NewYou.Privacy.SyntheticSuppression.current_status(id) do
            {:ok, :allowed} -> {:cont, :ok}
            _ -> {:halt, {:error, :dispute_unavailable}}
          end
        end)
      end
    end
  else
    def paystack_dispute_visibility_effect(_, _), do: {:ok, :available}
  end

  @doc false
  @spec paystack_dispute_restore_clear_locked?(Ecto.UUID.t()) ::
          :ok | {:error, :dispute_unavailable}
  def paystack_dispute_restore_clear_locked?(payment_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %VerifiedPayment{purchase_id: purchase_id}} <-
           Ash.get(VerifiedPayment, payment_id, authorize?: false),
         {:ok, %Purchase{} = purchase} <-
           Purchase
           |> Ash.Query.filter(id == ^purchase_id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         :ok <- OfferAdmission.current_parties_privacy(purchase),
         :ok <- paystack_dispute_environment_restore_clear(purchase) do
      :ok
    else
      _ -> {:error, :dispute_unavailable}
    end
  end

  if Mix.env() == :dev do
    defp paystack_dispute_environment_restore_clear(purchase),
      do: OfferAdmission.current_reconciliation_privacy(purchase)
  else
    defp paystack_dispute_environment_restore_clear(_purchase), do: :ok
  end

  if Mix.env() == :dev do
    defp paystack_dispute_effect_with_privacy(payment_id, component) do
      case NewYou.Commerce.PaystackDisputeFence.component_right_effect_locked(
             payment_id,
             component
           ) do
        {:ok, :restore} ->
          with :ok <- paystack_dispute_restore_clear_locked?(payment_id), do: {:ok, :restore}

        result ->
          result
      end
    end
  else
    defp paystack_dispute_effect_with_privacy(payment_id, component),
      do:
        NewYou.Commerce.PaystackDisputeFence.component_right_effect_locked(
          payment_id,
          component
        )
  end

  @doc """
  Establish or replay a TEST-only refund obligation for the signed, exact
  hosted payment allocation. The current canonical payer must match the
  immutable purchase. This operation cannot dispatch a refund.
  """
  @spec authorize_fixture_refund(map(), term()) ::
          {:ok, NewYou.Commerce.FixtureRefund.t()} | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def authorize_fixture_refund(credentials, proof),
      do: NewYou.Commerce.FixtureRefunds.authorize(credentials, proof)
  else
    def authorize_fixture_refund(_, _), do: {:error, :refund_unavailable}
  end

  @doc """
  Reserve a previously authorized TEST refund as its current canonical payer.
  Replays return the same intent. Reservation performs no provider request.
  """
  @spec reserve_fixture_refund(map(), Ecto.UUID.t()) ::
          {:ok, NewYou.Commerce.FixtureRefund.t()} | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def reserve_fixture_refund(credentials, id),
      do: NewYou.Commerce.FixtureRefunds.reserve(credentials, id)
  else
    def reserve_fixture_refund(_, _), do: {:error, :refund_unavailable}
  end

  @doc """
  Consume a TEST refund's only dispatch claim. Only the committed winner can
  POST to the checkout fixture's pinned listener. The result remains unresolved
  until qualified evidence arrives, including when the response is lost.
  """
  @spec dispatch_fixture_refund(map(), Ecto.UUID.t()) ::
          {:ok, NewYou.Commerce.FixtureRefund.t()} | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def dispatch_fixture_refund(credentials, id),
      do: NewYou.Commerce.FixtureRefunds.dispatch(credentials, id)
  else
    def dispatch_fixture_refund(_, _), do: {:error, :refund_unavailable}
  end

  @doc """
  Qualify a persisted, authenticated TEST refund receipt. Only exact bound
  evidence can advance the original claim. Replay cannot repeat its effect.
  """
  @spec apply_fixture_refund_receipt(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def apply_fixture_refund_receipt(id),
      do: NewYou.Commerce.FixtureRefunds.apply_receipt(id)
  else
    def apply_fixture_refund_receipt(_), do: {:error, :refund_unavailable}
  end

  @doc """
  Deliver the committed TEST refund consequence to Entitlements and acknowledge
  it after their transaction. The same source can be safely applied after a
  lost acknowledgement.
  """
  @spec deliver_fixture_refund(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
  if Mix.env() == :test do
    def deliver_fixture_refund(id), do: NewYou.Commerce.FixtureRefunds.deliver(id)
  else
    def deliver_fixture_refund(_), do: {:error, :refund_unavailable}
  end

  @doc """
  Accept the fixed synthetic Plan price for the current canonical Account.
  The same operation and payer replay the original purchase and attempt.
  Changed input or an ineligible session returns `{:error, :purchase_unavailable}`.
  """
  @spec accept_plan_purchase(map(), map()) ::
          {:ok, Purchase.t()} | {:error, :purchase_unavailable}
  if Mix.env() == :test do
    @price_version "synthetic-plan-v1"

    def accept_plan_purchase(
          credentials,
          %{operation_id: id, price_version: @price_version} = request
        )
        when map_size(request) == 2 do
      with {:ok, operation_id} <- Ecto.UUID.cast(id),
           {:ok, %Purchase{} = purchase} <-
             Ash.transact(Purchase, fn -> accept_locked(credentials, operation_id) end) do
        {:ok, purchase}
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    def accept_plan_purchase(_, _), do: {:error, :purchase_unavailable}

    defp accept_locked(credentials, operation_id) do
      with {:ok, %{account_id: account_id}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           {:ok, %Purchase{payer_id: ^account_id, quote_id: nil} = purchase} <-
             accept_once(operation_id, account_id) do
        purchase
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp accept_once(operation_id, account_id) do
      Ash.create(
        Purchase,
        %{
          operation_id: operation_id,
          payer_id: account_id,
          recipient_id: account_id,
          price_version: @price_version,
          amount_minor: Application.fetch_env!(:new_you, :p1_synthetic_plan_amount_minor),
          currency: "ZAR"
        },
        action: :accept,
        authorize?: false
      )
    end
  else
    def accept_plan_purchase(_credentials, _request), do: {:error, :purchase_unavailable}
  end

  @doc """
  Review whether the Account pair has Commerce history. P1 only supports an
  empty scope. A recorded purchase or TEST fixture involving either party
  requires a separately supported review.
  """
  @spec review_identity_reconciliation(String.t(), String.t()) ::
          {:ok, map()} | {:error, :commerce_scope_unavailable}
  def review_identity_reconciliation(candidate_id, canonical_id)
      when candidate_id != canonical_id do
    ids = [candidate_id, canonical_id]
    query = Ash.Query.filter(Purchase, payer_id in ^ids or recipient_id in ^ids)

    with {:ok, false} <- Ash.exists(query, authorize?: false),
         {:ok, false} <- synthetic_order_history?(candidate_id, canonical_id) do
      {:ok,
       %{
         "candidate_id" => candidate_id,
         "canonical_id" => canonical_id,
         "policy" => "empty_commerce_scope",
         "commands" => []
       }}
    else
      _ -> {:error, :commerce_scope_unavailable}
    end
  end

  def review_identity_reconciliation(_, _), do: {:error, :commerce_scope_unavailable}

  if Mix.env() == :test do
    defp synthetic_order_history?(candidate_id, canonical_id) do
      ids = [candidate_id, canonical_id]

      NewYou.Commerce.SyntheticOrder
      |> Ash.Query.filter(payer_id in ^ids or recipient_id in ^ids)
      |> Ash.exists(authorize?: false)
    end
  else
    defp synthetic_order_history?(_, _), do: {:ok, false}
  end

  @doc """
  Apply qualified payment evidence to an exact accepted attempt. Commerce
  commits payment and its consequence together. Explicit collection proofs bind
  their receipt to the accepted observation in the same transaction. Exact
  replay returns the committed result. An attempt bound to the local Hosted
  Checkout fixture cannot accept synthetic payment evidence. The verifier is
  compiled only in TEST.
  """
  @spec apply_payment_observation(term()) ::
          {:ok, VerifiedPayment.t()} | {:error, :payment_unavailable}
  if Mix.env() in [:dev, :test] do
    alias NewYou.Commerce.{
      AssessmentAdmissions,
      HostedDispatch,
      HostedPaymentReceipt,
      OfferAdmission
    }

    if Mix.env() == :test do
      def apply_payment_observation(observation) do
        with {:ok, %{status: :succeeded, integration: :synthetic, environment: :test} = fields} <-
               NewYou.Proof.PlanPaymentObservation.verify(observation),
             {:ok, %VerifiedPayment{} = payment} <-
               Ash.transact(Purchase, fn ->
                 apply_qualified(fields)
               end) do
          {:ok, payment}
        else
          _ -> {:error, :payment_unavailable}
        end
      end
    else
      def apply_payment_observation(_), do: {:error, :payment_unavailable}
    end

    @doc """
    Process persisted non-production hosted payment evidence through the Commerce owner. The id
    identifies an authenticated receipt or a server Verify observation. Exact
    replay is safe. Qualification, payment, and its consequence commit together.
    """
    @spec apply_hosted_payment_evidence(Ecto.UUID.t()) :: :ok | {:error, :unavailable}
    def apply_hosted_payment_evidence(id) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(Purchase, fn -> process_fixture_evidence(id) end)
        end)

      case result do
        {:ok, classification} when is_atom(classification) ->
          :telemetry.execute(
            [:new_you, :commerce, hosted_evidence_event(), :classification],
            %{count: 1},
            %{outcome: classification}
          )

          :ok

        _ ->
          {:error, :unavailable}
      end
    end

    @doc false
    def bind_paystack_excess_reference(primary_payment_id) do
      with {:ok, id} <- Ecto.UUID.cast(primary_payment_id),
           {:ok, {:ok, binding}} <- excess_transaction(fn -> bind_excess_reference(id) end) do
        {:ok, binding}
      else
        _ -> {:error, :unavailable}
      end
    end

    defp bind_excess_reference(id) do
      Ash.create(NewYou.Commerce.PaystackExcessBinding, %{primary_payment_id: id},
        action: :bind,
        authorize?: false
      )
    end

    @doc false
    def apply_paystack_excess_evidence(id) do
      case excess_transaction(fn -> NewYou.Commerce.PaystackExcess.qualify_locked(id) end) do
        {:ok, outcome} when is_atom(outcome) -> {:ok, outcome}
        _ -> {:error, :unavailable}
      end
    end

    @doc false
    def reserve_paystack_excess(payment_id) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, payment_id} <- Ecto.UUID.cast(payment_id),
           {:ok, {:ok, intent}} <- excess_transaction(fn -> record_excess_intent(payment_id) end) do
        {:ok, intent}
      else
        _ -> {:error, :refund_unavailable}
      end
    end

    @doc false
    def paystack_excess_reconciliation(payment_id) do
      with {:ok, id} <- Ecto.UUID.cast(payment_id),
           {:ok, result} <-
             excess_transaction(fn ->
               NewYou.Commerce.PaystackExcess.reconciliation_locked(%{
                 allocation: :excess,
                 payment_id: id
               })
             end) do
        result
      else
        _ -> {:error, :unavailable}
      end
    end

    defp record_excess_intent(payment_id) do
      Ash.create(NewYou.Commerce.PaystackRefundIntent, %{payment_id: payment_id},
        action: :record_owned_excess,
        authorize?: false
      )
    end

    defp excess_transaction(fun) do
      NewYou.Repo.without_query_telemetry(fn -> Ash.transact(Purchase, fun) end)
    end

    defp process_fixture_evidence(id) do
      case HostedPaymentReceipt
           |> Ash.Query.filter(id == ^id and integration in ^hosted_evidence_integrations())
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok,
         %HostedPaymentReceipt{state: :pending, requested_reference: "excess-" <> _} = receipt} ->
          NewYou.Commerce.PaystackExcess.qualify_locked(receipt.id)

        {:ok, %HostedPaymentReceipt{state: :pending, reference: "excess-" <> _} = receipt} ->
          NewYou.Commerce.PaystackExcess.qualify_locked(receipt.id)

        {:ok, %HostedPaymentReceipt{state: :pending} = receipt} ->
          with {:ok, state, reason} <- qualify_fixture_receipt(receipt),
               {:ok, _} <-
                 Ash.update(receipt, %{state: state, classification: reason},
                   action: :classify,
                   authorize?: false
                 ) do
            state
          end

        {:ok, %HostedPaymentReceipt{state: state}} ->
          state

        _ ->
          {:error, :unavailable}
      end
    end

    # TEST also qualifies Paystack TEST receipts for a claimed Plan dispatch, so
    # offline proofs can start a Paystack source from Commerce qualification.
    # DEV keeps its own reconciliation authority, snapshot and privacy checks.
    defp hosted_evidence_integrations,
      do: if(Mix.env() == :dev, do: [:voelgoedwinkel], else: [:local_fixture, :voelgoedwinkel])

    defp hosted_evidence_event,
      do: if(Mix.env() == :dev, do: :paystack_test_payment, else: :fixture_payment)

    defp qualify_fixture_receipt(%{outcome: outcome} = receipt)
         when outcome in [:succeeded, :pending, :excess, :failed, :abandoned, :insufficient_funds] do
      with {:ok, attempt} <- find_fixture_attempt(receipt),
           :ok <- authorize_hosted_receipt(attempt),
           {:ok, purchase, product} <- lock_fixture_purchase(attempt, receipt) do
        classify_bound_fixture_receipt(receipt, purchase, attempt, product)
      else
        {:error, :mismatch} -> {:ok, :quarantined, :source_mismatch}
        error -> error
      end
    end

    defp qualify_fixture_receipt(%{outcome: reason})
         when reason in [:not_found, :timeout, :rate_limited, :unavailable, :api_error],
         do: {:ok, :unresolved, reason}

    defp qualify_fixture_receipt(%{outcome: reason}), do: {:ok, :quarantined, reason}

    if Mix.env() == :dev do
      defp authorize_hosted_receipt(%{integration: :voelgoedwinkel}) do
        case NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          {:ok, _} -> :ok
          :error -> {:error, :unavailable}
        end
      end

      defp reconciliation_snapshot(purchase),
        do: OfferAdmission.bound_reconciliation_snapshot(purchase)

      defp reconciliation_privacy(purchase),
        do: OfferAdmission.current_reconciliation_privacy(purchase)
    else
      defp authorize_hosted_receipt(%{integration: :local_fixture}), do: :ok

      defp authorize_hosted_receipt(%{integration: :voelgoedwinkel, environment: :test}),
        do: :ok

      defp reconciliation_snapshot(purchase), do: OfferAdmission.bound_snapshot(purchase)
      defp reconciliation_privacy(purchase), do: OfferAdmission.current_parties_privacy(purchase)
    end

    defp classify_bound_fixture_receipt(%{outcome: outcome}, _purchase, _attempt, _product)
         when outcome in [:pending, :failed, :abandoned, :insufficient_funds],
         do: {:ok, :unresolved, outcome}

    if Mix.env() == :test do
      defp classify_bound_fixture_receipt(
             %{outcome: :excess, source: :webhook, integration: :local_fixture} = receipt,
             purchase,
             _,
             _
           ) do
        with :ok <- OfferAdmission.current_parties_privacy(purchase),
             {:ok, prior} <- fixture_payment_history(purchase, receipt) do
          apply_excess_fixture_payment(prior, purchase, receipt)
        end
      end
    end

    defp classify_bound_fixture_receipt(%{outcome: :excess}, _, _, _),
      do: {:ok, :quarantined, :source_mismatch}

    defp classify_bound_fixture_receipt(receipt, purchase, attempt, product) do
      with :ok <- reconciliation_privacy(purchase),
           {:ok, prior} <- fixture_payment_history(purchase, receipt) do
        apply_fixture_payment(prior, purchase, attempt, receipt, product)
      end
    end

    defp find_fixture_attempt(%{
           source: :verify,
           requested_reference: requested,
           reference: reference
         })
         when requested != reference,
         do: {:error, :mismatch}

    defp find_fixture_attempt(receipt) do
      case HostedDispatch
           |> Ash.Query.filter(
             reference == ^receipt.reference and provider == ^receipt.provider and
               integration == ^receipt.integration and environment == ^receipt.environment and
               channel == :card and not is_nil(claim_id)
           )
           |> Ash.read_one(authorize?: false) do
        {:ok, %HostedDispatch{} = attempt} -> {:ok, attempt}
        {:ok, nil} -> {:error, :mismatch}
        error -> error
      end
    end

    defp lock_fixture_purchase(attempt, receipt) do
      case Purchase
           |> Ash.Query.filter(attempt_id == ^attempt.attempt_id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok, %Purchase{} = purchase} ->
          with true <-
                 purchase.amount_minor == receipt.amount_minor and
                   purchase.currency == receipt.currency,
               %{terms: %{product: product}} = snapshot <- reconciliation_snapshot(purchase),
               true <- receipt_product_allowed?(receipt.integration, product),
               true <- HostedDispatch.source_digest(snapshot) == attempt.source_digest do
            {:ok, purchase, product}
          else
            _ -> {:error, :mismatch}
          end

        {:ok, nil} ->
          {:error, :mismatch}

        error ->
          error
      end
    end

    defp receipt_product_allowed?(:voelgoedwinkel, :plan), do: true

    if Mix.env() == :test do
      defp receipt_product_allowed?(:local_fixture, product),
        do: product in [:assessment, :plan, :bundle]
    end

    defp receipt_product_allowed?(_, _), do: false

    defp fixture_payment_history(purchase, %{integration: :voelgoedwinkel} = receipt) do
      VerifiedPayment
      |> Ash.Query.filter(
        (purchase_id == ^purchase.id and collection_kind == :primary) or
          provider_transaction_id == ^receipt.transaction_id
      )
      |> Ash.read(authorize?: false)
    end

    defp fixture_payment_history(purchase, receipt) do
      VerifiedPayment
      |> Ash.Query.filter(
        (purchase_id == ^purchase.id and collection_kind == :primary) or
          fixture_transaction_id == ^receipt.transaction_id
      )
      |> Ash.read(authorize?: false)
    end

    defp apply_fixture_payment([], purchase, attempt, receipt, product) do
      source =
        case receipt.integration do
          :voelgoedwinkel ->
            %{provider_receipt_id: receipt.id, provider_transaction_id: receipt.transaction_id}

          :local_fixture ->
            %{fixture_receipt_id: receipt.id, fixture_transaction_id: receipt.transaction_id}
        end

      with :ok <- AssessmentAdmissions.check_payable(purchase, product),
           delivery = if(product == :plan, do: :plan, else: :s1_fixture),
           %VerifiedPayment{} <- commit_payment(nil, purchase, delivery, source),
           {:ok, _} <- Ash.update(attempt, %{}, action: :close_verify, authorize?: false) do
        {:ok, :qualified, :applied}
      end
    end

    defp apply_fixture_payment(
           [
             %VerifiedPayment{
               purchase_id: purchase_id,
               collection_kind: :primary,
               fixture_transaction_id: transaction_id
             }
           ],
           %{id: purchase_id},
           _attempt,
           %{transaction_id: transaction_id},
           _
         ),
         do: {:ok, :qualified, :replayed}

    defp apply_fixture_payment(
           [
             %VerifiedPayment{
               purchase_id: id,
               collection_kind: :primary,
               provider_transaction_id: transaction_id
             }
           ],
           %{id: id},
           _,
           %{integration: :voelgoedwinkel, transaction_id: transaction_id},
           _
         ),
         do: {:ok, :qualified, :replayed}

    defp apply_fixture_payment(_, _, _, _, _), do: {:ok, :quarantined, :payment_conflict}

    if Mix.env() == :test do
      defp apply_excess_fixture_payment(prior, purchase, receipt) do
        original =
          Enum.find(
            prior,
            &(&1.collection_kind == :primary and
                &1.purchase_id == purchase.id and not is_nil(&1.fixture_receipt_id))
          )

        same_transaction =
          Enum.find(prior, &(&1.fixture_transaction_id == receipt.transaction_id))

        case {original, same_transaction} do
          {nil, nil} when prior == [] ->
            # The existing receipt worker will revisit this source prerequisite.
            {:ok, :pending, :awaiting_primary}

          {%VerifiedPayment{}, nil} ->
            attrs = %{
              purchase_id: purchase.id,
              fixture_receipt_id: receipt.id,
              fixture_transaction_id: receipt.transaction_id
            }

            with {:ok, collection} <-
                   Ash.create(VerifiedPayment, attrs, action: :record_excess, authorize?: false),
                 %NewYou.Commerce.FixtureRefund{} <-
                   NewYou.Commerce.FixtureRefunds.establish_excess_locked(purchase, collection) do
              {:ok, :qualified, :excess_recorded}
            end

          {%VerifiedPayment{}, %VerifiedPayment{purchase_id: id, collection_kind: :excess}}
          when id == purchase.id ->
            {:ok, :qualified, :replayed}

          _ ->
            {:ok, :quarantined, :payment_conflict}
        end
      end

      defp apply_qualified(
             %{
               purchase_id: purchase_id,
               attempt_id: attempt_id,
               amount_minor: amount_minor,
               currency: currency
             } = fields
           ) do
        with {:ok,
              %Purchase{attempt_id: ^attempt_id, amount_minor: ^amount_minor, currency: ^currency} =
                purchase} <-
               Purchase
               |> Ash.Query.filter(id == ^purchase_id)
               |> Ash.Query.lock(:for_update)
               |> Ash.read_one(authorize?: false),
             {:ok, nil} <-
               Ash.get(HostedDispatch, attempt_id, authorize?: false, error?: false),
             {:ok, delivery} <- payment_scope(purchase, fields),
             {:ok, prior} <-
               VerifiedPayment
               |> Ash.Query.filter(purchase_id == ^purchase_id and collection_kind == :primary)
               |> Ash.read_one(authorize?: false),
             :ok <- record_collection(fields, purchase, prior) do
          commit_payment(prior, purchase, delivery, %{})
        else
          _ -> {:error, :payment_unavailable}
        end
      end

      defp apply_qualified(_), do: {:error, :payment_unavailable}

      defp payment_scope(%Purchase{quote_id: nil}, fields) do
        if Map.get(fields, :scope) == :s1_payment,
          do: {:error, :payment_unavailable},
          else: {:ok, :plan}
      end

      defp payment_scope(%Purchase{quote_id: id} = purchase, %{
             scope: :s1_payment,
             quote_id: id,
             collection_id: _,
             receipt_id: _
           }) do
        with {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
             :ok <- AssessmentAdmissions.check_payable(purchase, terms.product) do
          {:ok, :s1_fixture}
        end
      end

      defp payment_scope(_, _), do: {:error, :payment_unavailable}

      defp record_collection(fields, purchase, prior)
           when is_map_key(fields, :collection_id) or is_map_key(fields, :receipt_id) do
        with {:ok, _} <-
               NewYou.Commerce.SyntheticCollectionLedger.record(purchase, fields, is_nil(prior)) do
          :ok
        end
      end

      defp record_collection(_fields, _purchase, _prior), do: :ok
    end

    if Mix.env() == :test do
      defp commit_payment(%VerifiedPayment{} = prior, _purchase, _delivery, _source), do: prior
    end

    defp commit_payment(nil, %Purchase{id: purchase_id} = purchase, delivery, source) do
      with {:ok, payment} <-
             Ash.create(VerifiedPayment, Map.put(source, :purchase_id, purchase_id),
               action: :apply,
               authorize?: false
             ),
           {:ok, _consequence} <-
             Ash.create(
               PaymentConsequence,
               %{purchase_id: purchase_id, payment_id: payment.id, delivery_kind: delivery},
               action: :establish,
               authorize?: false
             ),
           :ok <- AssessmentAdmissions.record_payment(purchase, delivery) do
        payment
      end
    end
  else
    def apply_payment_observation(_observation), do: {:error, :payment_unavailable}
    @doc "Fixture evidence processing is disabled outside TEST."
    @spec apply_hosted_payment_evidence(Ecto.UUID.t()) :: {:error, :unavailable}
    def apply_hosted_payment_evidence(_id), do: {:error, :unavailable}
  end

  @doc """
  Read commercial payment status for the current payer of an accepted TEST
  fixture purchase. This read exposes no redirect capability, makes no
  provider request, and authorizes no collection or entitlement.
  """
  @type fixture_payment_status ::
          :accepted
          | :prepared
          | :unresolved
          | :initialize_unresolved
          | :verifying
          | :verification_unavailable
          | :payment_failed
          | :insufficient_funds
          | :checkout_abandoned
          | :verified_grant_pending
          | :verified

  @spec fixture_purchase_payment_status(map(), Ecto.UUID.t()) ::
          {:ok, fixture_payment_status()}
          | {:error, :purchase_unavailable}
  if Mix.env() == :test do
    alias NewYou.Commerce.{HostedDispatch, OfferAdmission}

    def fixture_purchase_payment_status(credentials, purchase_id) do
      with {:ok, id} <- Ecto.UUID.cast(purchase_id),
           {:ok, status} <-
             fixture_status_transaction(credentials, id),
           true <-
             status in [
               :accepted,
               :prepared,
               :unresolved,
               :initialize_unresolved,
               :verifying,
               :verification_unavailable,
               :payment_failed,
               :insufficient_funds,
               :checkout_abandoned,
               :verified_grant_pending,
               :verified
             ] do
        {:ok, status}
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp fixture_status_transaction(credentials, id) do
      NewYou.Repo.without_query_telemetry(fn ->
        Ash.transact(Purchase, fn -> fixture_status(credentials, id) end)
      end)
    end

    defp fixture_status(credentials, id) do
      with {:ok, %{account_id: payer_id}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           {:ok, %Purchase{attempt_id: attempt_id} = purchase} <-
             Purchase
             |> Ash.Query.filter(id == ^id and payer_id == ^payer_id)
             |> Ash.read_one(authorize?: false),
           :ok <- OfferAdmission.current_parties_privacy(purchase),
           %{terms: _} <- OfferAdmission.bound_snapshot(purchase),
           {:ok, attempt} <- Ash.get(HostedDispatch, attempt_id, authorize?: false, error?: false) do
        fixture_attempt_status(attempt, id)
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp fixture_attempt_status(nil, _), do: :accepted

    defp fixture_attempt_status(%HostedDispatch{integration: :local_fixture, claim_id: nil}, _),
      do: :prepared

    defp fixture_attempt_status(
           %HostedDispatch{integration: :local_fixture} = attempt,
           purchase_id
         ) do
      case VerifiedPayment
           |> Ash.Query.filter(
             purchase_id == ^purchase_id and collection_kind == :primary and
               not is_nil(fixture_receipt_id)
           )
           |> Ash.exists(authorize?: false) do
        {:ok, true} -> fixture_grant_status(purchase_id)
        {:ok, false} -> fixture_unresolved_status(attempt)
        error -> error
      end
    end

    defp fixture_attempt_status(_, _), do: {:error, :purchase_unavailable}

    defp fixture_unresolved_status(%{latest_verify_reason: :verifying, verify_after: due}) do
      if due && DateTime.after?(due, DateTime.utc_now()), do: :verifying, else: :unresolved
    end

    defp fixture_unresolved_status(%{latest_verify_reason: reason})
         when reason in [
                :payment_failed,
                :insufficient_funds,
                :checkout_abandoned,
                :verification_unavailable
              ],
         do: reason

    defp fixture_unresolved_status(%{latest_verify_reason: nil, fixture_code: nil}),
      do: :initialize_unresolved

    defp fixture_unresolved_status(_), do: :unresolved

    defp fixture_grant_status(purchase_id) do
      case PaymentConsequence
           |> Ash.Query.filter(purchase_id == ^purchase_id)
           |> Ash.read_one(authorize?: false) do
        {:ok, %PaymentConsequence{fulfilled_at: nil}} -> :verified_grant_pending
        {:ok, %PaymentConsequence{}} -> :verified
        _ -> {:error, :purchase_unavailable}
      end
    end
  else
    def fixture_purchase_payment_status(_, _), do: {:error, :purchase_unavailable}
  end

  @doc false
  @spec fixture_recipient_grant_source(Ecto.UUID.t()) ::
          {:ok, %{payment_id: Ecto.UUID.t(), outstanding?: boolean()} | nil}
          | {:error, :purchase_unavailable}
  if Mix.env() == :test do
    def fixture_recipient_grant_source(id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, payment} <-
             VerifiedPayment
             |> Ash.Query.filter(
               purchase_id == ^id and collection_kind == :primary and
                 not is_nil(fixture_receipt_id)
             )
             |> Ash.read_one(authorize?: false) do
        fixture_grant_source_for(payment, id)
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp fixture_grant_source_for(nil, _), do: {:ok, nil}

    defp fixture_grant_source_for(%VerifiedPayment{id: payment_id}, purchase_id) do
      case fixture_grant_status(purchase_id) do
        :verified_grant_pending -> {:ok, %{payment_id: payment_id, outstanding?: true}}
        :verified -> {:ok, %{payment_id: payment_id, outstanding?: false}}
        _ -> {:error, :purchase_unavailable}
      end
    end
  else
    def fixture_recipient_grant_source(_), do: {:error, :purchase_unavailable}
  end

  @doc """
  Read the current payer's Paystack TEST payment status for a bound purchase.

  The reason is diagnostic. Only a verified Commerce payment produces
  `:verified`; the unresolved result authorizes no replacement or dispatch.
  """
  @spec paystack_test_payment_status(map(), Ecto.UUID.t()) ::
          {:ok, %{status: :verified | :unresolved, reason: atom(), next_action: atom()}}
          | {:error, :purchase_unavailable}
  if Mix.env() == :dev do
    alias NewYou.Commerce.{HostedDispatch, OfferAdmission}

    def paystack_test_payment_status(credentials, purchase_id) do
      with {:ok, ^purchase_id} <- Ecto.UUID.cast(purchase_id),
           {:ok, {:ok, status}} <- paystack_status_transaction(credentials, purchase_id) do
        {:ok, status}
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp paystack_status_transaction(credentials, purchase_id) do
      NewYou.Repo.without_query_telemetry(fn ->
        Ash.transact(Purchase, fn -> read_paystack_status(credentials, purchase_id) end)
      end)
    end

    defp read_paystack_status(credentials, purchase_id) do
      with {:ok, %Purchase{payer_id: payer, attempt_id: attempt_id} = purchase} <-
             Purchase
             |> Ash.Query.filter(id == ^purchase_id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           {:ok, %{account_id: ^payer}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           :ok <- OfferAdmission.current_parties_privacy(purchase),
           {:ok, %HostedDispatch{integration: :voelgoedwinkel, environment: :test} = attempt} <-
             Ash.get(HostedDispatch, attempt_id, authorize?: false),
           {:ok, paid?} <-
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^purchase_id and collection_kind == :primary)
             |> Ash.exists(authorize?: false) do
        project_paystack_status(paid?, attempt)
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp project_paystack_status(true, _),
      do: {:ok, %{status: :verified, reason: :verified, next_action: :none}}

    defp project_paystack_status(false, attempt) do
      {:ok,
       %{
         status: :unresolved,
         reason: paystack_status_reason(attempt),
         next_action: :await_reconciliation
       }}
    end

    defp paystack_status_reason(%{latest_verify_reason: reason})
         when is_atom(reason) and not is_nil(reason),
         do: reason

    defp paystack_status_reason(%{initialize_diagnostic: diagnostic})
         when is_map(diagnostic),
         do: :initialize_unresolved

    defp paystack_status_reason(_), do: :awaiting_payment_evidence
  else
    def paystack_test_payment_status(_, _), do: {:error, :purchase_unavailable}
  end

  @doc """
  Return the immutable paid source for Entitlements. This internal interface
  exposes only source and recipient identifiers. Call after the payment commit.
  """
  @spec paid_plan_source(String.t()) :: {:ok, map()} | {:error, :source_unavailable}
  def paid_plan_source(consequence_id) do
    with {:ok, %PaymentConsequence{delivery_kind: :plan} = consequence} <-
           Ash.get(PaymentConsequence, consequence_id, authorize?: false),
         {:ok, %VerifiedPayment{purchase_id: purchase_id, collection_kind: :primary} = payment} <-
           Ash.get(VerifiedPayment, consequence.payment_id, authorize?: false),
         true <- eligible_plan_payment?(payment),
         true <- purchase_id == consequence.purchase_id,
         {:ok, %Purchase{recipient_id: recipient_id}} <-
           Ash.get(Purchase, purchase_id, authorize?: false) do
      {:ok,
       %{purchase_id: purchase_id, payment_id: consequence.payment_id, recipient_id: recipient_id}}
    else
      _ -> {:error, :source_unavailable}
    end
  end

  if Mix.env() == :test do
    defp eligible_plan_payment?(_payment), do: true
  else
    defp eligible_plan_payment?(payment) do
      is_nil(payment.fixture_receipt_id) and
        (is_nil(payment.provider_receipt_id) or Mix.env() == :dev)
    end
  end

  @doc """
  Recover the open consequence for an accepted purchase. The background
  scheduler independently locates the same open rows after process loss.
  """
  @spec open_plan_payment_consequences(String.t()) ::
          {:ok, [String.t()]} | {:error, :source_unavailable}
  def open_plan_payment_consequences(purchase_id) do
    query =
      Ash.Query.filter(
        PaymentConsequence,
        purchase_id == ^purchase_id and delivery_kind == :plan and is_nil(fulfilled_at)
      )

    case Ash.read(query, authorize?: false) do
      {:ok, consequences} -> {:ok, Enum.map(consequences, & &1.id)}
      _ -> {:error, :source_unavailable}
    end
  end

  @doc """
  Apply the accepted components of a hosted Assessment-bearing TEST purchase.
  The purchase lock serializes recovery with corrections. Entitlements and the
  consequence acknowledgement commit together or roll back together.
  """
  @spec deliver_fixture_components(Ecto.UUID.t()) :: :ok | {:error, :delivery_unavailable}
  if Mix.env() == :test do
    def deliver_fixture_components(id) do
      case Ash.transact(Purchase, fn -> deliver_fixture_components_locked(id) end) do
        {:ok, :ok} -> :ok
        _ -> {:error, :delivery_unavailable}
      end
    end

    defp deliver_fixture_components_locked(id) do
      with {:ok, source} <- locked_hosted_component_source(id),
           do: apply_hosted_components(id, source)
    end

    defp apply_hosted_components(_, %{consequence: %{fulfilled_at: %DateTime{}}}), do: :ok

    defp apply_hosted_components(id, source) do
      with {:ok, resolution_id} <- Entitlements.apply_hosted_fixture_components(id) do
        NewYou.Commerce.AssessmentAdmissions.acknowledge_hosted_components(source, resolution_id)
      end
    end

    @doc false
    @spec locked_hosted_component_source(Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :delivery_unavailable}
    def locked_hosted_component_source(id) do
      with {:ok, %{purchase_id: purchase_id, payment_id: payment_id} = source} <-
             NewYou.Commerce.AssessmentAdmissions.locked_paid_source(id),
           {:ok, %VerifiedPayment{fixture_receipt_id: receipt_id, collection_kind: :primary}}
           when not is_nil(receipt_id) <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, purchase} <- Ash.get(Purchase, purchase_id, authorize?: false),
           {:ok, %{components: %{assessment: _} = components}} <-
             NewYou.Commerce.OfferAdmission.accepted_terms(purchase) do
        {:ok, Map.put(source, :components, Map.keys(components))}
      else
        _ -> {:error, :delivery_unavailable}
      end
    end
  else
    def deliver_fixture_components(_), do: {:error, :delivery_unavailable}
  end

  @doc """
  Deliver the committed payment consequence and acknowledge it after the
  Entitlements transaction commits. Retry reuses the original right and
  completes the original consequence after either process-loss cut. A TEST-only
  suppression or prior correction can settle delivery as `:withheld`.
  """
  @spec deliver_plan_payment_consequence(String.t()) ::
          {:ok, Entitlements.PlanRight.t() | :withheld} | {:error, :delivery_unavailable}
  def deliver_plan_payment_consequence(consequence_id) do
    with {:ok, right} <- Entitlements.grant_paid_plan(consequence_id),
         {:ok, %PaymentConsequence{}} <-
           Ash.transact(PaymentConsequence, fn -> acknowledge(consequence_id) end) do
      {:ok, right}
    else
      _ -> {:error, :delivery_unavailable}
    end
  end

  defp acknowledge(consequence_id) do
    query =
      PaymentConsequence
      |> Ash.Query.filter(id == ^consequence_id)
      |> Ash.Query.lock(:for_update)

    case Ash.read_one(query, authorize?: false) do
      {:ok, %PaymentConsequence{fulfilled_at: nil} = open} ->
        case Ash.update(open, %{fulfilled_at: DateTime.utc_now()},
               action: :acknowledge,
               authorize?: false
             ) do
          {:ok, fulfilled} -> fulfilled
          {:error, error} -> {:error, error}
        end

      {:ok, %PaymentConsequence{} = fulfilled} ->
        fulfilled

      _ ->
        {:error, :delivery_unavailable}
    end
  end
end
