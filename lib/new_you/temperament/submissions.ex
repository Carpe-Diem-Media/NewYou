if Mix.env() == :test do
  defmodule NewYou.Temperament.Submissions do
    @moduledoc """
    Internal TEST helper called only by the existing locked attempt owner.
    The complete saved choices are never caller-provided. An accepted freeze
    and minimum Commerce cutoff receipt are one transaction; a later
    recoverable raw result is not report availability or consumption.
    """

    alias NewYou.Commerce.AssessmentAdmissions

    alias NewYou.Temperament.{
      AssessmentResult,
      Attempt,
      Candidate,
      CandidatePackage,
      ExternalAssessmentParticipant,
      PresentedQuestions,
      Progress,
      UnitScoring
    }

    require Ash.Query

    @denied {:error, :unavailable}

    def accept(row, binding, right, request, clock, reauthorize),
      do: accept_source(row, binding, right, request, clock, reauthorize, :neutral)

    @doc "Internal owner-only external recipient freeze using the same immutable Commerce cutoff."
    def accept_external(row, binding, right, request, clock, reauthorize),
      do: accept_source(row, binding, right, request, clock, reauthorize, {:external, right})

    defp accept_source(row, binding, right, request, clock, reauthorize, source_scope) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           true <- owns_claim?(row, right),
           true <-
             request.binding == binding and request.locale == row.locale and
               request.revision == row.revision do
        if is_nil(row.accepted_at) do
          freeze(row, binding, request.operation_id, clock, reauthorize, source_scope)
        else
          replay(row, binding, request.operation_id, reauthorize, source_scope)
        end
      else
        _ -> @denied
      end
    end

    @doc "Read only the complete saved neutral selection labels at the exact current revision."
    def review(row, binding, right, revision, reauthorize) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           true <- owns_claim?(row, right) and row.revision == revision,
           {:ok, candidate, _, _} <- method_context(row, binding, :neutral),
           true <- candidate.subject["source"] == "neutral-test-v1",
           {:ok, rows} <-
             NewYou.Temperament.SubmissionInput.review(
               candidate.subject,
               binding,
               row.locale,
               revision,
               Progress.view(row, binding)
             ),
           :ok <- reauthorize.() do
        %{
          state: :review,
          id: row.id,
          binding: binding,
          locale: row.locale,
          revision: revision,
          rows: rows
        }
      else
        _ -> @denied
      end
    end

    @doc "Read only the complete saved external selection labels under the exact existing owner scope."
    def review_external(row, binding, right, revision, reauthorize) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           true <- owns_claim?(row, right) and row.revision == revision,
           {:ok, candidate, _, _} <- method_context(row, binding, {:external, right}),
           {:ok, rows} <- PresentedQuestions.review_external(candidate, binding, row, right),
           :ok <- reauthorize.() do
        %{
          state: :review,
          id: row.id,
          binding: binding,
          locale: row.locale,
          revision: revision,
          rows: rows
        }
      else
        _ -> @denied
      end
    end

    @doc """
    Observe only the committed original external acceptance/cutoff and exact
    Content positive withdrawal status. Never score, prepare or deliver.
    Generic failure/denial is not an unavailable report fact.
    """
    def pending_external(row, binding, right, reauthorize) do
      with true <- Ash.DataLayer.in_transaction?(Attempt) and owns_claim?(row, right),
           true <- method_pinned?(row),
           %{state: :accepted_pending} <-
             replay(row, binding, row.submission_operation_id, reauthorize, {:external, right}),
           {:ok, state} <- external_pending_state(row, binding, right),
           :ok <- reauthorize.() do
        %{state: state, id: row.id}
      else
        _ -> @denied
      end
    end

    defp external_pending_state(row, binding, right) do
      case read_result(row.id) do
        {:ok, nil} ->
          {:ok, :accepted_pending}

        {:ok, %AssessmentResult{} = result} ->
          NewYou.Content.AssessmentInterpretations.external_pending_disposition_locked(
            result,
            row,
            binding,
            right
          )

        _ ->
          @denied
      end
    end

    @doc "Read only the existing accepted freeze and current original Commerce cutoff; no result preparation."
    def pending(row, binding, right, reauthorize) do
      with true <- Ash.DataLayer.in_transaction?(Attempt) and owns_claim?(row, right),
           true <- method_pinned?(row),
           %{state: :accepted_pending} <-
             replay(row, binding, row.submission_operation_id, reauthorize, :neutral) do
        %{state: :accepted_pending, id: row.id}
      else
        _ -> @denied
      end
    end

    defp freeze(row, binding, operation, clock, reauthorize, source_scope) do
      with true <- NewYou.Temperament.Attempts.open?(row, clock.()),
           {:ok, candidate, method, expected} <- method_context(row, binding, source_scope),
           :ok <- complete_choices(candidate, row, binding, source_scope),
           {:ok, _} <- score(row, method, expected),
           :ok <- reauthorize.(),
           at = clock.(),
           true <- NewYou.Temperament.Attempts.open?(row, at),
           {:ok, frozen} <-
             Ash.update(row, freeze_attrs(row, binding, operation, expected, at),
               action: :freeze_submission,
               authorize?: false
             ),
           :ok <-
             AssessmentAdmissions.record_ordinary_cutoff_locked(
               row.purchase_id,
               row.right_id,
               row.claim_id
             ),
           :ok <- reauthorize.() do
        receipt(frozen)
      else
        _ -> @denied
      end
    end

    defp replay(row, binding, operation, reauthorize, source_scope) do
      with true <-
             method_pinned?(row) and row.submission_operation_id == operation and
               row.frozen_revision == row.revision and
               row.frozen_candidate_digest == binding.digest,
           {:ok, _, _, expected} <- method_context(row, binding, source_scope),
           true <- pin_matches?(row, expected),
           :ok <-
             AssessmentAdmissions.verify_ordinary_cutoff_locked(
               row.purchase_id,
               row.right_id,
               row.claim_id
             ),
           :ok <- reauthorize.() do
        receipt(row)
      else
        _ -> @denied
      end
    end

    defp receipt(row),
      do: %{
        state: :accepted_pending,
        id: row.id,
        operation_id: row.submission_operation_id,
        revision: row.frozen_revision,
        accepted_at: row.accepted_at
      }

    def recover(row, binding, right, reauthorize),
      do: recover_source(row, binding, right, reauthorize, :neutral)

    @doc "Internal owner-only exact immutable raw result recovery for the external receipt."
    def recover_external(row, binding, right, reauthorize),
      do: recover_source(row, binding, right, reauthorize, {:external, right})

    defp recover_source(row, binding, right, reauthorize, source_scope) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           true <- owns_claim?(row, right) and method_pinned?(row),
           true <-
             row.frozen_revision == row.revision and row.frozen_candidate_digest == binding.digest,
           :ok <-
             AssessmentAdmissions.verify_ordinary_cutoff_locked(
               row.purchase_id,
               row.right_id,
               row.claim_id
             ),
           {:ok, candidate, method, expected} <- method_context(row, binding, source_scope),
           true <- pin_matches?(row, expected),
           {:ok, previous} <- read_result(row.id) do
        prepare_or_ack(previous, row, candidate.version, method, expected, reauthorize)
      else
        _ -> @denied
      end
    end

    # Preserve result completion independently from report preparation. The
    # original accepted result must already exist, and replay revalidates every
    # exact frozen method and owner guard before materializing report content.
    def prepare_report(row, binding, right, reauthorize) do
      with {:ok, %AssessmentResult{} = result} <- read_result(row.id),
           %{state: :result_prepared} <- recover(row, binding, right, reauthorize) do
        NewYou.Temperament.Reports.prepare(result, reauthorize)
      else
        _ -> @denied
      end
    end

    @doc "Prepare only a previously accepted exact external receipt-bound raw result's fictional report."
    def prepare_external_report(row, binding, right, reauthorize) do
      with {:ok, %AssessmentResult{} = result} <- read_result(row.id),
           %{state: :result_prepared} <- recover_external(row, binding, right, reauthorize) do
        NewYou.Temperament.Reports.prepare_external(result, row, binding, right, reauthorize)
      else
        _ -> @denied
      end
    end

    def accepted_cutoff_locked(purchase_id, right_id, claim_id),
      do: accepted_cutoff_source(purchase_id, right_id, claim_id, &method_pinned?/1)

    def accepted_cutoff_evidence_locked(purchase_id, right_id, claim_id),
      do: accepted_cutoff_source(purchase_id, right_id, claim_id, &cutoff_evidence?/1)

    defp accepted_cutoff_source(purchase_id, right_id, claim_id, eligible?) do
      if Ash.DataLayer.in_transaction?(Attempt) and not is_nil(claim_id) do
        with {:ok, %{id: ^purchase_id}} <-
               NewYou.Commerce.FixtureCorrectionSource.lock_purchase(purchase_id),
             {:ok, %Attempt{} = row} <-
               Attempt
               |> Ash.Query.filter(
                 purchase_id == ^purchase_id and right_id == ^right_id and claim_id == ^claim_id
               )
               |> Ash.Query.lock(:for_update)
               |> Ash.read_one(authorize?: false),
             true <- eligible?.(row) do
          {:ok, row.accepted_at}
        else
          _ -> @denied
        end
      else
        @denied
      end
    end

    defp read_result(id),
      do:
        AssessmentResult |> Ash.Query.filter(attempt_id == ^id) |> Ash.read_one(authorize?: false)

    defp prepare_or_ack(nil, row, version, method, expected, reauthorize) do
      with {:ok, result} <- score(row, method, expected),
           projection = result |> UnitScoring.Result.project() |> stored_projection(),
           :ok <- reauthorize.(),
           {:ok, _} <-
             Ash.create(
               AssessmentResult,
               Map.put(result_pins(row, version), :projection, projection),
               action: :prepare,
               authorize?: false
             ),
           :ok <- reauthorize.() do
        %{state: :result_prepared, id: row.id}
      else
        _ -> @denied
      end
    end

    defp prepare_or_ack(result, row, version, method, expected, reauthorize) do
      pins = result_pins(row, version)

      with true <- Map.take(result, Map.keys(pins)) == pins,
           {:ok, computed} <- score(row, method, expected),
           true <- stored_projection(UnitScoring.Result.project(computed)) == result.projection,
           :ok <- reauthorize.() do
        %{state: :result_prepared, id: row.id}
      else
        _ -> @denied
      end
    end

    defp result_pins(row, candidate_version) do
      %{
        attempt_id: row.id,
        submission_operation_id: row.submission_operation_id,
        candidate_id: row.candidate_id,
        candidate_version: candidate_version,
        candidate_digest: row.frozen_candidate_digest,
        method_id: row.frozen_method_id,
        method_version: row.frozen_method_version,
        method_digest: row.frozen_method_digest,
        source_digest: row.frozen_source_digest,
        locale: row.locale,
        frozen_revision: row.frozen_revision,
        accepted_at: row.accepted_at
      }
    end

    defp stored_projection(projection) do
      %{
        "raw" => projection.raw,
        "fractions" => Map.new(projection.fractions, fn {axis, {n, d}} -> {axis, [n, d]} end),
        # Sort only within an equal-score group for storage, never select a winner.
        "rank_groups" => Enum.map(projection.rank_groups, &Enum.sort/1)
      }
    end

    defp method_context(row, binding, source_scope) do
      with {:ok, %Candidate{} = candidate} <-
             Ash.get(Candidate, row.candidate_id, authorize?: false),
           true <-
             candidate.id == binding.id and candidate.digest == binding.digest and
               candidate.version == binding.version and candidate.author_id == row.author_id,
           true <- source_allowed?(candidate, row, binding, source_scope),
           {:ok, digest} <-
             CandidatePackage.validate_application(candidate.subject, candidate.author_id),
           true <- digest == binding.digest,
           {:ok, %{method: method, method_pin: pin}} <-
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id),
           source_digest when is_binary(source_digest) <- method.locale_digests[row.locale] do
        {:ok, candidate, method,
         %{pin: pin, revision: row.revision, locale: row.locale, source_digest: source_digest}}
      else
        _ -> @denied
      end
    end

    defp source_allowed?(%{subject: %{"source" => "neutral-test-v1"}}, _, _, :neutral), do: true

    defp source_allowed?(candidate, row, binding, {:external, right}),
      do:
        ExternalAssessmentParticipant.same_attempt_right?(row, right) and
          ExternalAssessmentParticipant.allowed?(candidate, binding, right, row.locale)

    defp source_allowed?(_, _, _, _), do: false

    defp complete_choices(candidate, row, binding, :neutral),
      do:
        PresentedQuestions.validate_complete(
          candidate.subject,
          binding,
          row.locale,
          Progress.view(row, binding)
        )

    defp complete_choices(candidate, row, binding, {:external, right}),
      do: PresentedQuestions.validate_complete_external(candidate, binding, row, right)

    defp score(row, method, expected),
      do:
        UnitScoring.score_pinned(
          method,
          expected,
          Map.put(expected, :choices, Map.to_list(row.answers))
        )

    defp freeze_attrs(row, binding, operation, expected, at) do
      %{
        accepted_at: at,
        submission_operation_id: operation,
        expected_revision: row.revision,
        expected_claim_id: row.claim_id,
        expected_candidate_id: row.candidate_id,
        expected_candidate_digest: binding.digest,
        frozen_method_id: expected.pin.id,
        frozen_method_version: expected.pin.version,
        frozen_method_digest: expected.pin.digest,
        frozen_source_digest: expected.source_digest
      }
    end

    defp owns_claim?(row, right),
      do:
        not is_nil(row.claim_id) and row.claim_id == right.claim_id and
          row.right_id == right.id and row.purchase_id == right.purchase_id

    # Generic submission/recovery is still active-only. Financial cutoff
    # verification also accepts one proven delivered native historical fact,
    # without reopening the attempt or regenerating its result/report.
    defp method_pinned?(%Attempt{state: :active} = row), do: full_method_fields?(row)
    defp method_pinned?(_), do: false

    defp cutoff_evidence?(%Attempt{state: :active} = row), do: method_pinned?(row)

    defp cutoff_evidence?(%Attempt{state: :delivered, delivery_id: id} = row)
         when not is_nil(id) do
      with true <- full_method_fields?(row),
           {:ok, %NewYou.Temperament.AssessmentDeliveryHistory{} = history} <-
             Ash.get(NewYou.Temperament.AssessmentDeliveryHistory, id, authorize?: false) do
        history.recipient_id == row.recipient_id and history.purchase_id == row.purchase_id and
          history.right_id == row.right_id and history.claim_id == row.claim_id
      else
        _ -> false
      end
    end

    defp cutoff_evidence?(_), do: false

    defp full_method_fields?(%Attempt{
           accepted_at: %DateTime{},
           frozen_method_id: id,
           frozen_method_version: version,
           frozen_method_digest: digest,
           frozen_source_digest: source
         })
         when is_binary(id) and is_integer(version) and is_binary(digest) and is_binary(source),
         do: true

    defp full_method_fields?(_), do: false

    defp pin_matches?(row, expected),
      do:
        row.frozen_method_id == expected.pin.id and
          row.frozen_method_version == expected.pin.version and
          row.frozen_method_digest == expected.pin.digest and
          row.frozen_source_digest == expected.source_digest and
          row.frozen_revision == expected.revision
  end
end
