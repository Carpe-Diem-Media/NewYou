defmodule NewYou.Audit do
  @moduledoc "Audit owns append-only admission and outcome assertions, never Identity authority or source replay."
  @doc "Confirm the fixed append-only provenance policy for existing Audit records. No history is remapped; this does not inspect individual records."
  @spec review_identity_reconciliation(String.t(), String.t()) :: {:ok, map()}
  def review_identity_reconciliation(candidate_id, canonical_id) do
    {:ok,
     %{
       "policy" => "preserve_immutable_provenance",
       "candidate_id" => candidate_id,
       "canonical_id" => canonical_id,
       "commands" => []
     }}
  end

  use Ash.Domain, otp_app: :new_you

  resources do
    resource NewYou.Audit.EvidenceObligation do
      define :establish_registration_obligation, action: :establish_registration
      define :get_evidence_obligation, action: :read, get_by: [:id]

      define :materialize_registration_evidence, action: :materialize_registration_evidence
    end

    resource NewYou.Audit.EvidenceRecord do
      define :get_evidence_record_by_obligation,
        action: :read,
        get_by: [:obligation_id],
        not_found_error?: false
    end

    resource NewYou.Audit.StudioEvent
    resource NewYou.Audit.PricingOutcome
    resource NewYou.Audit.PricingDenial
    resource NewYou.Audit.PricingAttempt
    resource NewYou.Audit.FixtureDisputeDisclosure
    resource NewYou.Audit.CandidateEvent
    resource NewYou.Audit.AssessmentPublication
    resource NewYou.Audit.AssessmentDisclosure
    resource NewYou.Audit.AssessmentDisclosureOutcome
  end

  @doc "Commit or replay the same minimised E1 attempt before the caller opens its protected source transaction."
  @spec admit_security_hold_release(map()) ::
          {:ok, NewYou.Audit.EvidenceRecord.t()} | {:error, :evidence_admission_unavailable}
  defdelegate admit_security_hold_release(envelope),
    to: NewYou.Audit.PrivilegedEvidence,
    as: :admit

  @doc "Commit a case-bound reconciliation E1 attempt independently of Identity apply."
  @spec admit_reconciliation(map()) ::
          {:ok, NewYou.Audit.EvidenceRecord.t()} | {:error, :evidence_admission_unavailable}
  def admit_reconciliation(envelope),
    do: NewYou.Audit.PrivilegedEvidence.admit(envelope, :identity_reconciliation)

  @doc "Commit a case-bound recovery E1 attempt independently of Identity recovery completion."
  @spec admit_recovery(map()) ::
          {:ok, NewYou.Audit.EvidenceRecord.t()} | {:error, :evidence_admission_unavailable}
  def admit_recovery(envelope),
    do: NewYou.Audit.PrivilegedEvidence.admit(envelope, :identity_recovery)

  @doc "Establish selected security E2 work inside the owning source transaction. Executor recovery never calls Identity."
  @spec establish_identity_security_obligation(map()) ::
          {:ok, NewYou.Audit.EvidenceObligation.t()} | {:error, term()}
  defdelegate establish_identity_security_obligation(envelope),
    to: NewYou.Audit.PrivilegedEvidence,
    as: :establish_outcome

  if Mix.env() == :test do
    require Ash.Query

    alias NewYou.Audit.{
      AssessmentDisclosure,
      AssessmentDisclosureOutcome,
      AssessmentObservation,
      CandidateEvent
    }

    alias NewYou.Temperament.{CandidateReview, CandidateApproval}

    # The committed admission itself is the E2 obligation until its one
    # outcome exists. No job or browser state is needed to find interrupted sends.
    @doc false
    def pending_assessment_disclosures(candidate_id) do
      AssessmentDisclosure
      |> Ash.Query.filter(candidate_id == ^candidate_id and not exists(outcome, true))
      |> Ash.Query.sort(id: :asc)
      |> Ash.Query.limit(20)
      |> Ash.Query.select([:id])
      |> Ash.read(authorize?: false)
      |> case do
        {:ok, rows} -> {:ok, Enum.map(rows, & &1.id)}
        error -> error
      end
    end

    @doc false
    def settle_assessment_disclosure(id, observation)
        when observation in [:response_sent, :unknown] do
      Ash.transact(AssessmentDisclosure, fn ->
        admission =
          AssessmentDisclosure |> Ash.Query.filter(id == ^id) |> Ash.Query.lock(:for_update)

        with {:ok, %AssessmentDisclosure{}} <- Ash.read_one(admission, authorize?: false),
             {:ok, %{} = receipt} <-
               AssessmentObservation.project(id, append_observation(id, observation)) do
          receipt
        else
          _ -> {:error, :unavailable}
        end
      end)
    end

    defp append_observation(id, observation) do
      case Ash.get(AssessmentDisclosureOutcome, id, authorize?: false, not_found_error?: false) do
        {:ok, nil} ->
          Ash.create(AssessmentDisclosureOutcome, %{disclosure_id: id, observation: observation},
            action: :settle,
            authorize?: false
          )

        {:ok, %{observation: ^observation}} = replay ->
          replay

        _ ->
          {:error, :unavailable}
      end
    end

    @doc false
    def admit_assessment_disclosure(access, row, locale, fields) do
      with true <- Ash.DataLayer.in_transaction?(NewYou.Audit.AssessmentDisclosure),
           {:ok, auth} <- NewYou.Identity.PrivilegedAccess.assessment_authority(access),
           true <- auth.author_id == row.author_id and auth.scope == access.scope,
           true <- auth.scope not in [:en, :af] or Atom.to_string(auth.scope) == locale do
        attrs =
          Map.take(auth, [:actor_id, :author_id, :grant_id, :grant_version])
          |> Map.merge(%{
            candidate_id: row.id,
            digest: row.digest,
            locale: locale,
            field_set: fields
          })

        Ash.create(NewYou.Audit.AssessmentDisclosure, attrs, action: :admit, authorize?: false)
      else
        _ -> {:error, :unavailable}
      end
    end

    @doc false
    def record_publication(access, attrs) do
      with true <- Ash.DataLayer.in_transaction?(NewYou.Audit.AssessmentPublication),
           true <- NewYou.Temperament.Publications.recorded?(attrs),
           true <- NewYou.Content.AssessmentRelease.recorded?(attrs),
           {:ok, %{scope: :publish} = auth} <-
             NewYou.Identity.PrivilegedAccess.assessment_authority(access, attrs.stage, []),
           true <-
             Map.take(attrs, [:actor_id, :author_id, :grant_id, :grant_version]) ==
               Map.drop(auth, [:scope, :accounts]) do
        Ash.create(NewYou.Audit.AssessmentPublication, attrs, action: :record, authorize?: false)
      end
    end

    @doc false
    def publication_recorded?(attrs) do
      query =
        Ash.Query.filter(
          NewYou.Audit.AssessmentPublication,
          candidate_id == ^attrs.candidate_id and stage == ^attrs.stage
        )

      case Ash.read_one(query, authorize?: false) do
        {:ok, %{} = event} -> Map.take(event, Map.keys(attrs)) == attrs
        _ -> false
      end
    end

    @doc false
    def record_candidate_event(%resource{} = review, stage)
        when resource in [
               CandidateReview,
               NewYou.Content.CandidateReview,
               NewYou.Content.AssessmentInterpretationReview
             ] and
               stage in [:reviewed, :approved] do
      attrs = %{
        review_id: review.id,
        actor_id: review.actor_id,
        grant_id: review.grant_id,
        stage: stage
      }

      with true <- Ash.DataLayer.in_transaction?(CandidateEvent),
           {:ok, source} <- Ash.get(resource, review.id, authorize?: false),
           true <- source.actor_id == review.actor_id and source.grant_id == review.grant_id,
           true <- decision_present?(review, stage),
           {:ok, _} <- Ash.create(CandidateEvent, attrs, action: :record, authorize?: false) do
        # TEST owner pre-commit checkpoint: no actor, source, content or
        # credentials in telemetry. Exact concurrency proofs can hold the
        # top-level transaction without violating its no-nested-review guard.
        :telemetry.execute([:new_you, :audit, :candidate_event, :checkpoint], %{}, %{stage: stage})

        :ok
      else
        _ -> {:error, :unavailable}
      end
    end

    def record_candidate_event(_, _), do: {:error, :unavailable}

    defp decision_present?(_, :reviewed), do: true

    defp decision_present?(review, :approved) do
      resource =
        case review do
          %CandidateReview{} ->
            CandidateApproval

          %NewYou.Content.CandidateReview{} ->
            NewYou.Content.CandidateApproval

          %NewYou.Content.AssessmentInterpretationReview{} ->
            NewYou.Content.AssessmentInterpretationApproval
        end

      Ash.exists(Ash.Query.filter(resource, review_id == ^review.id), authorize?: false) ==
        {:ok, true}
    end

    @doc false
    def require_candidate_event(review, stage) do
      query =
        Ash.Query.filter(
          CandidateEvent,
          review_id == ^review.id and actor_id == ^review.actor_id and
            grant_id == ^review.grant_id and stage == ^stage
        )

      with {:ok, true} <- Ash.exists(query, authorize?: false), do: :ok
    end
  end
end
