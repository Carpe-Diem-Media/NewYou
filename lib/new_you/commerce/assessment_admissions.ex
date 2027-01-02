defmodule NewYou.Commerce.AssessmentAdmissions do
  @moduledoc """
  Commerce owns the Assessment-bearing claim from acceptance until proven
  nonpayability or acknowledgement of a terminal Entitlements outcome. Missing
  outcomes leave the claim active. S1 exercises these transitions in TEST.
  """

  alias NewYou.Commerce.{AssessmentAdmission, PaymentConsequence, Purchase, VerifiedPayment}
  alias NewYou.{Entitlements, Temperament}
  require Ash.Query

  @doc false
  @spec eligible?(Ecto.UUID.t()) ::
          :ok
          | {:denied,
             :unused_credit
             | :annual_interval
             | :competing_purchase
             | :credit_evidence_unavailable
             | :delivery_evidence_unavailable}
  def eligible?(recipient_id) do
    with {:ok, false} <- active?(recipient_id),
         {:ok, credit} when credit in [:none, :consumed] <-
           Entitlements.ordinary_assessment_credit(recipient_id),
         {:ok, delivery} <- Temperament.latest_paid_assessment_delivery(recipient_id) do
      check_delivery_interval(credit, delivery)
    else
      {:ok, true} -> {:denied, :competing_purchase}
      {:ok, :unused} -> {:denied, :unused_credit}
      {:error, cause} -> {:denied, cause}
    end
  end

  @doc false
  @spec admit(Purchase.t()) :: :ok | {:error, term()}
  def admit(purchase) do
    with {:ok, _} <-
           Ash.create(
             AssessmentAdmission,
             %{purchase_id: purchase.id, recipient_id: purchase.recipient_id},
             action: :admit,
             authorize?: false
           ) do
      :ok
    end
  end

  @doc false
  @spec check_payable(Purchase.t(), NewYou.Commerce.OfferCatalogue.product()) ::
          :ok | {:error, :payment_unavailable}
  def check_payable(_purchase, :plan), do: :ok

  def check_payable(purchase, _) do
    case Ash.get(AssessmentAdmission, purchase.id, authorize?: false) do
      {:ok, %{state: state}} when state in [:pending, :paid, :reconciled] -> :ok
      _ -> {:error, :payment_unavailable}
    end
  end

  @doc false
  @spec record_payment(Purchase.t(), :plan | :s1_fixture) :: :ok | {:error, term()}
  def record_payment(_purchase, :plan), do: :ok

  def record_payment(purchase, :s1_fixture) do
    case Ash.get(AssessmentAdmission, purchase.id, authorize?: false, error?: false) do
      {:ok, nil} ->
        :ok

      {:ok, %{state: :pending} = admission} ->
        with {:ok, _} <- Ash.update(admission, %{}, action: :record_payment, authorize?: false),
             do: :ok

      _ ->
        {:error, :payment_unavailable}
    end
  end

  @doc """
  Settle the TEST claim using qualified evidence of irreversible nonpayability
  for the exact accepted attempt. An outstanding or applied payment prevents
  this transition. Replaying the same final evidence has no additional effect.
  """
  @spec confirm_nonpayable(term()) :: :ok | {:error, :reconciliation_unavailable}
  if Mix.env() == :test do
    def confirm_nonpayable(evidence) do
      case NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, %{scope: :s1_nonpayability, outcome: :irreversible_nonpayability} = fields} ->
          reconcile(fn -> settle_nonpayable(fields) end)

        _ ->
          {:error, :reconciliation_unavailable}
      end
    end

    defp settle_nonpayable(%{
           purchase_id: id,
           attempt_id: attempt,
           quote_id: quote,
           resolution_id: resolution
         })
         when not is_nil(quote) do
      with {:ok, %Purchase{attempt_id: ^attempt, quote_id: ^quote}} <- lock_purchase(id),
           {:ok, admission} <- Ash.get(AssessmentAdmission, id, authorize?: false),
           {:ok, false} <-
             Ash.exists(Ash.Query.filter(VerifiedPayment, purchase_id == ^id), authorize?: false) do
        case admission do
          %{state: :pending} -> resolve(admission, resolution, :confirm_nonpayable)
          %{state: :nonpayable, resolution_id: ^resolution} -> :ok
          _ -> {:error, :reconciliation_unavailable}
        end
      end
    end

    defp settle_nonpayable(_), do: {:error, :reconciliation_unavailable}
  else
    def confirm_nonpayable(_), do: {:error, :reconciliation_unavailable}
  end

  @doc """
  Discover the outstanding Assessment grant or acknowledgement for an accepted
  source in TEST. The result carries only the consequence ID. A caller can
  retry the owner grant and acknowledgement independently.
  """
  @spec open_credit_consequence(Ecto.UUID.t()) ::
          {:ok, Ecto.UUID.t() | nil} | {:error, :reconciliation_unavailable}
  if Mix.env() == :test do
    def open_credit_consequence(purchase_id) do
      with {:ok, %AssessmentAdmission{}} <-
             Ash.get(AssessmentAdmission, purchase_id, authorize?: false),
           {:ok, open} <-
             PaymentConsequence
             |> Ash.Query.filter(
               purchase_id == ^purchase_id and delivery_kind == :s1_fixture and
                 is_nil(fulfilled_at)
             )
             |> Ash.read_one(authorize?: false) do
        {:ok, if(open, do: open.id)}
      else
        _ -> {:error, :reconciliation_unavailable}
      end
    end
  else
    def open_credit_consequence(_), do: {:error, :reconciliation_unavailable}
  end

  @doc """
  Acknowledge the source-specific Assessment outcome after Entitlements
  commits in TEST. A grant or a delivered component correction can settle
  the claim under lock. A repeated acknowledgement returns the committed result.
  """
  @spec acknowledge_credit(Ecto.UUID.t()) :: :ok | {:error, :reconciliation_unavailable}
  if Mix.env() == :test do
    def acknowledge_credit(id) do
      if Ash.DataLayer.in_transaction?(Purchase),
        do: {:error, :reconciliation_unavailable},
        else: reconcile(fn -> acknowledge_locked(id) end)
    end

    defp acknowledge_locked(id) do
      with {:ok, source} <- locked_paid_source(id),
           {:ok, :allowed} <-
             NewYou.Privacy.SyntheticSuppression.locked_status(source.recipient_id) do
        acknowledge_source(source)
      end
    end

    defp acknowledge_source(%{
           admission: %{state: :reconciled},
           consequence: %{fulfilled_at: %DateTime{}}
         }),
         do: :ok

    defp acknowledge_source(
           %{
             admission: %{state: :paid} = admission,
             consequence: %{fulfilled_at: nil} = consequence
           } =
             source
         ) do
      with {:ok, resolution_id} <-
             NewYou.Entitlements.SyntheticAssessmentCredit.terminal_resolution(source),
           :ok <- resolve(admission, resolution_id, :acknowledge_credit),
           {:ok, _} <-
             Ash.update(consequence, %{fulfilled_at: DateTime.utc_now()},
               action: :acknowledge,
               authorize?: false
             ) do
        :ok
      end
    end

    defp acknowledge_source(_), do: {:error, :reconciliation_unavailable}

    defp reconcile(operation) do
      case Ash.transact(Purchase, operation) do
        {:ok, :ok} -> :ok
        _ -> {:error, :reconciliation_unavailable}
      end
    end

    defp resolve(admission, id, action) do
      with {:ok, _} <-
             Ash.update(admission, %{resolution_id: id, resolved_at: DateTime.utc_now()},
               action: action,
               authorize?: false
             ) do
        :ok
      end
    end
  else
    def acknowledge_credit(_), do: {:error, :reconciliation_unavailable}
  end

  @doc false
  @spec acknowledge_hosted_components(map(), Ecto.UUID.t()) :: :ok | {:error, term()}
  if Mix.env() == :test do
    def acknowledge_hosted_components(
          %{admission: %{state: :paid} = admission, consequence: %{fulfilled_at: nil} = open} =
            source,
          resolution_id
        ) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, expected_resolution} <- hosted_assessment_resolution(source),
           true <- resolution_id == expected_resolution,
           :ok <- resolve(admission, resolution_id, :acknowledge_credit),
           {:ok, _} <-
             Ash.update(open, %{fulfilled_at: DateTime.utc_now()},
               action: :acknowledge,
               authorize?: false
             ) do
        :ok
      else
        false -> {:error, :reconciliation_unavailable}
        error -> error
      end
    end

    def acknowledge_hosted_components(_, _), do: {:error, :reconciliation_unavailable}
  else
    def acknowledge_hosted_components(_, _), do: {:error, :reconciliation_unavailable}
  end

  if Mix.env() == :test do
    defp hosted_assessment_resolution(source) do
      case NewYou.Commerce.FixtureRefunds.processed_component_refund(source, :assessment) do
        {:ok, %{id: id}} -> {:ok, id}
        {:ok, nil} -> NewYou.Entitlements.SyntheticAssessmentCredit.terminal_resolution(source)
        _ -> {:error, :reconciliation_unavailable}
      end
    end
  end

  @doc false
  @spec locked_paid_source(Ecto.UUID.t()) :: {:ok, map()} | {:error, :source_unavailable}
  def locked_paid_source(consequence_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, %PaymentConsequence{purchase_id: id, delivery_kind: :s1_fixture}} <-
           Ash.get(PaymentConsequence, consequence_id, authorize?: false),
         {:ok, %Purchase{recipient_id: recipient}} <- lock_purchase(id),
         {:ok, %AssessmentAdmission{recipient_id: ^recipient, state: state} = admission}
         when state in [:paid, :reconciled] <- Ash.get(AssessmentAdmission, id, authorize?: false),
         {:ok, %PaymentConsequence{payment_id: payment} = consequence} <-
           Ash.get(PaymentConsequence, consequence_id, authorize?: false),
         {:ok, %VerifiedPayment{purchase_id: ^id}} <-
           Ash.get(VerifiedPayment, payment, authorize?: false) do
      {:ok,
       %{
         purchase_id: id,
         payment_id: payment,
         recipient_id: recipient,
         admission: admission,
         consequence: consequence
       }}
    else
      _ -> {:error, :source_unavailable}
    end
  end

  if Mix.env() == :test do
    @doc "Record only the original assessment component cutoff from the actual locked Temperament owner."
    @spec record_ordinary_cutoff_locked(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            :ok | {:error, :refund_unavailable}
    def record_ordinary_cutoff_locked(purchase_id, right_id, claim_id) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentAdmission),
           {:ok, %Purchase{recipient_id: recipient}} <- lock_purchase(purchase_id),
           {:ok, %{state: :reconciled, recipient_id: ^recipient, resolution_id: ^right_id} = row} <-
             Ash.get(AssessmentAdmission, purchase_id, authorize?: false, lock: :for_update),
           {:ok, %DateTime{} = accepted_at} <-
             Temperament.accepted_submission_cutoff_locked(purchase_id, right_id, claim_id) do
        record_cutoff(row, accepted_at)
      else
        _ -> {:error, :refund_unavailable}
      end
    end

    defp record_cutoff(%{ordinary_refund_cutoff_at: nil} = row, accepted_at) do
      with {:ok, _} <-
             Ash.update(row, %{ordinary_refund_cutoff_at: accepted_at},
               action: :record_ordinary_cutoff,
               authorize?: false
             ),
           do: :ok
    end

    defp record_cutoff(%{ordinary_refund_cutoff_at: accepted_at}, accepted_at), do: :ok
    defp record_cutoff(_, _), do: {:error, :refund_unavailable}

    @doc "Replay/recovery must already have the same committed financial cutoff; never create one from a retry."
    @spec verify_ordinary_cutoff_locked(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            :ok | {:error, :refund_unavailable}
    def verify_ordinary_cutoff_locked(purchase_id, right_id, claim_id) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentAdmission),
           {:ok, %Purchase{recipient_id: recipient}} <- lock_purchase(purchase_id),
           {:ok,
            %{
              state: :reconciled,
              recipient_id: ^recipient,
              resolution_id: ^right_id,
              ordinary_refund_cutoff_at: %DateTime{} = accepted_at
            }} <-
             Ash.get(AssessmentAdmission, purchase_id, authorize?: false, lock: :for_update),
           {:ok, ^accepted_at} <-
             Temperament.accepted_delivery_cutoff_evidence_locked(purchase_id, right_id, claim_id) do
        :ok
      else
        _ -> {:error, :refund_unavailable}
      end
    end

    @doc "An ordinary or unclassified new assessment commitment is safe only before the known cutoff."
    @spec ordinary_refund_open_locked(Ecto.UUID.t()) :: :ok | {:error, :refund_unavailable}
    def ordinary_refund_open_locked(purchase_id) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentAdmission),
           {:ok, %Purchase{recipient_id: recipient}} <- lock_purchase(purchase_id),
           # Before grant acknowledgement (pending/paid), actual acceptance is
           # impossible; the original verified payment may still be refundable.
           {:ok, %{state: state, recipient_id: ^recipient, ordinary_refund_cutoff_at: nil}}
           when state in [:pending, :paid, :reconciled] <-
             Ash.get(AssessmentAdmission, purchase_id, authorize?: false) do
        :ok
      else
        _ -> {:error, :refund_unavailable}
      end
    end
  end

  defp lock_purchase(id) do
    Purchase
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp active?(recipient_id) do
    AssessmentAdmission
    |> Ash.Query.filter(recipient_id == ^recipient_id and state in [:pending, :paid])
    |> Ash.exists(authorize?: false)
    |> case do
      {:ok, _} = result -> result
      _ -> {:error, :credit_evidence_unavailable}
    end
  end

  defp check_delivery_interval(:consumed, :none), do: {:denied, :delivery_evidence_unavailable}

  defp check_delivery_interval(:none, :none), do: :ok

  defp check_delivery_interval(_, %{anniversary: anniversary}) do
    if DateTime.compare(admission_now(), anniversary) == :lt,
      do: {:denied, :annual_interval},
      else: :ok
  end

  if Mix.env() == :test do
    defp admission_now, do: Process.get({__MODULE__, :clock}, DateTime.utc_now())
  else
    defp admission_now, do: DateTime.utc_now()
  end
end
