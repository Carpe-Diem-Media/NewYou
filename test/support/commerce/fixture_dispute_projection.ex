defmodule NewYou.Commerce.FixtureDisputeProjection do
  @moduledoc false

  alias NewYou.Audit.FixtureDisputeDisclosureEvidence
  alias NewYou.Audit.FixtureDisputeDisclosure

  alias NewYou.Commerce.{
    FixtureDispute,
    FixtureDisputes,
    OfferAdmission,
    PaystackDisputeCase,
    Purchase
  }

  alias NewYou.{Identity, Repo}
  alias NewYou.Privacy.{FixtureDisputePurpose, SyntheticSuppression}
  alias NewYou.Proof.PlanPaymentObservation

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

  @doc "Read a bounded Paystack TEST deadline projection under the existing disclosure grants."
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
    with {:ok, dispute, %Purchase{} = purchase} <- source_case(kind, dispute_id),
         {:ok, %{account_id: actor_id}} <- Identity.authorize_canonical_session(credentials),
         true <- purchase.recipient_id == subject_id,
         :ok <- Identity.require_fixture_dispute_grants(Map.put(scope, :actor_id, actor_id)),
         :ok <- FixtureDisputePurpose.require_current_locked(subject_id, operation_id, dispute.id),
         :ok <- privacy_allows(purchase),
         {:ok, projection, field_set} <- project(kind, dispute, purchase),
         :ok <-
           FixtureDisputeDisclosureEvidence.record_in_transaction(
             operation_id,
             actor_id,
             dispute.id,
             field_set
           ) do
      {actor_id, projection, field_set}
    else
      _ -> @unavailable
    end
  end

  defp privacy_allows(purchase) do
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

  defp source_case(:fixture, id), do: FixtureDisputes.locked_case(id)

  defp source_case(:paystack, id) do
    with {:ok, %PaystackDisputeCase{} = dispute} <-
           Ash.get(PaystackDisputeCase, id, authorize?: false),
         {:ok, payment} <-
           Ash.get(NewYou.Commerce.VerifiedPayment, dispute.payment_id, authorize?: false),
         {:ok, %Purchase{} = purchase} <-
           Ash.get(Purchase, payment.purchase_id, authorize?: false) do
      {:ok, dispute, purchase}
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

  defp project(:paystack, dispute, purchase) do
    with {:ok, _} <- OfferAdmission.accepted_terms(purchase) do
      {:ok,
       %{
         purchase_id: purchase.id,
         payment_id: dispute.payment_id,
         dispute_id: dispute.dispute_id,
         due_at: NewYou.Commerce.PaystackDisputeObservation.safe_deadline(dispute.due_at),
         deadline_status:
           NewYou.Commerce.PaystackDisputeObservation.deadline_status(
             dispute.due_at,
             DateTime.utc_now()
           )
       }, "paystack_dispute_deadline_v1"}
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
