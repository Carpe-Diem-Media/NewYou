if Mix.env() == :test do
  defmodule NewYou.Temperament.Deliveries do
    @moduledoc """
    Complete private native TEST report availability, exact original held
    consumption and minimal history in one short owner-composed transaction.
    No participant open, notification, job or provider effect is a trigger.
    """
    require Ash.Query
    alias NewYou.Entitlements
    alias NewYou.Commerce.AssessmentAdmissions

    alias NewYou.Temperament.{
      AssessmentAvailability,
      AssessmentDeliveryHistory,
      AssessmentReport,
      AssessmentResult,
      Attempt,
      Candidate,
      CandidatePackage,
      Reports,
      PresentedQuestions,
      SubmissionInput
    }

    alias NewYou.Proof.PlanPaymentObservation

    @denied {:error, :unavailable}
    @history_fields [
      :id,
      :recipient_id,
      :purchase_id,
      :right_id,
      :claim_id,
      :successful_at,
      :authority_receipt_digest
    ]

    @doc false
    # Existing TEST owner clocks allow isolated exact civil-anniversary
    # progression without moving the machine clock. No caller-supplied time
    # is accepted; regular TEST owner invocations sample the wall clock.
    def owner_clock, do: Process.get({__MODULE__, :clock}, DateTime.utc_now())

    @doc false
    def deliver(row, right, operation, authority, reauthorize),
      do: deliver_source(row, right, operation, authority, reauthorize, :neutral)

    @doc "Dedicated receipt-bound external fictional TEST availability through the same atomic owner."
    def deliver_external(row, right, binding, operation, authority, reauthorize),
      do: deliver_source(row, right, operation, authority, reauthorize, {:external, binding})

    defp deliver_source(row, right, operation, authority, reauthorize, source_scope) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           :ok <- reauthorize.(),
           :ok <-
             AssessmentAdmissions.verify_ordinary_cutoff_locked(
               row.purchase_id,
               row.right_id,
               row.claim_id
             ),
           {:ok, result, report} <- prepared(row),
           :ok <- verify_report(source_scope, row, right, result, report),
           {:ok, digest} <-
             delivery_authority(row, right, result, report, operation, authority, source_scope) do
        case row.state do
          :active ->
            establish(row, right, result, report, operation, digest, reauthorize, source_scope)

          :delivered ->
            replay(row, right, result, report, operation, digest, reauthorize, source_scope)

          _ ->
            @denied
        end
      else
        _ -> @denied
      end
    end

    defp establish(
           row,
           %{state: :held_unconsumed, consumed_delivery_id: nil} = right,
           result,
           report,
           operation,
           digest,
           reauthorize,
           source_scope
         ) do
      with true <- is_nil(row.delivery_id) and not is_nil(row.frozen_method_id),
           :ok <- reauthorize.(),
           attrs = %{
             id: Ecto.UUID.generate(),
             attempt_id: row.id,
             report_id: report.id,
             recipient_id: row.recipient_id,
             purchase_id: row.purchase_id,
             right_id: row.right_id,
             claim_id: row.claim_id,
             operation_id: operation,
             successful_at: owner_clock(),
             authority_receipt_digest: digest
           },
           {:ok, available} <-
             Ash.create(AssessmentAvailability, attrs, action: :establish, authorize?: false),
           # Qualify the actual owner retrieval contract while the original
           # held right is still valid. No user visit/read event is necessary.
           {:ok, _projection} <-
             authorized_projection(
               available,
               row,
               right,
               result,
               report,
               reauthorize,
               source_scope
             ),
           {:ok, _history} <-
             Ash.create(AssessmentDeliveryHistory, Map.take(available, @history_fields),
               action: :record,
               authorize?: false
             ),
           {:ok, consumed} <- Entitlements.consume_assessment_locked(right, available.id),
           {:ok, delivered} <-
             Ash.update(row, %{delivery_id: available.id},
               action: :mark_delivered,
               authorize?: false
             ),
           :ok <- reauthorize.(),
           {:ok, _} <-
             authorized_projection(
               available,
               delivered,
               consumed,
               result,
               report,
               reauthorize,
               source_scope
             ) do
        acknowledgement(available)
      else
        _ -> @denied
      end
    end

    defp establish(_, _, _, _, _, _, _, _), do: @denied

    defp replay(row, right, result, report, operation, digest, reauthorize, source_scope) do
      with {:ok, %AssessmentAvailability{} = available} <-
             Ash.get(AssessmentAvailability, row.delivery_id, authorize?: false),
           true <-
             available.operation_id == operation and available.authority_receipt_digest == digest,
           {:ok, _} <-
             authorized_projection(
               available,
               row,
               right,
               result,
               report,
               reauthorize,
               source_scope
             ) do
        acknowledgement(available)
      else
        _ -> @denied
      end
    end

    @doc false
    def read(row, right, delivery_id, reauthorize),
      do: read_source(row, right, delivery_id, reauthorize, :neutral, :report)

    @doc false
    def read_metadata(row, right, delivery_id, reauthorize),
      do: read_source(row, right, delivery_id, reauthorize, :neutral, :metadata)

    @doc """
    Internal neutral-only own submitted-label projection. Call inside the same
    original committed delivery read transaction with its owner locks; never
    re-open an attempt, calculate a result, or disclose its report/feedback.
    """
    def read_answers(row, right, binding, delivery_id, reauthorize) do
      locale = row.locale

      with %{state: :available, locale: ^locale} <- read(row, right, delivery_id, reauthorize),
           {:ok, %Candidate{} = candidate} <-
             Ash.get(Candidate, row.candidate_id, authorize?: false),
           true <- exact_frozen_source?(row, candidate, binding),
           {:ok, labels} <-
             SubmissionInput.review(candidate.subject, binding, locale, row.frozen_revision, %{
               binding: binding,
               locale: locale,
               revision: row.revision,
               answers: row.answers
             }),
           :ok <- retained_labels_checkpoint(),
           # Revalidate all current owner facts, including Content authority
           # and original consumed receipt, after deriving the label projection.
           # Both reads are internal in the same owning transaction, not nested
           # public calls, and neither report projection leaves this boundary.
           %{state: :available, locale: ^locale} <- read(row, right, delivery_id, reauthorize) do
        %{locale: locale, rows: labels}
      else
        _ -> @denied
      end
    end

    @doc """
    Internal external-only committed own original submitted-label projection.
    Both current owner reads stay inside this exact transaction; no report body,
    score, feedback, selected identifier or raw receipt escapes this boundary.
    Ordinary held-only rendering and all existing neutral reads are unchanged.
    """
    def read_external_answers(row, right, binding, delivery_id, reauthorize) do
      locale = row.locale

      with %{state: :available, locale: ^locale} <-
             read_external(row, right, binding, delivery_id, reauthorize),
           {:ok, %Candidate{} = candidate} <-
             Ash.get(Candidate, row.candidate_id, authorize?: false),
           true <- exact_external_frozen_source?(row, candidate, binding),
           {:ok, labels} <-
             PresentedQuestions.review_external_delivered(candidate, binding, row, right),
           :ok <- retained_labels_checkpoint(),
           %{state: :available, locale: ^locale} <-
             read_external(row, right, binding, delivery_id, reauthorize) do
        %{locale: locale, rows: labels}
      else
        _ -> @denied
      end
    end

    defp exact_external_frozen_source?(row, candidate, binding) do
      with true <- frozen_input_matches?(row, binding),
           true <- external_candidate_matches?(row, candidate, binding),
           {:ok, %{method: method, method_pin: pin}} <-
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id) do
        pin.id == row.frozen_method_id and pin.version == row.frozen_method_version and
          pin.digest == row.frozen_method_digest and
          method.locale_digests[row.locale] == row.frozen_source_digest
      else
        _ -> false
      end
    end

    defp external_candidate_matches?(row, candidate, binding) do
      candidate.id == row.candidate_id and candidate.id == binding.id and
        candidate.author_id == row.author_id and candidate.version == binding.version and
        candidate.digest == binding.digest and candidate.subject["source"] == "external-test-v1"
    end

    # TEST-only stage witness before the final live owner check; an actual
    # waiting handler must never make an expired session eligible for disclosure.
    defp retained_labels_checkpoint do
      :telemetry.execute([:new_you, :temperament, :retained_answers, :checkpoint], %{}, %{
        stage: :projection_ready
      })
    end

    defp exact_frozen_source?(row, candidate, binding) do
      with true <- frozen_input_matches?(row, binding),
           true <- neutral_candidate_matches?(row, candidate, binding),
           {:ok, %{method: method, method_pin: pin}} <-
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id) do
        pin.id == row.frozen_method_id and pin.version == row.frozen_method_version and
          pin.digest == row.frozen_method_digest and
          method.locale_digests[row.locale] == row.frozen_source_digest
      else
        _ -> false
      end
    end

    defp frozen_input_matches?(row, binding) do
      row.state == :delivered and row.revision == row.frozen_revision and
        row.frozen_candidate_digest == binding.digest
    end

    defp neutral_candidate_matches?(row, candidate, binding) do
      candidate.id == row.candidate_id and candidate.id == binding.id and
        candidate.author_id == row.author_id and candidate.version == binding.version and
        candidate.digest == binding.digest and candidate.subject["source"] == "neutral-test-v1"
    end

    @doc "Exact historical external report read only after original delivery and consumption."
    def read_external(row, right, binding, delivery_id, reauthorize),
      do: read_source(row, right, delivery_id, reauthorize, {:external, binding}, :report)

    defp read_source(row, right, delivery_id, reauthorize, source_scope, projection_kind) do
      with true <-
             Ash.DataLayer.in_transaction?(Attempt) and row.state == :delivered and
               row.delivery_id == delivery_id,
           :ok <-
             AssessmentAdmissions.verify_ordinary_cutoff_locked(
               row.purchase_id,
               row.right_id,
               row.claim_id
             ),
           {:ok, result, report} <- prepared(row),
           {:ok, %AssessmentAvailability{} = available} <-
             Ash.get(AssessmentAvailability, delivery_id, authorize?: false),
           {:ok, projection} <-
             authorized_projection(
               available,
               row,
               right,
               result,
               report,
               reauthorize,
               source_scope,
               projection_kind
             ) do
        projection
      else
        _ -> @denied
      end
    end

    @doc false
    # Entitlements alone owns consumption. It rereads this exact minimum fact
    # from actual private availability and separate retained history, while
    # holding the original Purchase/right lock and before consuming it.
    def delivery_fact_locked(delivery_id, right) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentAvailability),
           {:ok, %AssessmentAvailability{} = available} <-
             Ash.get(AssessmentAvailability, delivery_id, authorize?: false),
           true <- same_right?(available, right),
           :ok <- history_matches(available) do
        {:ok, %{successful_at: available.successful_at}}
      else
        _ -> @denied
      end
    end

    defp prepared(row) do
      with {:ok, %AssessmentResult{} = result} <-
             AssessmentResult
             |> Ash.Query.filter(attempt_id == ^row.id)
             |> Ash.read_one(authorize?: false),
           true <-
             result.submission_operation_id == row.submission_operation_id and
               result.frozen_revision == row.frozen_revision,
           {:ok, %AssessmentReport{} = report} <-
             AssessmentReport
             |> Ash.Query.filter(result_id == ^result.id)
             |> Ash.read_one(authorize?: false) do
        {:ok, result, report}
      else
        _ -> @denied
      end
    end

    defp authorized_projection(
           available,
           row,
           right,
           result,
           report,
           reauthorize,
           source_scope,
           projection_kind \\ :report
         ) do
      with true <- exact_availability?(available, row, right, report),
           :ok <- reauthorize.(),
           :ok <- verify_report(source_scope, row, right, result, report),
           :ok <- right_matches(available, row, right),
           :ok <- reauthorize.() do
        {:ok, projection(available, report, projection_kind)}
      else
        _ -> @denied
      end
    end

    # Share every existing exact consumed/current owner check; only the
    # final projection differs. No report body leaves the metadata read.
    defp projection(available, _report, :metadata),
      do: %{delivery_ref: available.id, successful_at: available.successful_at}

    defp projection(available, report, :report),
      do: %{
        state: :available,
        delivery_ref: available.id,
        report_ref: report.id,
        successful_at: available.successful_at,
        locale: report.locale,
        generated_on: report.generated_on,
        sections: report.sections
      }

    defp verify_report(:neutral, _row, _right, result, report),
      do: Reports.verify_candidate(result, report)

    defp verify_report({:external, binding}, row, right, result, report),
      do: Reports.verify_external_delivery_candidate(result, report, row, binding, right)

    defp right_matches(_, %{state: :active, delivery_id: nil}, %{
           state: :held_unconsumed,
           consumed_delivery_id: nil
         }),
         do: :ok

    defp right_matches(available, %{state: :delivered, delivery_id: id}, %{
           state: :consumed,
           consumed_delivery_id: id,
           consumed_at: at
         })
         when id == available.id and at == available.successful_at, do: history_matches(available)

    defp right_matches(_, _, _), do: @denied

    defp same_right?(available, right),
      do:
        available.right_id == right.id and available.purchase_id == right.purchase_id and
          available.recipient_id == right.recipient_id and available.claim_id == right.claim_id

    defp exact_availability?(available, row, right, report),
      do:
        same_right?(available, right) and available.attempt_id == row.id and
          available.report_id == report.id and
          row.recipient_id == right.recipient_id and row.claim_id == right.claim_id and
          row.right_id == right.id

    defp history_matches(available) do
      with {:ok, %AssessmentDeliveryHistory{} = history} <-
             Ash.get(AssessmentDeliveryHistory, available.id, authorize?: false),
           true <- Map.take(history, @history_fields) == Map.take(available, @history_fields),
           true <- history.retention_class == :synthetic_minimum_history do
        :ok
      else
        _ -> @denied
      end
    end

    defp delivery_authority(row, right, result, report, operation, proof, source_scope) do
      expected = %{
        scope: :assessment_native_delivery_initial,
        retention_class: :synthetic_minimum_history,
        recipient_id: row.recipient_id,
        purchase_id: row.purchase_id,
        right_id: right.id,
        claim_id: row.claim_id,
        attempt_id: row.id,
        result_id: result.id,
        report_id: report.id,
        operation_id: operation,
        source_digest: result.source_digest,
        method_digest: result.method_digest,
        interpretation_digest: report.interpretation_digest,
        language_digest: report.language_digest
      }

      expected = authority_scope(expected, source_scope, row, right, result, report)

      case PlanPaymentObservation.verify(proof) do
        {:ok, ^expected} ->
          {:ok,
           Base.encode16(
             :crypto.hash(:sha256, :erlang.term_to_binary(expected, [:deterministic])),
             case: :lower
           )}

        _ ->
          @denied
      end
    end

    defp authority_scope(expected, :neutral, _row, _right, _result, _report), do: expected

    defp authority_scope(expected, {:external, binding}, _row, right, result, report) do
      Map.merge(expected, %{
        scope: :assessment_external_native_delivery_initial,
        payment_id: right.payment_id,
        candidate_id: result.candidate_id,
        candidate_version: result.candidate_version,
        candidate_digest: result.candidate_digest,
        candidate_reviews: binding.reviews,
        method_id: result.method_id,
        method_version: result.method_version,
        locale: result.locale,
        interpretation_id: report.interpretation_id,
        language_version: report.language_version
      })
    end

    defp acknowledgement(available),
      do: %{
        state: :delivered,
        id: available.attempt_id,
        delivery_ref: available.id,
        successful_at: available.successful_at,
        operation_id: available.operation_id
      }
  end
end
