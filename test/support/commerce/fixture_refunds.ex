defmodule NewYou.Commerce.FixtureRefunds do
  @moduledoc false

  alias NewYou.Commerce.{
    AssessmentAdmissions,
    FixtureCommercialDecision,
    FixtureCorrectionSource,
    FixtureDisputes,
    FixtureRefund,
    FixtureRefundEvidence,
    FixtureRefundReceipt,
    HostedDispatch,
    OfferAdmission,
    PaystackCheckout,
    PaystackRefundSource,
    PaystackRefundReceipt,
    PaystackRefundUnresolvedObservation,
    PaystackRefundIntent,
    Purchase,
    VerifiedPayment
  }

  alias NewYou.{Entitlements, Identity}
  alias NewYou.Proof.PlanPaymentObservation

  import FixtureCorrectionSource,
    only: [independently_visible?: 1, lock_purchase: 1, pinned_listener: 1, transact: 1]

  require Ash.Query

  @unavailable {:error, :refund_unavailable}
  @provider_refund_index "commerce_fixture_refunds_provider_refund_index"
  @progress %{
    unresolved: 0,
    pending: 1,
    processing: 2,
    needs_attention: 3,
    failed: 4,
    insufficient_balance: 4,
    processed: 5
  }

  @doc "Read all qualified component refunds while holding the purchase transaction."
  def payer_component_refunds_locked(purchase, payment, terms) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, refunds} <-
           FixtureRefund
           |> Ash.Query.filter(purchase_id == ^purchase.id)
           |> Ash.Query.limit(3)
           |> Ash.read(authorize?: false),
         true <- length(refunds) <= 2,
         true <- length(Enum.uniq_by(refunds, & &1.allocation)) == length(refunds),
         true <- Enum.all?(refunds, &payer_refund_valid?(&1, purchase, payment, terms)),
         true <- Process.get({__MODULE__, :payer_qualification_fault}) != true do
      {:ok,
       refunds
       |> Enum.sort_by(&if(&1.allocation == :assessment, do: 0, else: 1))
       |> Enum.map(fn refund ->
         %{
           component: refund.allocation,
           amount_minor: refund.amount_minor,
           currency: refund.currency,
           state: refund.state
         }
       end)}
    else
      _ -> @unavailable
    end
  end

  @doc """
  Positive current local staff-applied owed Assessment restriction for the
  exact original accepted purchase. This is not exercise, settlement or
  permission to process a refund. Pending settlement or any competing
  correction is outside this deliberately narrow custody scope.
  """
  @spec owed_assessment_restriction_locked(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :refund_unavailable}
  def owed_assessment_restriction_locked(purchase_id, payment_id, refund_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %Purchase{} = purchase} <- lock_purchase(purchase_id),
         {:ok,
          %VerifiedPayment{
            purchase_id: ^purchase_id,
            fixture_receipt_id: fixture_id,
            provider_receipt_id: nil
          } = payment}
         when is_binary(fixture_id) <- Ash.get(VerifiedPayment, payment_id, authorize?: false),
         {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
         {:ok, [%{component: :assessment, state: :owed}]} <-
           payer_component_refunds_locked(purchase, payment, terms),
         {:ok,
          %FixtureRefund{
            purchase_id: ^purchase_id,
            payment_id: ^payment_id,
            allocation: :assessment,
            state: :owed,
            dispatchable?: false,
            claim_id: nil,
            processed_receipt_id: nil,
            paystack_processed_receipt_id: nil,
            processed_at: nil,
            acknowledged_at: nil
          } = refund} <- Ash.get(FixtureRefund, refund_id, authorize?: false),
         true <- payer_refund_valid?(refund, purchase, payment, terms),
         :ok <- owed_restriction_clear?(purchase_id, payment_id, refund.reference) do
      {:ok, Map.take(refund, [:id, :amount_minor, :currency, :fingerprint])}
    else
      _ -> @unavailable
    end
  end

  defp owed_restriction_clear?(purchase_id, payment_id, reference) do
    with {:ok, false} <-
           NewYou.Commerce.SyntheticCorrection
           |> Ash.Query.filter(source_id == ^purchase_id)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           FixtureRefundReceipt
           |> Ash.Query.filter(reference == ^reference)
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           PaystackRefundIntent
           |> Ash.Query.filter(payment_id == ^payment_id)
           |> Ash.exists(authorize?: false),
         {:ok, %{status: :owed}} <- assessment_exercise_correction(payment_id),
         {:ok, true} <- FixtureDisputes.refund_clear?(payment_id),
         {:ok, true} <- NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(payment_id),
         {:ok, :available} <- NewYou.Commerce.PaystackDisputeCase.right_effect_locked(payment_id) do
      :ok
    else
      _ -> @unavailable
    end
  end

  @doc """
  Positive terminal evidence for the exact original local staff-approved
  Assessment allocation. A processed receipt alone is not enough: the existing
  Entitlements consequence must have been acknowledged. No provider operation,
  new decision, refund execution or correction is issued by this read.
  """
  @spec terminal_assessment_receipt_locked(
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          Ecto.UUID.t()
        ) ::
          {:ok, map()} | {:error, :refund_unavailable}
  def terminal_assessment_receipt_locked(purchase_id, payment_id, refund_id, receipt_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %Purchase{} = purchase} <- lock_purchase(purchase_id),
         {:ok,
          %VerifiedPayment{purchase_id: ^purchase_id, fixture_receipt_id: fixture_id} = payment}
         when is_binary(fixture_id) <- Ash.get(VerifiedPayment, payment_id, authorize?: false),
         {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
         {:ok, refunds} <- payer_component_refunds_locked(purchase, payment, terms),
         true <- Enum.all?(refunds, &(&1.state == :processed)),
         {:ok,
          %FixtureRefund{
            id: ^refund_id,
            allocation: :assessment,
            state: :processed,
            processed_receipt_id: ^receipt_id,
            acknowledged_at: %DateTime{}
          } = refund} <-
           processed_component_refund(
             %{purchase_id: purchase.id, payment_id: payment_id},
             :assessment
           ),
         true <- payer_refund_valid?(refund, purchase, payment, terms),
         true <- exact_terminal_receipt?(refund, receipt_id),
         {:ok, true} <- FixtureDisputes.refund_clear?(payment_id),
         {:ok, true} <- NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(payment_id),
         {:ok, :available} <- NewYou.Commerce.PaystackDisputeCase.right_effect_locked(payment_id) do
      {:ok,
       %{refund_id: refund.id, receipt_id: receipt_id, acknowledged_at: refund.acknowledged_at}}
    else
      _ -> @unavailable
    end
  end

  defp exact_terminal_receipt?(refund, receipt_id) do
    fields = %{
      scope: :s3_commercial_settlement,
      refund_id: refund.id,
      purchase_id: refund.purchase_id,
      payment_id: refund.payment_id,
      amount_minor: refund.amount_minor,
      currency: refund.currency,
      allocation: :assessment,
      outcome: :processed
    }

    case Ash.get(FixtureRefundReceipt, receipt_id, authorize?: false) do
      {:ok, %{state: :applied, source: :commercial_fixture, outcome: :processed} = receipt} ->
        receipt.digest == HostedDispatch.source_digest(fields) and
          Map.take(receipt, [:reference, :transaction_id, :amount_minor, :currency]) ==
            Map.take(refund, [:reference, :transaction_id, :amount_minor, :currency])

      _ ->
        false
    end
  end

  defp payer_refund_valid?(refund, purchase, payment, terms) do
    allocation = refund.allocation

    with true <- allocation in [:assessment, :plan],
         amount when is_integer(amount) and amount > 0 <-
           OfferAdmission.accepted_component_minor(terms, allocation),
         {:ok, fields} <- staff_fields(purchase, payment, terms, allocation, amount),
         true <-
           refund.payment_id == payment.id and
             refund.fingerprint == HostedDispatch.source_digest(fields),
         true <-
           Map.take(refund, [:amount_minor, :currency, :quote_id, :payer_id, :transaction_id]) ==
             Map.take(fields, [:amount_minor, :currency, :quote_id, :payer_id, :transaction_id]),
         true <- local_refund?(refund),
         true <- payer_receipt_valid?(refund),
         {:ok, %FixtureCommercialDecision{}} <-
           FixtureCommercialDecision
           |> Ash.Query.filter(
             refund_id == ^refund.id and state == :applied and purchase_id == ^purchase.id and
               payment_id == ^payment.id and allocation == ^allocation and amount_minor == ^amount
           )
           |> Ash.read_one(authorize?: false) do
      true
    else
      _ -> false
    end
  end

  defp local_refund?(refund) do
    refund.dispatchable? == false and is_nil(refund.claim_id) and
      is_nil(refund.provider_refund_id) and is_nil(refund.paystack_processed_receipt_id)
  end

  defp payer_receipt_valid?(%{state: :owed, processed_receipt_id: nil}), do: true

  defp payer_receipt_valid?(%{state: :processed, processed_receipt_id: id} = refund)
       when is_binary(id) do
    case Ash.get(FixtureRefundReceipt, id, authorize?: false) do
      {:ok, %{source: :commercial_fixture, outcome: :processed} = receipt} ->
        Map.take(receipt, [:reference, :amount_minor, :currency]) ==
          Map.take(refund, [:reference, :amount_minor, :currency])

      _ ->
        false
    end
  end

  defp payer_receipt_valid?(_), do: false

  @spec authorize(map(), term()) :: {:ok, FixtureRefund.t()} | {:error, :refund_unavailable}
  def authorize(credentials, proof) do
    with {:ok, fields} <- PlanPaymentObservation.verify(proof),
         %{scope: scope, purchase_id: purchase_id} <- fields,
         true <-
           scope in [:hosted_refund_authorization, :ordinary_assessment_refund_authorization],
         true <-
           scope != :ordinary_assessment_refund_authorization or
             fields[:allocation] == :assessment,
         true <- map_size(fields) == 10,
         {:ok, ^purchase_id} <- Ecto.UUID.cast(purchase_id),
         {:ok, %FixtureRefund{} = refund} <-
           transact(fn -> admit(credentials, fields) end) do
      {:ok, refund}
    else
      _ -> @unavailable
    end
  end

  def receive_commercial_settlement(proof) do
    with false <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %{scope: :s3_commercial_settlement, refund_id: id, outcome: :processed} = fields} <-
           PlanPaymentObservation.verify(proof),
         true <- map_size(fields) == 8,
         {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, {:ok, receipt}} <- transact(fn -> record_commercial_settlement(id, fields) end) do
      {:ok, receipt.id}
    else
      _ -> @unavailable
    end
  end

  defp record_commercial_settlement(id, fields) do
    binding_keys = [:purchase_id, :payment_id, :allocation, :amount_minor, :currency]

    with {:ok, %FixtureRefund{dispatchable?: false} = refund, _} <- lock_refund_source(id),
         {:ok, %VerifiedPayment{provider_receipt_id: nil}} <-
           Ash.get(VerifiedPayment, refund.payment_id, authorize?: false),
         true <- Map.take(refund, binding_keys) == Map.take(fields, binding_keys),
         {:ok, true} <- FixtureDisputes.refund_clear?(refund.payment_id) do
      Ash.create(
        FixtureRefundReceipt,
        %{
          source: :commercial_fixture,
          digest: HostedDispatch.source_digest(fields),
          reference: refund.reference,
          transaction_id: refund.transaction_id,
          amount_minor: refund.amount_minor,
          currency: refund.currency,
          outcome: :processed
        },
        action: :receive,
        authorize?: false
      )
    else
      _ -> @unavailable
    end
  end

  @doc false
  @spec establish_excess_locked(Purchase.t(), VerifiedPayment.t()) ::
          FixtureRefund.t() | {:error, :refund_unavailable}
  def establish_excess_locked(
        %{id: id, quote_id: quote, currency: "ZAR"} = purchase,
        %VerifiedPayment{purchase_id: id, collection_kind: :excess} = collection
      )
      when not is_nil(quote) do
    if Ash.DataLayer.in_transaction?(Purchase) do
      fields = %{
        scope: :hosted_refund_authorization,
        purchase_id: id,
        quote_id: quote,
        payment_id: collection.id,
        transaction_id: collection.fixture_transaction_id,
        payer_id: purchase.payer_id,
        recipient_id: purchase.recipient_id,
        amount_minor: purchase.amount_minor,
        currency: "ZAR",
        allocation: :excess
      }

      establish(purchase, fields)
    else
      @unavailable
    end
  end

  @spec reserve(map(), Ecto.UUID.t()) :: {:ok, FixtureRefund.t()} | {:error, :refund_unavailable}
  def reserve(credentials, id) do
    update_for_payer(credentials, id, fn
      %{state: :owed} = intent, _purchase ->
        mutate(intent, :reserve, %{})

      intent, _purchase ->
        intent
    end)
  end

  @spec dispatch(map(), Ecto.UUID.t()) :: {:ok, FixtureRefund.t()} | {:error, :refund_unavailable}
  def dispatch(credentials, id) do
    with false <- Ash.DataLayer.in_transaction?(FixtureRefund),
         {:ok, result} <- update_for_payer(credentials, id, &claim/2) do
      dispatch_committed(result)
    else
      _ -> @unavailable
    end
  end

  defp dispatch_committed(%FixtureRefund{} = refund), do: {:ok, refund}

  defp dispatch_committed({:claimed, refund, listener}) do
    if committed_claim?(refund) do
      checkpoint(:claim_committed)
      post_once(refund, listener)
      {:ok, refund}
    else
      @unavailable
    end
  end

  defp claim(%{state: :reserved} = refund, purchase) do
    with {:ok, true} <- FixtureDisputes.refund_clear?(refund.payment_id),
         :ok <- new_assessment_commitment_open(purchase, refund.allocation),
         {:ok, listener} <- pinned_listener(purchase),
         %FixtureRefund{} = claimed <-
           mutate(refund, :claim, %{
             claim_id: Ash.UUID.generate(),
             verify_after: DateTime.add(DateTime.utc_now(), 30)
           }),
         :ok <- FixtureDisputes.refresh_for_refund_claim(purchase.id, refund.payment_id) do
      checkpoint(:claim_written)
      {:claimed, claimed, listener}
    else
      _ -> @unavailable
    end
  end

  defp claim(%{claim_id: nil}, _), do: @unavailable
  defp claim(refund, _), do: refund

  defp post_once(refund, listener) do
    checkpoint(:post_attempted)
    refund |> PaystackCheckout.build_refund(listener) |> Req.Request.run_request()
    :ok
  rescue
    _ -> :ok
  end

  defp committed_claim?(%{id: id, claim_id: claim, reference: ref}) do
    independently_visible?(fn ->
      match?(
        {:ok, %FixtureRefund{claim_id: ^claim, reference: ^ref}},
        Ash.get(FixtureRefund, id, authorize?: false, error?: false, timeout: 1_000)
      )
    end)
  end

  @spec apply_receipt(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
  def apply_receipt(id) do
    case transact(fn -> classify_receipt(id) end) do
      {:ok, :ok} -> :ok
      {:error, error} -> recover_provider_conflict(id, error)
    end
  end

  # A concurrent first binding can win after the lookup. The unique index
  # arbitrates, then a fresh transaction confirms and classifies the conflict.
  defp recover_provider_conflict(id, error) do
    with true <- provider_identity_collision?(error),
         {:ok, :ok} <- transact(fn -> classify_receipt(id) end) do
      :ok
    else
      _ -> @unavailable
    end
  end

  defp provider_identity_collision?(%Ash.Error.Changes.InvalidAttribute{private_vars: vars}) do
    vars[:constraint] == @provider_refund_index and vars[:constraint_type] == :unique
  end

  defp provider_identity_collision?(%Ecto.ConstraintError{
         type: :unique,
         constraint: @provider_refund_index
       }),
       do: true

  defp provider_identity_collision?(%{errors: errors}) when is_list(errors),
    do: Enum.any?(errors, &provider_identity_collision?/1)

  defp provider_identity_collision?(_), do: false

  defp classify_receipt(id) do
    query = FixtureRefundReceipt |> Ash.Query.filter(id == ^id) |> Ash.Query.lock(:for_update)

    case Ash.read_one(query, authorize?: false) do
      {:ok, %FixtureRefundReceipt{state: :pending} = receipt} ->
        with {:ok, state} <- reconcile(receipt),
             {:ok, _} <-
               Ash.update(receipt, %{state: state}, action: :classify, authorize?: false) do
          :ok
        end

      {:ok, %FixtureRefundReceipt{}} ->
        :ok

      _ ->
        @unavailable
    end
  end

  defp reconcile(%{outcome: outcome})
       when outcome in [:not_found, :timeout, :rate_limited, :unavailable],
       do: {:ok, :unresolved}

  defp reconcile(%{outcome: :unqualified}), do: {:ok, :quarantined}

  defp reconcile(%{source: :read, requested_reference: request, reference: reference})
       when request != reference,
       do: {:ok, :quarantined}

  defp reconcile(receipt) do
    case FixtureRefund
         |> Ash.Query.filter(reference == ^receipt.reference)
         |> Ash.read_one(authorize?: false) do
      {:ok, %FixtureRefund{id: id}} ->
        with {:ok, refund, _purchase} <- lock_refund_source(id) do
          qualify_progress(refund, receipt)
        end

      {:ok, nil} ->
        {:ok, :quarantined}

      error ->
        error
    end
  end

  defp qualify_progress(%FixtureRefund{dispatchable?: false} = refund, receipt) do
    cond do
      receipt.source != :commercial_fixture or receipt.outcome != :processed or
        refund.transaction_id != receipt.transaction_id or
        refund.amount_minor != receipt.amount_minor or refund.currency != receipt.currency ->
        {:ok, :quarantined}

      refund.state == :processed ->
        {:ok, :stale}

      true ->
        reconcile_commercial_settlement(refund, receipt)
    end
  end

  defp qualify_progress(refund, receipt) do
    cond do
      receipt.source == :commercial_fixture or is_nil(refund.claim_id) or
        refund.transaction_id != receipt.transaction_id or
        refund.amount_minor != receipt.amount_minor or refund.currency != receipt.currency ->
        {:ok, :quarantined}

      refund.provider_refund_id not in [nil, receipt.provider_refund_id] ->
        {:ok, :quarantined}

      Map.fetch!(@progress, receipt.outcome) <= Map.fetch!(@progress, refund.state) ->
        {:ok, :stale}

      true ->
        advance_progress(refund, receipt)
    end
  end

  defp reconcile_commercial_settlement(refund, receipt) do
    case FixtureDisputes.refund_clear?(refund.payment_id) do
      {:ok, true} ->
        with %FixtureRefund{} <-
               mutate(refund, :satisfy_commercial_fixture, %{
                 processed_receipt_id: receipt.id,
                 processed_at: DateTime.utc_now()
               }),
             do: {:ok, :applied}

      {:ok, false} ->
        # Competing evidence can resolve later. Leave this receipt pending so
        # the existing owner scheduler can rediscover it without another send.
        @unavailable

      error ->
        error
    end
  end

  defp advance_progress(%{provider_refund_id: nil} = refund, receipt) do
    binding =
      FixtureRefund
      |> Ash.Query.filter(provider_refund_id == ^receipt.provider_refund_id)
      |> Ash.exists(authorize?: false)

    case binding do
      {:ok, true} ->
        {:ok, :quarantined}

      {:ok, false} ->
        checkpoint(:provider_identity_available)
        record_progress(refund, receipt)

      error ->
        error
    end
  end

  defp advance_progress(refund, receipt), do: record_progress(refund, receipt)

  defp record_progress(refund, %{outcome: :processed} = receipt) do
    with %FixtureRefund{} <-
           mutate(refund, :satisfy, %{
             provider_refund_id: receipt.provider_refund_id,
             processed_receipt_id: receipt.id,
             processed_at: DateTime.utc_now()
           }),
         do: {:ok, :applied}
  end

  defp record_progress(refund, receipt) do
    with %FixtureRefund{} <-
           mutate(refund, :record_progress, %{
             state: receipt.outcome,
             provider_refund_id: receipt.provider_refund_id
           }),
         do: {:ok, :applied}
  end

  @spec read_due(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
  def read_due(id) do
    with false <- Ash.DataLayer.in_transaction?(FixtureRefund),
         {:ok, reservation} <- transact(fn -> reserve_read(id) end) do
      read_committed(reservation)
    else
      _ -> @unavailable
    end
  end

  defp reserve_read(id) do
    with {:ok, refund, purchase} <- lock_refund_source(id),
         {:ok, listener} <- pinned_listener(purchase) do
      now = DateTime.utc_now()

      if read_due?(refund, now) do
        reserve_read(refund, listener, now)
      else
        :not_due
      end
    end
  end

  defp read_due?(%{state: :processed}, _now), do: false
  # An unresolved row from the previous final-round rule may have no due time.
  defp read_due?(%{verify_after: nil, verify_round: round}, _now), do: round == 6
  defp read_due?(%{verify_after: due}, now), do: DateTime.compare(due, now) != :gt

  defp reserve_read(refund, listener, now) do
    with %FixtureRefund{} = reserved <-
           mutate(
             refund,
             :defer_read,
             FixtureCorrectionSource.next_read(refund.verify_round, now)
           ) do
      {reserved, listener}
    end
  end

  defp read_committed(:not_due), do: :ok

  defp read_committed({%{id: id, verify_round: round, verify_after: due} = refund, listener}) do
    visible? =
      independently_visible?(fn ->
        match?(
          {:ok, %FixtureRefund{verify_round: ^round, verify_after: ^due, state: state}}
          when state != :processed,
          Ash.get(FixtureRefund, id, authorize?: false, error?: false, timeout: 1_000)
        )
      end)

    if visible? and DateTime.after?(due, DateTime.utc_now()) do
      checkpoint(:read_reserved)
      FixtureRefundEvidence.read(refund, listener)
    else
      @unavailable
    end
  end

  @spec deliver(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
  def deliver(id) do
    with :ok <- Entitlements.apply_fixture_refund(id),
         {:ok, %FixtureRefund{}} <- transact(fn -> acknowledge(id) end) do
      :ok
    else
      _ -> @unavailable
    end
  end

  @doc false
  @spec locked_component_effect(Ecto.UUID.t()) ::
          {:ok, map(), atom()} | {:error, :refund_unavailable}
  def locked_component_effect(id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %{state: :processed, allocation: component} = refund, purchase}
         when component in [:plan, :assessment] <- lock_refund_source(id) do
      {:ok,
       %{
         purchase_id: purchase.id,
         payment_id: refund.payment_id,
         recipient_id: purchase.recipient_id,
         ended_components: MapSet.new([component])
       }, component}
    else
      _ -> @unavailable
    end
  end

  @doc false
  def processed_component_refund(%{purchase_id: purchase, payment_id: payment}, component)
      when component in [:assessment, :plan] do
    if Ash.DataLayer.in_transaction?(Purchase) do
      FixtureRefund
      |> Ash.Query.filter(
        purchase_id == ^purchase and payment_id == ^payment and allocation == ^component and
          state == :processed
      )
      |> Ash.read_one(authorize?: false)
    else
      @unavailable
    end
  end

  @doc false
  @spec plan_ended?(map()) :: {:ok, boolean()} | {:error, term()}
  def plan_ended?(%{purchase_id: purchase, payment_id: payment}) do
    if Ash.DataLayer.in_transaction?(Purchase) do
      FixtureRefund
      |> Ash.Query.filter(
        purchase_id == ^purchase and payment_id == ^payment and allocation == :plan and
          state == :processed
      )
      |> Ash.exists(authorize?: false)
    else
      @unavailable
    end
  end

  # Receipt processing takes the receipt lock before the Purchase lock.
  # Reconciliation already holds Purchase, so renew only the existing owner
  # work here. Its worker qualifies the exact evidence after commit.
  def schedule_known_evidence_locked(%FixtureRefund{reference: reference}) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, receipts} <-
           FixtureRefundReceipt
           |> Ash.Query.filter(state == :pending and reference == ^reference)
           |> Ash.read(authorize?: false) do
      Enum.reduce_while(receipts, :ok, &schedule_evidence/2)
    else
      _ -> @unavailable
    end
  end

  defp schedule_evidence(receipt, :ok) do
    case receipt |> AshOban.build_trigger(:process) |> Oban.insert() do
      {:ok, _} -> {:cont, :ok}
      {:error, _} -> {:halt, @unavailable}
    end
  end

  @doc """
  Read the refund owner's correction state for an exact collection. An
  unresolved POST claim remains fenced until qualified processed evidence.
  Callers changing a correction or right must hold the Purchase lock.
  """
  @spec payment_correction(Ecto.UUID.t()) ::
          {:ok,
           %{
             status: :none | :owed | :unresolved | :processed,
             processed?: boolean(),
             plan_ended?: boolean()
           }}
          | {:error, term()}
  def payment_correction(payment_id) do
    with {:ok, refunds} <-
           FixtureRefund
           |> Ash.Query.filter(payment_id == ^payment_id)
           |> Ash.Query.select([:state, :claim_id, :allocation])
           |> Ash.read(authorize?: false) do
      {processed, open} = Enum.split_with(refunds, &(&1.state == :processed))

      {:ok,
       %{
         status: correction_status(processed, open),
         processed?: processed != [],
         plan_ended?: Enum.any?(processed, &(&1.allocation == :plan))
       }}
    end
  end

  @doc "Assessment exercise excludes only explicitly ordinary, not-yet-committed payer requests."
  def assessment_exercise_correction(payment_id) do
    if Ash.DataLayer.in_transaction?(Purchase) do
      with {:ok, refunds} <-
             FixtureRefund
             |> Ash.Query.filter(payment_id == ^payment_id)
             |> Ash.Query.select([
               :state,
               :claim_id,
               :allocation,
               :ordinary_assessment?,
               :dispatchable?
             ])
             |> Ash.read(authorize?: false) do
        {processed, open} = Enum.split_with(refunds, &(&1.state == :processed))

        blocking = Enum.reject(open, &uncommitted_ordinary_assessment?/1)

        {:ok, %{status: correction_status(processed, blocking)}}
      end
    else
      @unavailable
    end
  end

  defp uncommitted_ordinary_assessment?(row),
    do:
      row.ordinary_assessment? and row.dispatchable? and row.allocation == :assessment and
        row.state in [:owed, :reserved] and is_nil(row.claim_id)

  @doc """
  Read purchase-wide financial correction status and outstanding minor units
  from all owned obligations. This projection determines no right effect.
  """
  @spec purchase_correction(Ecto.UUID.t()) ::
          {:ok,
           %{
             status: :none | :owed | :unresolved | :processed,
             outstanding_minor: non_neg_integer()
           }}
          | {:error, term()}
  def purchase_correction(purchase_id) do
    open_refunds =
      Ash.Query.filter(FixtureRefund, purchase_id == ^purchase_id and state != :processed)

    processed_refunds =
      Ash.Query.filter(FixtureRefund, purchase_id == ^purchase_id and state == :processed)

    with {:ok, claimed_open?} <-
           open_refunds
           |> Ash.Query.filter(not is_nil(claim_id))
           |> Ash.exists(authorize?: false),
         {:ok, outstanding_sum} <-
           Ash.sum(open_refunds, :amount_minor,
             authorize?: false,
             type: :decimal,
             default: Decimal.new(0)
           ),
         {:ok, outstanding_decimal} <- Decimal.cast(outstanding_sum),
         {:ok, processed?} <- Ash.exists(processed_refunds, authorize?: false) do
      outstanding_minor = Decimal.to_integer(outstanding_decimal)

      status =
        cond do
          claimed_open? -> :unresolved
          outstanding_minor > 0 -> :owed
          processed? -> :processed
          true -> :none
        end

      {:ok, %{status: status, outstanding_minor: outstanding_minor}}
    else
      {:error, _reason} = error -> error
      _ -> @unavailable
    end
  end

  @doc """
  Check for an owed refund whose exact Paystack intent exhausted automatic reads.

  This query requires the Purchase transaction so the result stays aligned with
  the locked operator projection. Calls outside that transaction fail closed.
  """
  @spec exhausted_paystack_work?(Ecto.UUID.t()) ::
          {:ok, boolean()} | {:error, :refund_unavailable}
  def exhausted_paystack_work?(purchase_id) do
    case Ash.DataLayer.in_transaction?(Purchase) do
      true ->
        exhausted_paystack_work_locked(purchase_id)

      _ ->
        @unavailable
    end
  end

  defp exhausted_paystack_work_locked(purchase_id) do
    FixtureRefund
    |> Ash.Query.filter(
      purchase_id == ^purchase_id and state == :owed and
        exists(
          PaystackRefundIntent,
          purchase_id == parent(purchase_id) and reference == parent(reference) and
            reconcile_round == 6 and is_nil(reconcile_after)
        )
    )
    |> Ash.exists(authorize?: false)
    |> case do
      {:ok, exhausted?} -> {:ok, exhausted?}
      _ -> @unavailable
    end
  end

  defp correction_status(processed, open) do
    cond do
      Enum.any?(open, &(not is_nil(&1.claim_id))) -> :unresolved
      open != [] -> :owed
      processed != [] -> :processed
      true -> :none
    end
  end

  defp acknowledge(id) do
    case lock_refund_source(id) do
      {:ok, %{state: :processed, allocation: component, acknowledged_at: nil} = refund, _}
      when component in [:plan, :assessment] ->
        case mutate(refund, :acknowledge, %{acknowledged_at: DateTime.utc_now()}) do
          %FixtureRefund{} = acknowledged ->
            checkpoint(:component_acknowledged)
            acknowledged

          error ->
            error
        end

      {:ok, %{state: :processed, allocation: component} = refund, _}
      when component in [:plan, :assessment] ->
        refund

      _ ->
        @unavailable
    end
  end

  defp update_for_payer(credentials, id, operation) do
    with {:ok, ^id} <- Ecto.UUID.cast(id),
         {:ok, result} <- transact(fn -> authorized_refund(credentials, id, operation) end) do
      {:ok, result}
    else
      _ -> @unavailable
    end
  end

  defp authorized_refund(credentials, id, operation) do
    with {:ok, %FixtureRefund{dispatchable?: true} = refund, purchase} <- lock_refund_source(id),
         {:ok, %{account_id: payer}} <- Identity.authorize_canonical_session(credentials),
         true <- payer == refund.payer_id,
         :ok <- OfferAdmission.current_parties_privacy(purchase) do
      operation.(refund, purchase)
    else
      _ -> @unavailable
    end
  end

  defp lock_refund_source(id) do
    with {:ok, %FixtureRefund{purchase_id: purchase_id}} <-
           Ash.get(FixtureRefund, id, authorize?: false),
         {:ok, %Purchase{} = purchase} <- lock_purchase(purchase_id),
         {:ok, %FixtureRefund{} = current} <-
           FixtureRefund
           |> Ash.Query.filter(id == ^id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
      {:ok, current, purchase}
    else
      _ -> @unavailable
    end
  end

  defp mutate(refund, action, changes) do
    with {:ok, updated} <- Ash.update(refund, changes, action: action, authorize?: false),
         do: updated
  end

  defp checkpoint(stage) do
    :telemetry.execute([:new_you, :commerce, :fixture_refund, :checkpoint], %{count: 1}, %{
      stage: stage
    })
  end

  defp admit(credentials, fields) do
    with {:ok, %Purchase{} = purchase} <- lock_purchase(fields.purchase_id),
         {:ok, %{account_id: payer}} <- Identity.authorize_canonical_session(credentials),
         true <- payer == purchase.payer_id,
         :ok <- OfferAdmission.current_parties_privacy(purchase),
         {:ok, %VerifiedPayment{fixture_receipt_id: receipt_id} = payment}
         when not is_nil(receipt_id) <-
           Ash.get(VerifiedPayment, fields[:payment_id], authorize?: false),
         {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
         true <- authorized_terms?(purchase, payment, terms, fields) do
      establish(purchase, fields, true, fields.scope == :ordinary_assessment_refund_authorization)
    else
      _ -> @unavailable
    end
  end

  # No unclassified assessment claim may escape a known cutoff. Existing
  # committed cases replay/reconcile through their unchanged owner paths,
  # and no sibling/excess or genuine mandatory-remedy classification is added.
  defp new_assessment_commitment_open(purchase, :assessment),
    do: AssessmentAdmissions.ordinary_refund_open_locked(purchase.id)

  defp new_assessment_commitment_open(_, allocation) when allocation in [:plan, :excess], do: :ok

  defp authorized_terms?(
         purchase,
         payment,
         terms,
         %{
           quote_id: quote,
           payer_id: payer,
           recipient_id: recipient,
           transaction_id: transaction,
           amount_minor: amount,
           allocation: allocation,
           currency: "ZAR"
         }
       ) do
    purchase.quote_id == quote and purchase.payer_id == payer and
      purchase.recipient_id == recipient and payment.purchase_id == purchase.id and
      payment.fixture_transaction_id == transaction and
      is_integer(amount) and amount > 0 and
      allocation_minor(purchase, payment, terms, allocation) == amount
  end

  defp authorized_terms?(_, _, _, _), do: false

  # Staff decisions bind the same refund fields as payer-authorised requests.
  # Under the purchase lock, a new component request cannot pass an existing
  # claim or unresolved competing dispute. Excess recognises the existing claim.
  def staff_binding_locked(purchase, %{
        payment_id: payment_id,
        allocation: allocation,
        amount_minor: amount
      }) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %VerifiedPayment{} = payment} <-
           Ash.get(VerifiedPayment, payment_id, authorize?: false),
         {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
         {:ok, fields} <- staff_fields(purchase, payment, terms, allocation, amount),
         {:ok, true} <- FixtureDisputes.refund_clear?(payment.id),
         {:ok, existing} <- read_allocation(payment.id, allocation),
         true <- eligible_staff_refund?(allocation, existing, fields),
         {:ok, %{status: status}} <- payment_correction(payment.id),
         true <- status != :unresolved do
      {:ok, fields, terms, existing}
    else
      _ -> @unavailable
    end
  end

  defp staff_fields(purchase, %{provider_receipt_id: id} = payment, _, allocation, amount)
       when is_binary(id) do
    with {:ok, %{purchase_id: purchase_id, amount_minor: ^amount} = source, _} <-
           PaystackRefundSource.bound_locked(payment.id, allocation),
         true <- purchase_id == purchase.id do
      {:ok, Map.put(source, :scope, :hosted_refund_authorization)}
    else
      _ -> @unavailable
    end
  end

  defp staff_fields(purchase, %{fixture_receipt_id: id} = payment, terms, allocation, amount)
       when is_binary(id) do
    fields = %{
      scope: :hosted_refund_authorization,
      purchase_id: purchase.id,
      quote_id: purchase.quote_id,
      payment_id: payment.id,
      payer_id: purchase.payer_id,
      recipient_id: purchase.recipient_id,
      transaction_id: payment.fixture_transaction_id,
      currency: purchase.currency,
      allocation: allocation,
      amount_minor: amount
    }

    if authorized_terms?(purchase, payment, terms, fields), do: {:ok, fields}, else: @unavailable
  end

  defp staff_fields(_, _, _, _, _), do: @unavailable

  def approved_paystack_refund_locked(%{allocation: :excess} = source),
    do: NewYou.Commerce.PaystackExcess.owned_refund_locked(source)

  def approved_paystack_refund_locked(source) do
    scope = Map.put(source, :scope, :hosted_refund_authorization)
    fingerprint = HostedDispatch.source_digest(scope)

    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %FixtureRefund{dispatchable?: false, fingerprint: ^fingerprint} = refund} <-
           read_allocation(source.payment_id, source.allocation),
         {:ok, %FixtureCommercialDecision{} = decision} <-
           FixtureCommercialDecision
           |> Ash.Query.filter(
             refund_id == ^refund.id and state == :applied and
               purchase_id == ^source.purchase_id and payment_id == ^source.payment_id and
               allocation == ^source.allocation and amount_minor == ^source.amount_minor
           )
           |> Ash.read_one(authorize?: false) do
      {:ok, refund, decision.binding}
    else
      _ -> @unavailable
    end
  end

  def settle_approved_paystack_locked(evidence_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %PaystackRefundReceipt{status: :processed, source: :reconciliation} = evidence} <-
           Ash.get(PaystackRefundReceipt, evidence_id, authorize?: false),
         {:ok, %PaystackRefundIntent{} = snapshot} <-
           Ash.get(PaystackRefundIntent, evidence.intent_id, authorize?: false),
         {:ok, source, _} <-
           PaystackRefundSource.bound_locked(snapshot.payment_id, snapshot.allocation),
         {:ok, %PaystackRefundIntent{} = intent} <-
           PaystackRefundIntent
           |> Ash.Query.filter(id == ^snapshot.id and not is_nil(claim_id))
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         true <- Map.take(intent, Map.keys(source)) == source do
      apply_paystack_evidence(source, intent, evidence)
    else
      _ -> @unavailable
    end
  end

  defp apply_paystack_evidence(source, intent, evidence) do
    with {:ok, %{reference: reference} = refund, binding} <-
           approved_paystack_refund_locked(source),
         true <- reference == intent.reference and binding == intent.authority_digest,
         :ok <- paystack_settlement_clear(refund.payment_id),
         {:ok, false} <-
           PaystackRefundReceipt
           |> Ash.Query.filter(
             intent_id == ^intent.id and
               (provider_refund_id != ^evidence.provider_refund_id or status == :failed)
           )
           |> Ash.exists(authorize?: false),
         {:ok, false} <-
           PaystackRefundUnresolvedObservation.conflicting_identity?(
             intent.id,
             evidence.provider_refund_id
           ) do
      settle_retained_paystack(refund, evidence.id)
    else
      {:blocked, :competing_dispute} = blocked -> blocked
      _ -> @unavailable
    end
  end

  defp paystack_settlement_clear(payment_id) do
    case FixtureDisputes.refund_clear?(payment_id) do
      {:ok, true} -> :ok
      {:ok, false} -> {:blocked, :competing_dispute}
      error -> error
    end
  end

  defp settle_retained_paystack(%FixtureRefund{state: :processed}, _), do: :ok

  defp settle_retained_paystack(%FixtureRefund{state: :owed} = refund, evidence_id) do
    with {:ok, %PaystackRefundReceipt{status: :processed} = evidence} <-
           Ash.get(PaystackRefundReceipt, evidence_id, authorize?: false),
         {:ok, %FixtureRefund{state: :owed} = current_refund} <-
           FixtureRefund
           |> Ash.Query.filter(id == ^refund.id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         :ok <- paystack_settlement_clear(refund.payment_id),
         {:ok, _} <-
           Ash.update(
             current_refund,
             %{
               paystack_processed_receipt_id: evidence.id,
               processed_at: DateTime.utc_now()
             },
             action: :satisfy_paystack,
             authorize?: false
           ) do
      :ok
    else
      _ -> @unavailable
    end
  end

  defp eligible_staff_refund?(:excess, %FixtureRefund{state: :owed} = existing, fields),
    do: existing.fingerprint == HostedDispatch.source_digest(fields)

  defp eligible_staff_refund?(allocation, nil, _) when allocation in [:assessment, :plan],
    do: true

  defp eligible_staff_refund?(_, _, _), do: false

  def commit_staff_refund_locked(purchase, request) do
    ordinary? = request.allocation == :assessment and request.reason == :unused_component

    with {:ok, fields, _, existing} <- staff_binding_locked(purchase, request),
         :ok <- new_assessment_commitment_open(purchase, request.allocation),
         %FixtureRefund{} = refund <- existing || establish(purchase, fields, false, ordinary?) do
      {:ok, refund}
    else
      _ -> @unavailable
    end
  end

  defp allocation_minor(purchase, %{collection_kind: :excess}, _terms, :excess),
    do: purchase.amount_minor

  defp allocation_minor(_, %{collection_kind: :primary}, terms, allocation),
    do: OfferAdmission.accepted_component_minor(terms, allocation)

  defp allocation_minor(_, _, _, _), do: nil

  defp establish(purchase, fields, dispatchable? \\ true, ordinary? \\ false) do
    fingerprint = HostedDispatch.source_digest(fields)

    case read_allocation(fields.payment_id, fields.allocation) do
      {:ok, nil} ->
        with :ok <- new_assessment_commitment_open(purchase, fields.allocation),
             {:ok, admitted} <- admitted_minor(fields.payment_id),
             true <- admitted + fields.amount_minor <= purchase.amount_minor,
             {:ok, refund} <- create_request(fields, fingerprint, dispatchable?, ordinary?) do
          refund
        else
          _ -> @unavailable
        end

      {:ok, %FixtureRefund{fingerprint: ^fingerprint, ordinary_assessment?: ^ordinary?} = refund} ->
        refund

      _ ->
        @unavailable
    end
  end

  defp read_allocation(payment_id, allocation) do
    FixtureRefund
    |> Ash.Query.filter(payment_id == ^payment_id and allocation == ^allocation)
    |> Ash.read_one(authorize?: false)
  end

  defp admitted_minor(payment_id) do
    FixtureRefund
    |> Ash.Query.filter(payment_id == ^payment_id)
    |> Ash.sum(:amount_minor, authorize?: false, default: 0)
  end

  defp create_request(fields, fingerprint, dispatchable?, ordinary?) do
    attrs =
      fields
      |> Map.drop([:scope, :recipient_id])
      |> Map.merge(%{
        fingerprint: fingerprint,
        dispatchable?: dispatchable?,
        ordinary_assessment?: ordinary?,
        reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
      })

    Ash.create(FixtureRefund, attrs, action: :establish, authorize?: false)
  end
end
