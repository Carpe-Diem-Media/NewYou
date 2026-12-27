defmodule NewYou.Commerce.FixtureCommercialCases do
  @moduledoc false

  alias NewYou.{Audit, Entitlements, Identity}
  alias NewYou.Commerce.{FixtureCommercialDecisions, FixtureCorrectionSource, FixtureRefunds}

  alias NewYou.Commerce.{
    FixtureDispute,
    FixtureDisputeReceipt,
    HostedDispatch,
    OfferAdmission,
    PaystackDisputeCase,
    PaystackDisputeReceipt,
    PaystackRefundDispatch,
    PaystackRefundIntent,
    PaystackRefundReceipt,
    PaymentConsequence
  }

  alias NewYou.Commerce.{FixtureRefund, Purchase, VerifiedPayment}
  alias NewYou.Identity.FixtureCommercialGrants
  alias NewYou.Privacy.FixtureCommercialPurposes

  require Ash.Query

  # Ash.transact turns a returned rollback reason into an opaque error, so an
  # authorized read that must roll back raises this to keep the reason as data.
  defmodule PayerReadRolledBack do
    @moduledoc false
    defexception [:reason]

    @impl true
    def message(%{reason: reason}), do: "payer refund read rolled back: #{inspect(reason)}"
  end

  @unavailable {:error, :commercial_case_unavailable}
  @case_projection_limit 25

  @doc "Read the payer's qualified component refunds under the purchase lock."
  @spec read_payer_refunds(map(), term()) ::
          {:ok, [map()]}
          | {:error,
             :refund_history_not_disclosed
             | :refund_history_unproven
             | :refund_history_unavailable}
  def read_payer_refunds(credentials, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         false <- Ash.DataLayer.in_transaction?(Purchase) do
      credentials
      |> payer_read(id)
      |> payer_read_result(credentials, id)
    else
      _ -> {:error, :refund_history_unproven}
    end
  end

  # Denials write nothing, so their outcome commits as data. An authorized read
  # that cannot complete raises instead, so Ecto rolls back its disclosure write.
  defp payer_read(credentials, id) do
    FixtureCorrectionSource.transact(fn -> payer_refunds_locked(credentials, id) end)
  rescue
    error in PayerReadRolledBack -> {:error, error.reason}
  end

  # Ash.transact wraps the operation's value in {:ok, _}, so a read is
  # {:ok, {:ok, lines}} and a denial is {:ok, {:denied, reason}}.
  defp payer_read_result({:ok, {:ok, lines}}, _credentials, _id), do: {:ok, lines}

  defp payer_read_result({:ok, {:denied, :foreign}}, credentials, id) do
    Audit.FixtureCommercialDenials.record(credentials, id, nil, :read, "payer")
    {:error, :refund_history_not_disclosed}
  end

  defp payer_read_result({:ok, {:denied, reason}}, _credentials, _id)
       when reason in [:refund_history_not_disclosed, :refund_history_unproven],
       do: {:error, reason}

  defp payer_read_result({:error, :refund_history_unavailable}, _credentials, _id),
    do: {:error, :refund_history_unavailable}

  # A transaction that fails to commit withholds the history as unproven.
  defp payer_read_result(_, _credentials, _id), do: {:error, :refund_history_unproven}

  defp payer_refunds_locked(credentials, id) do
    case lock_payer_purchase(id) do
      {:ok, %Purchase{} = purchase} -> authorize_payer_read(credentials, purchase)
      {:ok, nil} -> {:denied, :foreign}
      _ -> {:denied, :refund_history_unproven}
    end
  end

  # TEST seam: the purchase lock fails before any authorization is established.
  defp lock_payer_purchase(id) do
    if Process.get({__MODULE__, :payer_lock_fault}),
      do: {:error, :lock_fault},
      else: FixtureCorrectionSource.lock_purchase(id)
  end

  # The recheck runs under the lock, so a session revoked since the caller's
  # check is denied here rather than served from an earlier authorization.
  defp authorize_payer_read(credentials, purchase) do
    case Identity.authorize_canonical_session(credentials) do
      {:ok, %{account_id: account}}
      when account == purchase.payer_id and account == purchase.recipient_id ->
        payer_refunds_authorized(purchase)

      {:ok, %{account_id: account}}
      when account == purchase.payer_id or account == purchase.recipient_id ->
        {:denied, :refund_history_not_disclosed}

      {:ok, _} ->
        {:denied, :foreign}

      {:error, _} ->
        {:denied, :refund_history_not_disclosed}
    end
  end

  defp payer_refunds_authorized(purchase) do
    case OfferAdmission.accepted_terms(purchase) do
      {:ok, %{product: :bundle} = terms} -> payer_refunds_for_bundle(purchase, terms)
      {:ok, _} -> {:denied, :refund_history_not_disclosed}
      _ -> {:denied, :refund_history_unproven}
    end
  end

  # A failed Privacy or commercial-purpose check means the caller is not authorized,
  # so the read denies without disclosure and writes no evidence. Only failures
  # after authorization are financial qualification or disclosure faults, which
  # roll back to the approved unavailable line.
  defp payer_refunds_for_bundle(purchase, terms) do
    with :ok <- authorize_refund_disclosure(purchase) do
      disclose_payer_refunds(purchase, terms)
    end
  end

  defp authorize_refund_disclosure(purchase) do
    with :ok <- OfferAdmission.current_parties_privacy(purchase),
         :ok <- FixtureCommercialPurposes.require_current_locked(purchase.payer_id, purchase.id) do
      :ok
    else
      _ -> {:denied, :refund_history_not_disclosed}
    end
  end

  defp disclose_payer_refunds(purchase, terms) do
    with {:ok, %VerifiedPayment{} = payment} <- primary_payment(purchase.id),
         :ok <- current_operator_case_source(purchase, payment),
         {:ok, lines} <- FixtureRefunds.payer_component_refunds_locked(purchase, payment, terms),
         {:ok, _} <- record_payer_disclosure(purchase) do
      {:ok, lines}
    else
      _ -> rolled_back(:refund_history_unavailable)
    end
  end

  defp rolled_back(reason), do: raise(PayerReadRolledBack, reason: reason)

  # A proof can fail the read after the disclosure write, so the rollback must
  # withhold the history and leave no disclosure evidence.
  defp record_payer_disclosure(purchase) do
    with {:ok, _} = written <- record_disclosure(purchase, purchase.payer_id, nil, :payer) do
      if Process.get({__MODULE__, :refund_read_fault}),
        do: {:error, :disclosure_evidence_fault},
        else: written
    end
  end

  def read(credentials, id, view), do: read(credentials, id, view, :any, %{})

  @doc "Read one Finance or Support operator case with an allowlisted source projection."
  @spec read_operator(map(), Ecto.UUID.t(), {:finance | :support, Ecto.UUID.t()}) ::
          {:ok, map()} | {:error, :commercial_case_unavailable}
  @spec read_operator(map(), Ecto.UUID.t(), {:finance | :support, Ecto.UUID.t()}, map()) ::
          {:ok, map()} | {:error, :commercial_case_unavailable}
  # `listing` selects the open-decision page and the decision to keep in view.
  def read_operator(credentials, id, view, listing \\ %{})

  def read_operator(credentials, id, {role, _} = view, listing)
      when role in [:finance, :support] and is_map(listing) do
    # A proof can make this read raise after an owner commit, the way a lost
    # connection would, to show the page still acknowledges the commit.
    if Process.get({__MODULE__, :read_fault}), do: raise("fixture operator read fault")
    read(credentials, id, view, :operator, listing)
  end

  def read_operator(credentials, id, _view, _listing),
    do: read(credentials, id, nil, :local_fixture, %{})

  defp read(credentials, id, view, source, listing) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         false <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, {:ok, result}} <-
           FixtureCorrectionSource.transact(fn ->
             read_locked(credentials, id, view, {source, listing})
           end) do
      {:ok, result}
    else
      _ ->
        {attempted_view, attempted_grant} = attempted_view(view)

        Audit.FixtureCommercialDenials.record(
          credentials,
          id,
          attempted_grant,
          :read,
          attempted_view
        )

        @unavailable
    end
  end

  defp attempted_view({view, grant}) when view in [:finance, :support],
    do: {Atom.to_string(view), grant}

  defp attempted_view(view) when view in [:payer, :recipient], do: {Atom.to_string(view), nil}
  defp attempted_view(_), do: {nil, nil}

  defp read_locked(credentials, id, view, {source, listing}) do
    with {:ok, %Purchase{} = purchase} <- FixtureCorrectionSource.lock_purchase(id),
         {:ok, role, actor, grant} <- authorize_view_locked(credentials, purchase, view),
         :ok <- OfferAdmission.current_parties_privacy(purchase),
         :ok <- FixtureCommercialPurposes.require_current_locked(purchase.payer_id, purchase.id),
         {:ok, terms} <- OfferAdmission.accepted_terms(purchase),
         {:ok, payment} <- primary_payment(purchase.id),
         {:ok, source_kind} <- supported_source(source, purchase, terms, payment),
         {:ok, status} <- payment_status(purchase, payment),
         {:ok, correction} <- FixtureRefunds.purchase_correction(purchase.id),
         {:ok, right_projection} <-
           commercial_right_projection(
             source,
             source_kind,
             role,
             purchase.id,
             purchase.recipient_id,
             Map.keys(terms.components)
           ),
         {:ok, details} <-
           role_details(role, {source, listing}, purchase, correction, payment, source_kind),
         {:ok, dispute_status} <- dispute_status(role, payment, source_kind, source),
         {:ok, consequence_status} <- consequence_status(role, payment, source_kind),
         {:ok, _} <- record_disclosure(purchase, actor, grant, role) do
      projection =
        project(
          role,
          purchase,
          terms,
          payment,
          status,
          correction.status,
          right_projection.rights
        )

      projection =
        projection
        |> Map.merge(details)
        |> Map.merge(dispute_status)
        |> Map.merge(consequence_status)

      projection =
        if source == :operator and source_kind == :paystack and role in [:finance, :support],
          do: Map.put(projection, :stored_right_status, right_projection.stored_rights),
          else: projection

      projection =
        if Map.has_key?(projection, :dispute_match) do
          Map.merge(projection, %{
            price_version: purchase.price_version,
            disclosure_id: terms.disclosure_id,
            accepted_at: purchase.accepted_at,
            verified_at: payment.verified_at
          })
        else
          projection
        end

      if source == :operator do
        {:ok,
         projection
         |> Map.put(:operator_mutation_allowed?, source_kind == :local_fixture)
         |> Map.put(:operator_provider_backed?, source_kind == :paystack)}
      else
        {:ok, projection}
      end
    else
      _ -> @unavailable
    end
  end

  defp authorize_view_locked(credentials, purchase, {role, grant_id})
       when role in [:support, :finance] do
    scope = if role == :support, do: :support_commercial_read, else: :finance_inspect

    with {:ok, %{actor: %{id: actor}, grant: %{id: grant}}} <-
           FixtureCommercialGrants.authorize_locked(
             credentials,
             grant_id,
             purchase.payer_id,
             purchase.id,
             scope,
             [purchase.recipient_id]
           ) do
      {:ok, role, actor, grant}
    end
  end

  defp authorize_view_locked(credentials, purchase, role) when role in [:payer, :recipient] do
    party = if role == :payer, do: purchase.payer_id, else: purchase.recipient_id

    case Identity.authorize_canonical_session(credentials) do
      {:ok, %{account_id: ^party}} -> {:ok, role, party, nil}
      _ -> @unavailable
    end
  end

  defp authorize_view_locked(_, _, _), do: @unavailable

  defp primary_payment(id) do
    VerifiedPayment
    |> Ash.Query.filter(purchase_id == ^id and collection_kind == :primary)
    |> Ash.read_one(authorize?: false)
  end

  @doc "Allow a browser mutation only for the current bound local TEST fixture payment."
  @spec operator_mutation_allowed_locked(Purchase.t(), Ecto.UUID.t() | nil) ::
          :ok | {:error, :commercial_case_unavailable}
  def operator_mutation_allowed_locked(%Purchase{id: purchase_id}, expected_payment_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %Purchase{} = purchase} <- FixtureCorrectionSource.lock_purchase(purchase_id),
         {:ok, %VerifiedPayment{collection_kind: :primary} = payment} <-
           primary_payment(purchase_id),
         :ok <- current_operator_case_source(purchase, payment),
         :ok <- local_decision_payment_source(purchase, payment, expected_payment_id) do
      :ok
    else
      _ -> @unavailable
    end
  end

  def operator_mutation_allowed_locked(_, _), do: @unavailable

  defp current_operator_case_source(_purchase, %VerifiedPayment{provider_receipt_id: id})
       when is_binary(id) do
    @unavailable
  end

  defp current_operator_case_source(
         purchase,
         %VerifiedPayment{
           fixture_receipt_id: receipt_id,
           fixture_transaction_id: transaction_id,
           provider_receipt_id: nil,
           collection_kind: :primary
         }
       )
       when is_binary(receipt_id) and is_binary(transaction_id) do
    with {:ok, dispatch_reference} <- valid_local_dispatch?(purchase),
         {:ok,
          %NewYou.Commerce.HostedPaymentReceipt{
            provider: :paystack,
            integration: :local_fixture,
            environment: :test,
            reference: reference,
            transaction_id: ^transaction_id,
            amount_minor: amount_minor,
            currency: currency,
            outcome: :succeeded,
            classification: :applied,
            state: :qualified
          } = receipt} <-
           Ash.get(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false) do
      if reference == dispatch_reference and amount_minor == purchase.amount_minor and
           currency == purchase.currency and valid_local_receipt_reference?(receipt),
         do: :ok,
         else: @unavailable
    else
      _ -> @unavailable
    end
  end

  defp current_operator_case_source(_, _), do: @unavailable

  defp commercial_right_projection(
         :operator,
         :paystack,
         role,
         purchase_id,
         recipient_id,
         components
       )
       when role in [:finance, :support],
       do:
         Entitlements.fixture_commercial_operator_right_status_locked(
           purchase_id,
           recipient_id,
           components
         )

  defp commercial_right_projection(
         _source,
         _source_kind,
         _role,
         purchase_id,
         recipient_id,
         components
       ),
       do:
         Entitlements.fixture_commercial_right_status_locked(
           purchase_id,
           recipient_id,
           components
         )

  defp local_decision_payment_source(_purchase, primary, primary_id)
       when is_binary(primary_id) and primary.id == primary_id,
       do: :ok

  defp local_decision_payment_source(purchase, _primary, payment_id) when is_binary(payment_id) do
    with {:ok,
          %VerifiedPayment{
            purchase_id: purchase_id,
            collection_kind: :excess,
            fixture_receipt_id: receipt_id,
            fixture_transaction_id: transaction_id,
            provider_receipt_id: nil
          }}
         when purchase_id == purchase.id and is_binary(receipt_id) and
                is_binary(transaction_id) <-
           Ash.get(VerifiedPayment, payment_id, authorize?: false),
         {:ok, dispatch_reference} <- valid_local_dispatch?(purchase),
         {:ok,
          %NewYou.Commerce.HostedPaymentReceipt{
            provider: :paystack,
            integration: :local_fixture,
            environment: :test,
            source: :webhook,
            requested_reference: nil,
            reference: ^dispatch_reference,
            transaction_id: ^transaction_id,
            amount_minor: amount_minor,
            currency: currency,
            outcome: :excess,
            classification: :excess_recorded,
            state: :qualified
          }}
         when amount_minor == purchase.amount_minor and currency == purchase.currency <-
           Ash.get(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false) do
      :ok
    else
      _ -> @unavailable
    end
  end

  defp local_decision_payment_source(_, _, _), do: @unavailable

  defp valid_local_dispatch?(purchase) do
    with %{attempt_id: attempt_id} = snapshot when is_binary(attempt_id) <-
           OfferAdmission.bound_snapshot(purchase),
         source_digest = HostedDispatch.source_digest(snapshot),
         {:ok,
          %HostedDispatch{
            provider: :paystack,
            integration: :local_fixture,
            environment: :test,
            channel: :card,
            reference: reference,
            source_digest: digest,
            claim_id: claim_id
          }}
         when is_binary(reference) and is_binary(claim_id) and
                digest == source_digest <-
           Ash.get(HostedDispatch, attempt_id, authorize?: false) do
      {:ok, reference}
    else
      _ -> @unavailable
    end
  end

  defp valid_local_receipt_reference?(%{
         source: :verify,
         requested_reference: reference,
         reference: reference
       })
       when is_binary(reference),
       do: true

  defp valid_local_receipt_reference?(%{source: :webhook, requested_reference: nil}), do: true
  defp valid_local_receipt_reference?(%{source: :discovery, requested_reference: nil}), do: true
  defp valid_local_receipt_reference?(_), do: false

  defp supported_source(:local_fixture, _purchase, _terms, %VerifiedPayment{
         provider_receipt_id: id
       })
       when is_binary(id),
       do: @unavailable

  defp supported_source(
         :operator,
         purchase,
         %{product: :plan, components: %{plan: _} = components},
         %VerifiedPayment{provider_receipt_id: id} = payment
       )
       when is_binary(id) and map_size(components) == 1 do
    case NewYou.Commerce.PaystackRefundSource.bound_locked(payment.id, :plan) do
      {:ok, %{purchase_id: purchase_id}, _} when purchase_id == purchase.id -> {:ok, :paystack}
      _ -> @unavailable
    end
  end

  defp supported_source(:operator, _purchase, _terms, %VerifiedPayment{provider_receipt_id: id})
       when is_binary(id),
       do: @unavailable

  defp supported_source(
         :operator,
         purchase,
         _terms,
         %VerifiedPayment{collection_kind: :primary, provider_receipt_id: nil} = payment
       ) do
    case current_operator_case_source(purchase, payment) do
      :ok -> {:ok, :local_fixture}
      _ -> @unavailable
    end
  end

  defp supported_source(:operator, _purchase, _terms, nil), do: {:ok, :unpaid_local}

  defp supported_source(:local_fixture, _purchase, _terms, _), do: {:ok, :local_fixture}

  defp supported_source(
         :any,
         purchase,
         _terms,
         %VerifiedPayment{provider_receipt_id: id} = payment
       )
       when is_binary(id) do
    case NewYou.Commerce.PaystackRefundSource.bound_locked(payment.id, :plan) do
      {:ok, %{purchase_id: purchase_id}, _} when purchase_id == purchase.id -> {:ok, :paystack}
      _ -> @unavailable
    end
  end

  defp supported_source(_, _, _, _), do: {:ok, :local_fixture}

  defp payment_status(_purchase, %VerifiedPayment{provider_receipt_id: nil}), do: {:ok, :verified}

  defp payment_status(purchase, %VerifiedPayment{provider_receipt_id: id} = payment)
       when is_binary(id) do
    case NewYou.Commerce.PaystackRefundSource.bound_locked(payment.id, :plan) do
      {:ok, %{purchase_id: purchase_id}, _} when purchase_id == purchase.id -> {:ok, :verified}
      _ -> @unavailable
    end
  end

  defp payment_status(purchase, nil) do
    case Ash.get(HostedDispatch, purchase.attempt_id, authorize?: false, error?: false) do
      {:ok, nil} -> {:ok, :accepted}
      {:ok, %{integration: :local_fixture}} -> {:ok, :pending}
      _ -> @unavailable
    end
  end

  defp payment_status(_, _), do: @unavailable

  defp project(:recipient, purchase, terms, _, _, _, rights) do
    %{case_reference: purchase.id, components: component_labels(terms), right_status: rights}
  end

  defp project(role, purchase, terms, payment, status, correction, rights) do
    common = %{
      case_reference: purchase.id,
      product: terms.product,
      components: component_labels(terms),
      commercial_status: status,
      correction_status: correction
    }

    case role do
      :support ->
        Map.put(common, :right_status, rights)

      :payer ->
        Map.merge(common, Map.take(terms, [:amount_minor, :currency, :allocation_version]))
        |> Map.put(:accepted_allocation, terms.components)

      :finance ->
        Map.merge(common, %{
          right_status: rights,
          payer_id: purchase.payer_id,
          recipient_id: purchase.recipient_id,
          payment_id: payment && payment.id,
          amount_minor: terms.amount_minor,
          currency: terms.currency,
          accepted_allocation: terms.components,
          allocation_version: terms.allocation_version
        })
    end
  end

  defp component_labels(terms), do: Enum.sort(Map.keys(terms.components))

  defp role_details(:finance, source, purchase, correction, payment, source_kind) do
    with {:ok, decisions} <- decisions(source, purchase.id),
         {:ok, exhausted?} <- FixtureRefunds.exhausted_paystack_work?(purchase.id),
         {:ok, source_details} <- source_finance_details(source_kind, purchase, payment) do
      details = Map.put(decisions, :outstanding_amount_minor, correction.outstanding_minor)
      details = Map.merge(details, source_details)

      {:ok,
       if(exhausted?,
         do: Map.put(details, :refund_recovery, :automatic_reads_exhausted),
         else: details
       )}
    end
  end

  defp role_details(
         :support,
         _source,
         _purchase,
         _correction,
         %VerifiedPayment{} = payment,
         :paystack
       ) do
    with {:ok, refund} <- FixtureRefunds.payment_correction(payment.id),
         {:ok, evidence} <- paystack_refund_evidence_status(payment.id, refund.status) do
      {:ok,
       %{
         primary_refund_status: refund.status,
         primary_refund_evidence_status: evidence.status,
         primary_refund_evidence_integrity_status: evidence.integrity_status
       }}
    end
  end

  defp role_details(_, _, _, _, _, _), do: {:ok, %{}}

  # The operator page lists every open decision so competing proposals stay
  # actionable. The shared Finance projection keeps its latest-decision shape.
  defp decisions({source, listing}, id) when source in [:local_fixture, :operator],
    do: FixtureCommercialDecisions.listed_locked(id, listing)

  defp decisions(_, id) do
    with {:ok, latest} <- FixtureCommercialDecisions.latest_locked(id),
         do: {:ok, %{latest_decision: latest}}
  end

  defp source_finance_details(:paystack, purchase, %VerifiedPayment{} = payment) do
    with {:ok, primary, _} <- NewYou.Commerce.PaystackRefundSource.bound_locked(payment.id, :plan),
         true <- primary.purchase_id == purchase.id,
         {:ok, primary_refund} <- refund_projection(payment.id),
         {:ok, excess} <- verified_excess(purchase.id) do
      {:ok,
       %{
         primary_collection_amount_minor: primary.amount_minor,
         primary_refund_status: primary_refund.status,
         primary_refund_evidence_status: primary_refund.evidence_status,
         primary_refund_evidence_integrity_status: primary_refund.evidence_integrity_status,
         primary_outstanding_amount_minor: primary_refund.outstanding_amount_minor,
         additional_collection_status: excess.status,
         additional_collection_display_status: excess.display_status,
         additional_collection_evidence_status: excess.evidence_status,
         additional_collection_amount_minor: excess.amount_minor,
         additional_refund_status: excess.refund_status,
         additional_refund_evidence_status: excess.refund_evidence_status,
         additional_refund_evidence_integrity_status: excess.refund_evidence_integrity_status,
         additional_outstanding_amount_minor: excess.outstanding_amount_minor
       }}
    else
      _ -> @unavailable
    end
  end

  defp source_finance_details(_, _, _), do: {:ok, %{}}

  defp refund_projection(payment_id) do
    with {:ok, correction} <- FixtureRefunds.payment_correction(payment_id),
         {:ok, evidence} <- paystack_refund_evidence_status(payment_id, correction.status),
         {:ok, rows} <-
           Ash.Query.filter(FixtureRefund, payment_id == ^payment_id)
           |> Ash.Query.select([:state, :amount_minor])
           |> Ash.Query.limit(@case_projection_limit + 1)
           |> Ash.read(authorize?: false) do
      overflow? = length(rows) > @case_projection_limit
      rows = Enum.take(rows, @case_projection_limit)

      {:ok,
       %{
         status: correction.status,
         evidence_status:
           if(correction.status == :processed,
             do: :processed,
             else: overflow_status(overflow?, evidence.status)
           ),
         evidence_integrity_status:
           if(correction.status == :processed,
             do: evidence.integrity_status,
             else: overflow_status(overflow?, evidence.integrity_status)
           ),
         outstanding_amount_minor: if(overflow?, do: nil, else: outstanding_amount(rows))
       }}
    end
  end

  defp overflow_status(true, _), do: :unresolved
  defp overflow_status(false, status), do: status

  defp outstanding_amount(rows),
    do: rows |> Enum.reject(&(&1.state == :processed)) |> Enum.sum_by(& &1.amount_minor)

  defp paystack_refund_evidence_status(payment_id, obligation_status) do
    query =
      Ash.Query.filter(PaystackRefundIntent, payment_id == ^payment_id)
      |> Ash.Query.limit(@case_projection_limit + 1)

    with {:ok, intents} <- Ash.read(query, authorize?: false) do
      cond do
        length(intents) > @case_projection_limit ->
          {:ok, %{status: committed_status(obligation_status), integrity_status: :inconclusive}}

        obligation_status == :processed ->
          processed_paystack_refund_evidence(payment_id, intents)

        intents == [] ->
          {:ok, %{status: nil, integrity_status: nil}}

        true ->
          unresolved_paystack_refund_evidence(intents)
      end
    end
  end

  defp processed_paystack_refund_evidence(payment_id, intents) do
    with {:ok, integrity_status} <- processed_refund_integrity_status(payment_id, intents),
         do: {:ok, %{status: :processed, integrity_status: integrity_status}}
  end

  defp unresolved_paystack_refund_evidence(intents) do
    evidence = Enum.map(intents, &paystack_refund_intent_status/1)
    statuses = Enum.map(evidence, &elem(&1, 0))

    {:ok,
     %{
       status: combined_refund_evidence_status(statuses),
       integrity_status: refund_evidence_integrity_status(evidence)
     }}
  end

  defp refund_evidence_integrity_status(evidence) do
    if :inconclusive in Enum.map(evidence, &elem(&1, 1)), do: :inconclusive
  end

  defp committed_status(:processed), do: :processed
  defp committed_status(_), do: :unresolved

  defp processed_refund_integrity_status(payment_id, intents) do
    settlements =
      FixtureRefund
      |> Ash.Query.filter(
        payment_id == ^payment_id and state == :processed and
          not is_nil(paystack_processed_receipt_id)
      )
      |> Ash.Query.select([:paystack_processed_receipt_id])
      |> Ash.Query.limit(@case_projection_limit + 1)

    with {:ok, settlements} <- Ash.read(settlements, authorize?: false),
         false <- length(settlements) > @case_projection_limit,
         receipt_ids = Enum.map(settlements, & &1.paystack_processed_receipt_id),
         {:ok, receipts} <- processed_settlement_receipts(receipt_ids),
         true <- length(receipts) == length(settlements) do
      statuses = Enum.map(intents, &processed_intent_evidence_status(&1, receipts))

      cond do
        :conflicting in statuses -> {:ok, :conflicting}
        statuses == [] or :inconclusive in statuses -> {:ok, :inconclusive}
        true -> {:ok, nil}
      end
    else
      _ -> {:ok, :inconclusive}
    end
  end

  defp processed_intent_evidence_status(intent, receipts) do
    case Enum.find(receipts, &(&1.intent_id == intent.id)) do
      %{id: receipt_id} -> committed_intent_evidence_status(intent, receipt_id)
      nil -> :inconclusive
    end
  end

  defp processed_settlement_receipts([]), do: {:ok, []}

  defp processed_settlement_receipts(receipt_ids) do
    PaystackRefundReceipt
    |> Ash.Query.filter(id in ^receipt_ids)
    |> Ash.Query.select([:id, :intent_id])
    |> Ash.Query.limit(@case_projection_limit + 1)
    |> Ash.read(authorize?: false)
  end

  defp committed_intent_evidence_status(intent, receipt_id) do
    with {:ok, source, _purchase} <-
           NewYou.Commerce.PaystackRefundSource.bound_locked(intent.payment_id, intent.allocation),
         true <- Map.take(intent, Map.keys(source)) == source,
         {:ok, conflict?} <-
           PaystackRefundDispatch.committed_receipt_conflict?(intent.id, receipt_id) do
      case conflict? do
        true -> :conflicting
        false -> :consistent
        :inconclusive -> :inconclusive
      end
    else
      _ -> :inconclusive
    end
  end

  defp paystack_refund_intent_status(intent) do
    with {:ok, source, _purchase} <-
           NewYou.Commerce.PaystackRefundSource.bound_locked(intent.payment_id, intent.allocation),
         true <- Map.take(intent, Map.keys(source)) == source,
         {:ok, has_receipts?} <-
           PaystackRefundReceipt
           |> Ash.Query.filter(intent_id == ^intent.id)
           |> Ash.exists(authorize?: false) do
      if intent.state == :owed and is_nil(intent.claim_id) and not has_receipts?,
        do: {:owed, nil},
        else: {:unresolved, :inconclusive}
    else
      _ -> {:unresolved, :inconclusive}
    end
  end

  defp combined_refund_evidence_status(statuses) do
    cond do
      :unresolved in statuses -> :unresolved
      :owed in statuses -> :owed
      :processed in statuses -> :processed
      Enum.all?(statuses, &is_nil/1) -> nil
      true -> :unresolved
    end
  end

  defp verified_excess(purchase_id) do
    query =
      Ash.Query.filter(
        VerifiedPayment,
        purchase_id == ^purchase_id and collection_kind == :excess
      )
      |> Ash.Query.limit(@case_projection_limit + 1)

    case Ash.read(query, authorize?: false) do
      {:ok, []} -> {:ok, no_additional_collection_projection()}
      {:ok, payments} -> summarize_verified_excess(payments)
      error -> error
    end
  end

  defp summarize_verified_excess(payments) do
    candidates = Enum.map(payments, &verified_excess_source/1)

    cond do
      length(payments) > @case_projection_limit ->
        unresolved_excess_projection()

      Enum.any?(candidates, &match?({:error, _}, &1)) ->
        unresolved_excess_projection()

      true ->
        verified_excess_projection(candidates)
    end
  end

  defp verified_excess_projection(candidates) do
    sources = Enum.map(candidates, fn {:ok, source, _} -> source end)

    with {:ok, refunds} <- map_refunds(sources) do
      {:ok, excess_projection(sources, refunds, candidates)}
    end
  end

  defp excess_projection(sources, refunds, candidates) do
    refund_status = combined_status(Enum.map(refunds, & &1.status))

    refund_evidence_status =
      combined_refund_evidence_status(Enum.map(refunds, & &1.evidence_status))

    refund_evidence_integrity_status =
      combined_refund_integrity_status(Enum.map(refunds, & &1.evidence_integrity_status))

    %{
      status: :verified,
      display_status:
        if(refund_status in [:owed, :unresolved] or refund_evidence_status == :unresolved,
          do: :verified_refund_unresolved,
          else: :verified
        ),
      evidence_status: excess_evidence_status(candidates),
      amount_minor: Enum.sum_by(sources, & &1.amount_minor),
      refund_status: refund_status,
      refund_evidence_status: refund_evidence_status,
      refund_evidence_integrity_status: refund_evidence_integrity_status,
      outstanding_amount_minor:
        sum_known_amounts(Enum.map(refunds, & &1.outstanding_amount_minor))
    }
  end

  defp combined_refund_integrity_status(statuses) do
    cond do
      :conflicting in statuses -> :conflicting
      :inconclusive in statuses -> :inconclusive
      true -> nil
    end
  end

  defp excess_evidence_status(candidates) do
    if Enum.any?(candidates, fn {:ok, _, status} -> status == :unresolved end),
      do: :unresolved,
      else: :verified
  end

  defp unresolved_excess_projection do
    {:ok,
     %{
       status: :unresolved,
       display_status: :unresolved,
       evidence_status: :unresolved,
       amount_minor: nil,
       refund_status: :unresolved,
       refund_evidence_status: :unresolved,
       refund_evidence_integrity_status: nil,
       outstanding_amount_minor: nil
     }}
  end

  defp no_additional_collection_projection do
    %{
      status: :unresolved,
      display_status: :none_recorded,
      evidence_status: nil,
      amount_minor: nil,
      refund_status: nil,
      refund_evidence_status: nil,
      refund_evidence_integrity_status: nil,
      outstanding_amount_minor: nil
    }
  end

  defp verified_excess_source(%{id: payment_id}) do
    case NewYou.Commerce.PaystackExcess.source_locked(payment_id) do
      {:ok, %{allocation: :excess} = source, _} ->
        case NewYou.Commerce.PaystackExcess.reconciliation_locked(source) do
          {:ok, :clear} -> {:ok, source, :qualified}
          {:ok, :collection_identity_unresolved} -> {:ok, source, :unresolved}
          _ -> {:error, :unavailable}
        end

      _ ->
        {:error, :unavailable}
    end
  end

  defp map_refunds(sources) do
    Enum.reduce_while(sources, {:ok, []}, fn source, {:ok, refunds} ->
      case refund_projection(source.payment_id) do
        {:ok, projection} -> {:cont, {:ok, [projection | refunds]}}
        _ -> {:halt, @unavailable}
      end
    end)
    |> case do
      {:ok, refunds} -> {:ok, Enum.reverse(refunds)}
      error -> error
    end
  end

  defp combined_status(statuses) do
    cond do
      :unresolved in statuses -> :unresolved
      :owed in statuses -> :owed
      :processed in statuses -> :processed
      true -> :none
    end
  end

  defp sum_known_amounts(amounts) do
    if Enum.all?(amounts, &is_integer/1), do: Enum.sum(amounts), else: nil
  end

  defp dispute_status(:recipient, _, _, _), do: {:ok, %{}}
  defp dispute_status(_, nil, _, _), do: {:ok, %{}}

  defp dispute_status(
         role,
         %{id: payment_id, purchase_id: purchase_id} = payment,
         :paystack,
         source
       ) do
    with {:ok, primary} <- paystack_dispute_facts(payment_id, :plan),
         {:ok, additional} <- additional_dispute_facts(purchase_id) do
      details = disclosed_dispute_status(primary.statuses)

      details =
        if role == :finance and source == :operator and primary.statuses != [] do
          Map.put(details, :dispute_match, dispute_match(primary.single_case, payment))
        else
          details
        end

      if role in [:finance, :support] do
        {:ok,
         details
         |> maybe_put(:primary_qualified_dispute_access_effect, primary.qualified_access_effect)
         |> maybe_put(:primary_dispute_effect_acknowledgement, primary.effect_acknowledgement)
         |> Map.merge(additional)}
      else
        {:ok, details}
      end
    end
  end

  defp dispute_status(_, %{id: payment_id}, _source_kind, _) do
    disputes = Ash.Query.filter(FixtureDispute, payment_id == ^payment_id)

    receipts =
      Ash.Query.filter(FixtureDisputeReceipt, payment_id == ^payment_id and state == :pending)

    with {:ok, pending?} <- Ash.exists(receipts, authorize?: false),
         {:ok, cases} <-
           disputes
           |> Ash.Query.select([:state, :conflict?])
           |> Ash.Query.distinct([:state, :conflict?])
           |> Ash.read(authorize?: false) do
      states = Enum.map(cases, &disclosed_dispute_state/1)
      states = if pending?, do: [:unresolved | states], else: states

      {:ok, disclosed_dispute_status(states)}
    end
  end

  defp paystack_dispute_state(%{state: state}) when state in [:contested, :restored, :lost],
    do: state

  defp paystack_dispute_state(_), do: :unresolved

  defp paystack_dispute_facts(payment_id, component) do
    cases =
      Ash.Query.filter(PaystackDisputeCase, payment_id == ^payment_id)
      |> Ash.Query.select([
        :state,
        :effect_version,
        :acknowledged_version,
        :dispute_id,
        :inserted_at,
        :integration,
        :environment
      ])
      |> Ash.Query.sort(:id)
      |> Ash.Query.limit(@case_projection_limit + 1)

    receipts =
      Ash.Query.filter(PaystackDisputeReceipt, payment_id == ^payment_id and state == :pending)

    with {:ok, pending?} <- Ash.exists(receipts, authorize?: false),
         {:ok, cases} <- Ash.read(cases, authorize?: false),
         {:ok, qualified_access_effect} <- qualified_access_effect(payment_id, component) do
      overflow? = length(cases) > @case_projection_limit
      cases = Enum.take(cases, @case_projection_limit)
      statuses = Enum.map(cases, &paystack_dispute_state/1)
      statuses = if pending? or overflow?, do: [:unresolved | statuses], else: statuses

      effect_acknowledgement =
        if overflow?, do: :unavailable, else: dispute_effect_acknowledgement(cases)

      {:ok,
       %{
         single_case: single_case(cases, pending?),
         statuses: Enum.sort(Enum.uniq(statuses)),
         qualified_access_effect: qualified_access_effect,
         effect_acknowledgement: effect_acknowledgement
       }}
    end
  end

  defp single_case(
         [%{integration: :voelgoedwinkel, environment: :test, state: state} = dispute],
         false
       )
       when state in [:contested, :restored, :lost], do: dispute

  defp single_case(_, _), do: nil

  defp dispute_match(nil, _), do: :unresolved

  # The operator compares this against the same three values from the authorised
  # Dashboard record. Never substitute an amount or a date for a missing identifier.
  defp dispute_match(dispute, payment) do
    with {:ok, %{reference: reference}} when is_binary(reference) and reference != "" <-
           Ash.get(NewYou.Commerce.HostedPaymentReceipt, payment.provider_receipt_id,
             authorize?: false
           ),
         true <- dispute.dispute_id != "" and payment.provider_transaction_id != "" do
      value = Enum.join([dispute.dispute_id, payment.provider_transaction_id, reference], ":")

      %{
        digest: Base.encode16(:crypto.hash(:sha256, value), case: :lower),
        recorded_at: dispute.inserted_at
      }
    else
      _ -> :unresolved
    end
  end

  defp qualified_access_effect(payment_id, component) when component in [:plan, :assessment],
    do: NewYou.Commerce.PaystackDisputeFence.component_visibility_effect(payment_id, component)

  defp qualified_access_effect(_payment_id, :excess), do: {:ok, nil}

  defp additional_dispute_facts(purchase_id) do
    query =
      Ash.Query.filter(
        VerifiedPayment,
        purchase_id == ^purchase_id and collection_kind == :excess
      )
      |> Ash.Query.limit(@case_projection_limit + 1)

    case Ash.read(query, authorize?: false) do
      {:ok, payments} -> summarize_additional_dispute_facts(payments)
      error -> error
    end
  end

  defp summarize_additional_dispute_facts([]), do: {:ok, %{}}

  defp summarize_additional_dispute_facts(payments)
       when length(payments) > @case_projection_limit,
       do: unresolved_additional_dispute_facts()

  defp summarize_additional_dispute_facts(payments) do
    payments
    |> Enum.map(&verified_excess_dispute_facts/1)
    |> project_additional_dispute_facts()
  end

  defp project_additional_dispute_facts(payment_facts) do
    if Enum.any?(payment_facts, &match?({:error, _}, &1)) do
      unresolved_additional_dispute_facts()
    else
      facts = Enum.map(payment_facts, fn {:ok, facts} -> facts end)
      statuses = facts |> Enum.flat_map(& &1.statuses) |> Enum.uniq() |> Enum.sort()
      effect_acknowledgement = combined_effect_acknowledgement(facts)

      details = maybe_put(%{}, :additional_dispute_statuses, statuses)

      {:ok,
       maybe_put(
         details,
         :additional_dispute_effect_acknowledgement,
         effect_acknowledgement
       )}
    end
  end

  defp unresolved_additional_dispute_facts,
    do: {:ok, %{additional_dispute_statuses: [:unresolved]}}

  defp verified_excess_dispute_facts(%{id: payment_id}) do
    with {:ok, %{allocation: :excess}, %{id: purchase_id}} <-
           NewYou.Commerce.PaystackExcess.source_locked(payment_id),
         true <- is_binary(purchase_id),
         {:ok, facts} <- paystack_dispute_facts(payment_id, :excess) do
      {:ok, facts}
    else
      _ -> {:error, :unavailable}
    end
  end

  defp combined_effect_acknowledgement(facts) do
    acknowledgements = Enum.map(facts, & &1.effect_acknowledgement)
    durable = Enum.reject(acknowledgements, &(&1 == :unavailable))

    cond do
      :pending_effect_acknowledgement in durable -> :pending_effect_acknowledgement
      durable != [] and Enum.all?(durable, &(&1 == :effect_acknowledged)) -> :effect_acknowledged
      true -> nil
    end
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, :unavailable), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp dispute_effect_acknowledgement(cases) do
    durable_effects = Enum.filter(cases, &(&1.effect_version > 0))

    cond do
      durable_effects == [] ->
        :unavailable

      Enum.any?(durable_effects, &(&1.effect_version > &1.acknowledged_version)) ->
        :pending_effect_acknowledgement

      true ->
        :effect_acknowledged
    end
  end

  defp consequence_status(role, %{id: payment_id}, :paystack)
       when role in [:finance, :support] do
    pending =
      Ash.Query.filter(
        PaymentConsequence,
        payment_id == ^payment_id and delivery_kind == :plan and is_nil(fulfilled_at)
      )

    with {:ok, pending?} <- Ash.exists(pending, authorize?: false),
         {:ok, exists?} <-
           Ash.Query.filter(
             PaymentConsequence,
             payment_id == ^payment_id and delivery_kind == :plan
           )
           |> Ash.exists(authorize?: false) do
      consequence =
        cond do
          pending? -> :pending_entitlement_consequence_acknowledgement
          exists? -> :entitlement_consequence_acknowledged
          true -> :unavailable
        end

      {:ok, %{initial_entitlement_consequence_acknowledgement: consequence}}
    end
  end

  defp consequence_status(_, _, _), do: {:ok, %{}}

  defp disclosed_dispute_state(%{conflict?: true}), do: :unresolved
  defp disclosed_dispute_state(%{state: state}), do: state

  defp disclosed_dispute_status([]), do: %{}
  defp disclosed_dispute_status(states), do: %{dispute_statuses: Enum.sort(Enum.uniq(states))}

  defp record_disclosure(purchase, actor, grant, role) do
    Audit.establish_identity_security_obligation(%{
      source_operation_id: Ash.UUID.generate(),
      source_occurred_at: DateTime.utc_now(),
      evidence_type: :fixture_commercial_case_disclosed,
      actor_id: actor,
      target_id: purchase.payer_id,
      grant_id: grant,
      case_id: purchase.id,
      commercial_context: %{
        "operation" => "read",
        "view" => Atom.to_string(role),
        "purpose" => "commercial_case",
        "policy" => "fp002_v040"
      },
      outcome: :succeeded
    })
  end
end
