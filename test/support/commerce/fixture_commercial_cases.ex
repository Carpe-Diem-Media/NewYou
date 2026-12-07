defmodule NewYou.Commerce.FixtureCommercialCases do
  @moduledoc false

  alias NewYou.{Audit, Entitlements, Identity}
  alias NewYou.Commerce.{FixtureCommercialDecisions, FixtureCorrectionSource, FixtureRefunds}
  alias NewYou.Commerce.{FixtureDispute, FixtureDisputeReceipt, HostedDispatch, OfferAdmission}
  alias NewYou.Commerce.{Purchase, VerifiedPayment}
  alias NewYou.Identity.FixtureCommercialGrants
  alias NewYou.Privacy.FixtureCommercialPurposes

  require Ash.Query

  @unavailable {:error, :commercial_case_unavailable}

  def read(credentials, id, view), do: read(credentials, id, view, :any, %{})

  # The operator browser view is local-fixture-only. Its dispute status reads
  # fixture disputes, so a provider-backed case would appear undisputed.
  # `listing` selects the open-decision page and the decision to keep in view.
  def read_operator(credentials, id, view, listing \\ %{})

  def read_operator(credentials, id, {role, _} = view, listing)
      when role in [:finance, :support] and is_map(listing) do
    # A proof can make this read raise after an owner commit, the way a lost
    # connection would, to show the page still acknowledges the commit.
    if Process.get({__MODULE__, :read_fault}), do: raise("fixture operator read fault")
    read(credentials, id, view, :local_fixture, listing)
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
         :ok <- supported_source(source, payment),
         {:ok, status} <- payment_status(purchase, payment),
         {:ok, correction} <- FixtureRefunds.purchase_correction(purchase.id),
         {:ok, %{rights: rights}} <-
           Entitlements.fixture_commercial_right_status_locked(
             purchase.id,
             purchase.recipient_id,
             Map.keys(terms.components)
           ),
         {:ok, details} <- role_details(role, {source, listing}, purchase, correction),
         {:ok, dispute_status} <- dispute_status(role, payment),
         {:ok, _} <- record_disclosure(purchase, actor, grant, role) do
      projection = project(role, purchase, terms, payment, status, correction.status, rights)
      {:ok, projection |> Map.merge(details) |> Map.merge(dispute_status)}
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

  defp supported_source(:local_fixture, %VerifiedPayment{provider_receipt_id: id})
       when is_binary(id),
       do: @unavailable

  defp supported_source(_, _), do: :ok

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

  defp role_details(:finance, source, purchase, correction) do
    with {:ok, decisions} <- decisions(source, purchase.id),
         {:ok, exhausted?} <- FixtureRefunds.exhausted_paystack_work?(purchase.id) do
      details = Map.put(decisions, :outstanding_amount_minor, correction.outstanding_minor)

      {:ok,
       if(exhausted?,
         do: Map.put(details, :refund_recovery, :automatic_reads_exhausted),
         else: details
       )}
    end
  end

  defp role_details(_, _, _, _), do: {:ok, %{}}

  # The operator page lists every open decision so competing proposals stay
  # actionable. The shared Finance projection keeps its latest-decision shape.
  defp decisions({:local_fixture, listing}, id),
    do: FixtureCommercialDecisions.listed_locked(id, listing)

  defp decisions(_, id) do
    with {:ok, latest} <- FixtureCommercialDecisions.latest_locked(id),
         do: {:ok, %{latest_decision: latest}}
  end

  defp dispute_status(:recipient, _), do: {:ok, %{}}
  defp dispute_status(_, nil), do: {:ok, %{}}

  defp dispute_status(_, %{id: payment_id}) do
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
