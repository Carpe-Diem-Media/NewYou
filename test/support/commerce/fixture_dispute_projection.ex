defmodule NewYou.Commerce.FixtureDisputeProjection do
  @moduledoc false

  alias NewYou.Audit.FixtureDisputeDisclosureEvidence
  alias NewYou.Audit.FixtureDisputeDisclosure

  alias NewYou.Commerce.{
    FixtureDispute,
    FixtureDisputes,
    OfferAdmission,
    PaystackDisputeCase,
    PaystackDisputeException,
    PaystackDisputeObservation,
    PaystackDisputeReceipt,
    Purchase
  }

  alias NewYou.{Identity, Repo}
  alias NewYou.Privacy.{FixtureDisputePurpose, SyntheticSuppression}
  alias NewYou.Proof.PlanPaymentObservation

  require Ash.Query

  @unavailable {:error, :evidence_unavailable}

  @doc """
  Return the source-bound projection after independent visibility of the exact
  Audit assertion. Explicit caller transactions are denied. Identity supplies
  both current scoped grants and the canonical session. Privacy owns purpose
  withdrawal and suppression.
  """
  @spec read(map(), Ecto.UUID.t(), term(), term(), term()) ::
          {:ok, map()} | {:error, :evidence_unavailable}
  def read(credentials, dispute_id, finance_grant_id, privacy_purpose, audit_grant_id) do
    read_scoped(
      credentials,
      dispute_id,
      finance_grant_id,
      privacy_purpose,
      audit_grant_id,
      :fixture
    )
  end

  @doc "Read a bounded Paystack TEST attention record under the existing disclosure grants."
  def read_paystack(credentials, dispute_id, finance_grant_id, privacy_purpose, audit_grant_id) do
    read_scoped(
      credentials,
      dispute_id,
      finance_grant_id,
      privacy_purpose,
      audit_grant_id,
      :paystack
    )
  end

  # Separate grant and purpose source for the single synthetic integration.
  # It grants discovery of opaque handles only, never disclosure of a record.
  @exception_index_id "34e2c9b3-19d8-4097-a7d1-8b517b5214ba"

  @doc "Source for scoped TEST exception discovery grants."
  @spec exception_index_id() :: Ecto.UUID.t()
  def exception_index_id, do: @exception_index_id

  @doc "Return up to 20 exception IDs. Pass the last ID to continue."
  @spec discover_exceptions(map(), term(), term(), term(), Ecto.UUID.t() | nil) ::
          {:ok, [Ecto.UUID.t()]} | {:error, :evidence_unavailable}
  def discover_exceptions(credentials, finance, purpose, audit, after_id \\ nil) do
    if is_nil(after_id) or valid_uuid?(after_id) do
      read_scoped(credentials, @exception_index_id, finance, purpose, audit, {:index, after_id})
    else
      @unavailable
    end
  end

  defp read_scoped(
         credentials,
         dispute_id,
         finance_grant_id,
         privacy_purpose,
         audit_grant_id,
         kind
       ) do
    with {:ok, privacy} <- PlanPaymentObservation.verify(privacy_purpose),
         true <- exact_privacy_purpose?(privacy, dispute_id),
         {:ok, finance_grant_id} <- Ecto.UUID.cast(finance_grant_id),
         {:ok, audit_grant_id} <- Ecto.UUID.cast(audit_grant_id),
         operation_id = privacy.operation_id,
         scope =
           Map.merge(privacy, %{
             finance_grant_id: finance_grant_id,
             audit_grant_id: audit_grant_id
           }),
         false <- Repo.in_transaction?(),
         {:ok, {actor_id, projection, field_set}} <- read_transaction(credentials, scope, kind),
         true <-
           FixtureDisputeDisclosureEvidence.independently_committed?(
             operation_id,
             actor_id,
             dispute_id,
             field_set
           ) do
      {:ok, projection}
    else
      _ -> @unavailable
    end
  rescue
    _ -> @unavailable
  catch
    _, _ -> @unavailable
  end

  defp read_transaction(credentials, scope, kind) do
    Repo.without_query_telemetry(fn ->
      Ash.transact(
        [
          FixtureDispute,
          PaystackDisputeCase,
          PaystackDisputeException,
          Purchase,
          NewYou.Identity.IdentityGrant,
          NewYou.Privacy.FixtureDisputePurposeAuthority,
          NewYou.Privacy.FixtureDisputePurposeEvent,
          NewYou.Privacy.SyntheticDeletionScope,
          FixtureDisputeDisclosure
        ],
        fn -> read_locked(credentials, scope, kind) end
      )
    end)
  end

  defp read_locked(
         credentials,
         %{source_id: dispute_id, subject_id: subject_id, operation_id: operation_id} = scope,
         kind
       ) do
    with {:ok, %{account_id: actor_id}} <- Identity.authorize_canonical_session(credentials),
         :ok <- Identity.require_fixture_dispute_grants(Map.put(scope, :actor_id, actor_id)),
         :ok <- FixtureDisputePurpose.require_current_locked(subject_id, operation_id, dispute_id),
         {:ok, projection, field_set} <- project_scoped(kind, dispute_id, subject_id),
         :ok <-
           FixtureDisputeDisclosureEvidence.record_in_transaction(
             operation_id,
             actor_id,
             dispute_id,
             field_set
           ) do
      {actor_id, projection, field_set}
    else
      _ -> @unavailable
    end
  end

  defp project_scoped({:index, after_id}, @exception_index_id, subject_id) do
    query =
      PaystackDisputeException
      |> Ash.Query.filter(integration == :voelgoedwinkel and environment == :test)
      |> Ash.Query.select([:id])
      |> Ash.Query.sort(id: :asc)
      |> Ash.Query.limit(20)

    query = if after_id, do: Ash.Query.filter(query, id > ^after_id), else: query

    with :ok <- privacy_allows(:unbound, subject_id),
         {:ok, rows} <- Ash.read(query, authorize?: false) do
      {:ok, Enum.map(rows, & &1.id), "paystack_exception_ids_v1"}
    end
  end

  defp project_scoped(kind, dispute_id, subject_id) do
    with {:ok, dispute, purchase} <- source_case(kind, dispute_id),
         :ok <- privacy_allows(purchase, subject_id) do
      project(kind, dispute, purchase)
    end
  end

  # An unbound observation has no participant or purchase. The grant and
  # purpose still name this exact record and their subject must remain eligible.
  defp privacy_allows(:unbound, subject_id) do
    case SyntheticSuppression.locked_status(subject_id) do
      {:ok, :allowed} -> :ok
      _ -> @unavailable
    end
  end

  defp privacy_allows(%Purchase{recipient_id: subject_id} = purchase, subject_id) do
    [purchase.payer_id, purchase.recipient_id]
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn id, :ok ->
      case SyntheticSuppression.locked_status(id) do
        {:ok, :allowed} -> {:cont, :ok}
        _ -> {:halt, @unavailable}
      end
    end)
  end

  defp privacy_allows(_, _), do: @unavailable

  defp source_case(:fixture, id), do: FixtureDisputes.locked_case(id)

  defp source_case(:paystack, id) do
    with {:ok, %PaystackDisputeCase{} = dispute} <-
           Ash.get(PaystackDisputeCase, id, authorize?: false, error?: false),
         {:ok, payment} <-
           Ash.get(NewYou.Commerce.VerifiedPayment, dispute.payment_id, authorize?: false),
         {:ok, %Purchase{} = purchase} <-
           Ash.get(Purchase, payment.purchase_id, authorize?: false) do
      {:ok, dispute, purchase}
    else
      {:ok, nil} ->
        with {:ok, exception} <- Ash.get(PaystackDisputeException, id, authorize?: false) do
          {:ok, exception, :unbound}
        end

      _ ->
        @unavailable
    end
  end

  defp project(:fixture, dispute, purchase) do
    with {:ok, _accepted_terms} <- OfferAdmission.accepted_terms(purchase),
         {:ok, payment} <-
           Ash.get(NewYou.Commerce.VerifiedPayment, dispute.payment_id, authorize?: false),
         true <- dispute.amount_minor > 0 and purchase.currency == "ZAR" do
      {:ok,
       %{
         purchase_id: purchase.id,
         payment_id: payment.id,
         dispute_id: dispute.dispute_id,
         amount_minor: dispute.amount_minor,
         currency: purchase.currency,
         allocation: dispute.allocation
       }, "commercial_dispute_v1"}
    else
      _ -> @unavailable
    end
  end

  defp project(:paystack, exception, :unbound) do
    fields =
      Map.merge(attention(exception), %{
        status: :unresolved,
        reason: exception.reason,
        received_at: exception.received_at
      })

    {:ok, fields, "paystack_dispute_exception_v1"}
  end

  defp project(:paystack, dispute, purchase) do
    with {:ok, _} <- OfferAdmission.accepted_terms(purchase),
         {:ok, history} <- history(dispute) do
      fields =
        Map.merge(attention(dispute), %{
          purchase_id: purchase.id,
          payment_id: dispute.payment_id,
          status: dispute.state,
          provider_status: dispute.provider_status,
          history: history
        })

      {:ok, fields, "paystack_dispute_attention_v1"}
    end
  end

  defp attention(record) do
    %{
      dispute_id: record.dispute_id,
      due_at: PaystackDisputeObservation.safe_deadline(record.due_at),
      deadline_status:
        PaystackDisputeObservation.deadline_status(record.due_at, DateTime.utc_now()),
      response: :manual_paystack_dashboard
    }
  end

  # Receipt order is for display only. The case owns the current state.
  defp history(dispute) do
    fields = [:event, :provider_status, :received_at]

    query =
      PaystackDisputeReceipt
      |> Ash.Query.filter(
        payment_id == ^dispute.payment_id and dispute_id == ^dispute.dispute_id and
          integration == ^dispute.integration and environment == ^dispute.environment
      )
      |> Ash.Query.select(fields)
      |> Ash.Query.sort(received_at: :desc, id: :desc)
      |> Ash.Query.limit(20)

    with {:ok, receipts} <- Ash.read(query, authorize?: false) do
      {:ok, Enum.map(receipts, &Map.take(&1, fields))}
    end
  end

  defp exact_privacy_purpose?(purpose, source_id) do
    MapSet.new(Map.keys(purpose)) ==
      MapSet.new([:scope, :purpose, :source_id, :operation_id, :state, :subject_id]) and
      purpose.scope == :fixture_dispute_privacy_purpose and
      purpose.purpose == :commercial_dispute_evidence and purpose.source_id == source_id and
      purpose.state == :allowed and valid_uuid?(source_id) and valid_uuid?(purpose.subject_id) and
      valid_uuid?(purpose.operation_id)
  end

  defp valid_uuid?(value) do
    case Ecto.UUID.cast(value) do
      {:ok, ^value} when is_binary(value) -> true
      _ -> false
    end
  end
end
