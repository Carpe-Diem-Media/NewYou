defmodule NewYou.Audit.PrivilegedEvidence do
  @moduledoc false
  require Ash.Query
  alias NewYou.Audit.{EvidenceObligation, EvidenceRecord}

  @admission_fields ~w(attempt_id actor_id target_id grant_id grant_version session_id expected_version reason_code)a
  @uuid_fields ~w(attempt_id actor_id target_id grant_id session_id)a
  @reasons ~w(suspected_compromise security_review verified_recovery mistaken_hold)a
  @outcome_fields ~w(source_operation_id source_occurred_at evidence_type actor_id target_id grant_id session_id reason_code admission_id outcome case_id commercial_context)a
  @fixture_security_types ~w(fixture_commercial_grant_approved fixture_commercial_case_disclosed fixture_commercial_case_denied fixture_commercial_privileged_denied fixture_commercial_correction_proposed fixture_commercial_correction_approved fixture_commercial_correction_rejected fixture_commercial_correction_applied fixture_commercial_correction_invalidated fixture_commercial_correction_withdrawn fixture_commercial_correction_reconciled fixture_commercial_correction_closed)a
  @security_types ~w(security_hold_placement security_hold_review security_hold_release_result identity_mfa_confirmed identity_session_revoked identity_device_trust_granted identity_device_trust_revoked identity_grant_revoked identity_reconciliation_result identity_reconciliation_review identity_password_reset identity_recovery_completed identity_recovery_review identity_primary_email_change_requested identity_primary_email_change_confirmed identity_primary_email_change_applied identity_primary_email_change_cancelled identity_primary_email_change_expired identity_primary_email_change_rejected identity_primary_email_change_superseded identity_primary_email_change_held identity_primary_email_change_reviewed)a ++
                    if(Mix.env() == :test, do: @fixture_security_types, else: [])
  @recovery_types ~w(identity_recovery_completed identity_recovery_review)a

  defmacrop checkpoint(point) do
    if Mix.env() == :test do
      quote do: NewYou.Proof.AuditSeam.checkpoint(unquote(point))
    else
      quote do: :ok
    end
  end

  # E1 admission must commit outside the source transaction. Reuse an attempt
  # only when the full admitted binding matches, including after an insert race.
  @spec admit(map(), :security_hold_release | :identity_reconciliation | :identity_recovery) ::
          {:ok, EvidenceRecord.t()} | {:error, :evidence_admission_unavailable}
  def admit(envelope, action_class \\ :security_hold_release)

  def admit(envelope, action_class)
      when is_map(envelope) and
             action_class in [
               :security_hold_release,
               :identity_reconciliation,
               :identity_recovery
             ] do
    with false <- Ash.DataLayer.in_transaction?(EvidenceRecord),
         {:ok, envelope} <- admission_envelope(envelope, action_class) do
      case read_admission(envelope.attempt_id) do
        {:ok, nil} -> create_admission(envelope)
        {:ok, record} -> bound_admission(record, envelope)
        _ -> unavailable()
      end
    else
      _ -> unavailable()
    end
  rescue
    _ -> unavailable()
  end

  def admit(_, _), do: unavailable()

  defp create_admission(envelope) do
    # The action commits synchronously. A unique-key loser reads the winner only
    # after its failed INSERT transaction has rolled back.
    :ok = checkpoint(:before_admission)

    case Ash.create(EvidenceRecord, Map.put(envelope, :admitted_at, DateTime.utc_now()),
           action: admission_action(envelope.action_class),
           authorize?: false
         ) do
      {:ok, record} ->
        {:ok, record}

      {:error, _} ->
        case read_admission(envelope.attempt_id) do
          {:ok, record} when not is_nil(record) -> bound_admission(record, envelope)
          _ -> unavailable()
        end
    end
  end

  defp read_admission(attempt_id) do
    EvidenceRecord
    |> Ash.Query.filter(attempt_id == ^attempt_id and assertion_kind == :admission)
    |> Ash.read_one(authorize?: false)
  end

  defp bound_admission(record, envelope) do
    if Map.take(record, Map.keys(envelope)) == envelope, do: {:ok, record}, else: unavailable()
  end

  defp admission_envelope(envelope, action_class) do
    fields =
      if action_class == :identity_reconciliation,
        do: @admission_fields ++ [:case_id, :canonical_grant_id, :canonical_grant_version],
        else:
          if(action_class == :identity_recovery,
            do: @admission_fields ++ [:case_id],
            else: @admission_fields
          )

    valid? =
      Enum.sort(Map.keys(envelope)) == Enum.sort(fields) and
        Enum.all?(@uuid_fields, fn key -> valid_uuid?(envelope[key]) end) and
        valid_admission_versions?(envelope) and
        envelope.reason_code in @reasons and
        valid_admission_scope?(envelope, action_class)

    if valid?, do: {:ok, Map.put(envelope, :action_class, action_class)}, else: unavailable()
  end

  defp valid_admission_scope?(envelope, :identity_reconciliation) do
    valid_uuid?(envelope[:case_id]) and valid_uuid?(envelope[:canonical_grant_id]) and
      is_integer(envelope[:canonical_grant_version]) and envelope[:canonical_grant_version] > 0
  end

  defp valid_admission_scope?(envelope, :identity_recovery), do: valid_uuid?(envelope[:case_id])
  defp valid_admission_scope?(_envelope, _action_class), do: true

  defp valid_admission_versions?(envelope),
    do:
      is_integer(envelope.grant_version) and envelope.grant_version > 0 and
        is_integer(envelope.expected_version) and envelope.expected_version >= 0

  # E2 requires the surrounding source transaction. Replay compares the
  # supplied fields of the existing operation/type binding. Ash errors from
  # the create action are returned to the caller so it can roll back.
  @spec establish_outcome(map()) :: {:ok, EvidenceObligation.t()} | {:error, term()}
  def establish_outcome(envelope) when is_map(envelope) do
    with true <- Ash.DataLayer.in_transaction?(EvidenceObligation),
         true <- Enum.all?(Map.keys(envelope), &(&1 in @outcome_fields)),
         true <- envelope[:evidence_type] in @security_types,
         true <- valid_outcome_scope?(envelope),
         true <- valid_commercial_context?(envelope),
         true <- envelope[:outcome] in [:succeeded, :denied, :failed],
         true <- Enum.all?([:source_operation_id, :target_id], &valid_uuid?(envelope[&1])),
         true <- valid_outcome_actor?(envelope),
         {:ok, existing} <- read_outcome(envelope.source_operation_id, envelope.evidence_type) do
      create_or_replay_outcome(existing, envelope)
    else
      _ -> {:error, :evidence_outcome_unavailable}
    end
  end

  def establish_outcome(_), do: {:error, :evidence_outcome_unavailable}

  defp create_or_replay_outcome(nil, envelope),
    do:
      Ash.create(EvidenceObligation, envelope,
        action: :establish_identity_security,
        authorize?: false
      )

  defp create_or_replay_outcome(record, envelope) do
    if Map.take(record, Map.keys(envelope)) == envelope,
      do: {:ok, record},
      else: {:error, :evidence_outcome_unavailable}
  end

  defp read_outcome(operation_id, evidence_type) do
    EvidenceObligation
    |> Ash.Query.filter(source_operation_id == ^operation_id and evidence_type == ^evidence_type)
    |> Ash.read_one(authorize?: false)
  end

  defp valid_outcome_scope?(envelope) do
    if envelope[:evidence_type] in @recovery_types,
      do:
        valid_uuid?(envelope[:case_id]) and
          (envelope[:evidence_type] != :identity_recovery_review or
             valid_uuid?(envelope[:admission_id])),
      else: true
  end

  @commercial_labels %{
    "operation" => ~w(read issue revoke propose approve reject withdraw apply reconcile close),
    "view" => ~w(support finance payer recipient),
    "decision_state" => ~w(proposed approved rejected withdrawn invalidated expired applied),
    "role" => ~w(support finance commercial_grant_approver),
    "scope" => ~w(support_commercial_read finance_inspect finance_correct_propose
                   finance_correct_approve finance_correct_apply finance_reconcile finance_close
                   approve_finance_commercial_grant approve_support_commercial_grant),
    "reason" => ~w(security_review unused_component verified_excess denied),
    "policy" => ["fp002_v040"],
    "purpose" => ~w(commercial_case commercial_grant)
  }
  @commercial_references ~w(decision_id payment_id approval_grant_id attempted_grant_id refund_id target_grant_id attempted_decision_id checker_grant_id)

  if Mix.env() == :test do
    defp valid_commercial_context?(%{
           evidence_type: :identity_grant_revoked,
           case_id: case_id,
           session_id: session_id,
           grant_id: grant_id,
           outcome: :succeeded,
           commercial_context:
             %{
               "operation" => "revoke",
               "role" => "commercial_grant_approver",
               "scope" => scope,
               "approval_grant_id" => approval_id,
               "purpose" => "commercial_grant",
               "policy" => "fp002_v040"
             } = context
         }) do
      map_size(context) == 6 and
        scope in ~w(approve_finance_commercial_grant approve_support_commercial_grant) and
        Enum.all?([case_id, session_id, grant_id, approval_id], &valid_uuid?/1)
    end
  end

  defp valid_commercial_context?(%{evidence_type: type, commercial_context: context})
       when type in @fixture_security_types and is_map(context) do
    context["policy"] == "fp002_v040" and
      context["purpose"] in @commercial_labels["purpose"] and
      Enum.all?(context, &valid_commercial_field?/1)
  end

  defp valid_commercial_context?(envelope),
    do:
      envelope[:evidence_type] not in @fixture_security_types and
        is_nil(envelope[:commercial_context])

  defp valid_commercial_field?({key, value}) when key in @commercial_references,
    do: valid_uuid?(value)

  defp valid_commercial_field?({"binding", value}) when is_binary(value),
    do: byte_size(value) == 64 and match?({:ok, _}, Base.decode16(value, case: :lower))

  defp valid_commercial_field?({key, value}),
    do: value in Map.get(@commercial_labels, key, [])

  # Automatic recovery restriction has a case/source cause, not a human actor.
  # Preserve the named-actor requirement for every other security outcome.
  defp valid_outcome_actor?(%{evidence_type: :security_hold_placement, actor_id: nil} = envelope) do
    valid_uuid?(envelope[:case_id]) and envelope[:reason_code] == :verified_recovery and
      envelope[:outcome] == :succeeded and
      Enum.all?([:grant_id, :session_id, :admission_id], &is_nil(envelope[&1]))
  end

  defp valid_outcome_actor?(envelope), do: valid_uuid?(envelope[:actor_id])

  defp admission_action(:identity_reconciliation), do: :admit_reconciliation
  defp admission_action(:identity_recovery), do: :admit_recovery
  defp admission_action(_), do: :admit_security_hold_release

  defp valid_uuid?(id) do
    case Ecto.UUID.cast(id) do
      {:ok, ^id} when is_binary(id) -> true
      _ -> false
    end
  end

  defp unavailable, do: {:error, :evidence_admission_unavailable}
end
