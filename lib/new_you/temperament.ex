defmodule NewYou.Temperament do
  @moduledoc """
  Temperament owns declared profiles, explicit selection and paid Assessment delivery provenance.
  TEST-only publication binds a methodology to exact Content decisions.
  S1 exposes an authoritative history read backed by bounded TEST fixtures.
  """

  use Ash.Domain, otp_app: :new_you

  alias NewYou.Temperament.{AssessmentDeliveryEvidence, Declaration, ProfileSelection}

  require Ash.Query

  resources do
    resource AssessmentDeliveryEvidence
    resource NewYou.Temperament.Attempt
    resource NewYou.Temperament.AssessmentResult
    resource NewYou.Temperament.AssessmentReport
    resource NewYou.Temperament.AssessmentAvailability
    resource NewYou.Temperament.AssessmentDeliveryHistory
    resource Declaration
    resource ProfileSelection
    resource NewYou.Temperament.CurrentProfileSelection
    resource NewYou.Temperament.ProfileChoiceBinding
    resource NewYou.Temperament.Candidate
    resource NewYou.Temperament.CandidateReview
    resource NewYou.Temperament.CandidateApproval
    resource NewYou.Temperament.AssessmentPublication
  end

  if Mix.env() == :test do
    @doc "Start an exact, unclaimed synthetic Assessment for the current participant."
    @spec start_attempt(map(), map()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate start_attempt(credentials, request), to: NewYou.Temperament.Attempts

    @doc "Start the exact locally registered external TEST source for this synthetic recipient only."
    @spec start_external_attempt(map(), String.t(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate start_external_attempt(credentials, locale, operation),
      to: NewYou.Temperament.Attempts

    @doc "Read the dedicated external TEST attempt under live source and original-right authority."
    @spec external_attempt_status(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate external_attempt_status(credentials, id),
      to: NewYou.Temperament.Attempts,
      as: :external_status

    @doc """
    Explicitly settle the recipient's exact unfinished external TEST attempt at
    its original deadline. Only its matching original claim may be released;
    no background expiry, warning, technical or accepted-submit authority.
    """
    @spec expire_external_attempt(map(), Ecto.UUID.t()) ::
            {:ok, :expired} | {:error, :unavailable}
    defdelegate expire_external_attempt(credentials, id), to: NewYou.Temperament.Attempts

    @doc """
    Preserve the exact claimed external TEST attempt on independently signed
    synthetic technical failure while current and unfinished. This scoped
    hold cannot extend its deadline, release its right, reopen an attempt or
    authorize a remedy. A current exact preserved replay is read-only.
    """
    @spec preserve_external_attempt(term()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate preserve_external_attempt(evidence), to: NewYou.Temperament.Attempts

    @doc """
    Preserve exact saved external TEST custody only under a positively
    qualified original still-owed local staff Assessment restriction. Initial
    predeadline marker, current read-only replay; no exercise or remedy.
    """
    @spec preserve_external_owed_attempt(term()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate preserve_external_owed_attempt(evidence), to: NewYou.Temperament.Attempts

    @doc "Preserve exact original suspended external TEST technical custody during one acknowledged contested dispute; no exercise, remedy or reopening."
    @spec preserve_external_disputed_attempt(term()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate preserve_external_disputed_attempt(evidence), to: NewYou.Temperament.Attempts

    @doc """
    Close only the exact preserved external TEST obligation after qualified,
    acknowledged original local staff component settlement. Read-only exact
    retry; no credit, refund, remedy or participant access is granted.
    """
    @spec reconcile_external_attempt(term()) :: {:ok, :closed} | {:error, :unavailable}
    defdelegate reconcile_external_attempt(evidence), to: NewYou.Temperament.Attempts

    @doc "Resume the dedicated external TEST attempt under the same current authority."
    @spec resume_external_attempt(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate resume_external_attempt(credentials, id),
      to: NewYou.Temperament.Attempts,
      as: :external_resume

    @doc "Save only the exact external TEST revision, preserving the original right."
    @spec save_external_progress(map(), Ecto.UUID.t(), map()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate save_external_progress(credentials, id, input),
      to: NewYou.Temperament.Attempts,
      as: :external_save

    @doc "Project the dedicated locally registered external TEST locale; no generic browser route."
    @spec external_assessment_screen(map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate external_assessment_screen(credentials, id),
      to: NewYou.Temperament.Attempts,
      as: :external_screen

    @doc "Accept only complete persisted choices for the exact external recipient TEST source."
    @spec submit_external_attempt(map(), Ecto.UUID.t(), map()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate submit_external_attempt(credentials, id, input), to: NewYou.Temperament.Attempts

    @doc "Recover only the exact previously accepted external TEST raw result."
    @spec recover_external_submission(map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate recover_external_submission(credentials, id), to: NewYou.Temperament.Attempts

    @doc "Prepare/replay only the exact original external receipt-bound TEST fictional report."
    @spec recover_external_report(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate recover_external_report(credentials, id), to: NewYou.Temperament.Attempts

    @doc "Establish or exactly replay the original receipt-bound external fictional TEST availability."
    @spec deliver_external_report(map(), Ecto.UUID.t(), Ecto.UUID.t(), term()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate deliver_external_report(credentials, id, operation, authority),
      to: NewYou.Temperament.Attempts

    @doc "Read only the current own retained submitted labels of one committed neutral TEST delivery."
    @spec read_delivered_answers(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate read_delivered_answers(credentials, delivery_id), to: NewYou.Temperament.Attempts

    @doc "Read only one exact own committed external TEST delivery's original submitted labels."
    @spec read_external_delivered_answers(map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate read_external_delivered_answers(credentials, delivery_id),
      to: NewYou.Temperament.Attempts

    @doc "Read only the exact delivered external TEST report under current receipt authority."
    @spec read_external_delivered_report(map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate read_external_delivered_report(credentials, delivery_id),
      to: NewYou.Temperament.Attempts

    @doc "Discover the fixed external TEST journey using only its registered current original source."
    defdelegate external_participant_assessment(credentials, locale, view),
      to: NewYou.Temperament.Attempts

    @doc "Read only the current complete saved external revision under the exact owning receipt."
    defdelegate external_participant_review(credentials, locale, id, revision),
      to: NewYou.Temperament.Attempts

    @doc "Observe committed external accepted-pending or positively withdrawn report status without generating any result."
    defdelegate external_participant_pending(credentials, locale, view),
      to: NewYou.Temperament.Attempts

    @doc "Read the caller's current TEST attempt with its original publication pin."
    @spec attempt_status(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate attempt_status(credentials, id), to: NewYou.Temperament.Attempts

    @doc "Save one pinned scored selection or separate feedback against the current TEST revision."
    @spec save_progress(map(), Ecto.UUID.t(), map()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate save_progress(credentials, id, input), to: NewYou.Temperament.Attempts

    @doc "Accept complete saved selections only on the current bounded TEST owner path."
    @spec submit_attempt(map(), Ecto.UUID.t(), map()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate submit_attempt(credentials, id, input), to: NewYou.Temperament.Attempts

    @doc "Recover the exact frozen TEST result without exposing raw output or paid availability."
    @spec recover_submission(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate recover_submission(credentials, id), to: NewYou.Temperament.Attempts

    @doc "Prepare one immutable fictional TEST report from its already accepted result and exact approved interpretation."
    @spec recover_report(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate recover_report(credentials, id), to: NewYou.Temperament.Attempts

    @doc "Establish one actual complete qualifying synthetic TEST report delivery and exact original consumption."
    @spec deliver_report(map(), Ecto.UUID.t(), Ecto.UUID.t(), term()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate deliver_report(credentials, id, operation, authority),
      to: NewYou.Temperament.Attempts

    @doc """
    Read the current own committed historic synthetic TEST report.
    Never trigger consumption or return an enclosing transaction projection.
    """
    @spec read_delivered_report(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate read_delivered_report(credentials, delivery_id), to: NewYou.Temperament.Attempts

    @doc """
    Read a bounded synthetic neutral committed delivery metadata page.

    Each selected source is reauthorized independently and the bounded own
    inventory and current purpose are checked again before returning. This is
    not a multi-source atomic snapshot or a report/selection/release interface.
    """
    @spec list_retained_delivery_metadata(map(), %{limit: 1..16, cursor: binary() | nil}) ::
            {:ok, %{deliveries: [map()], next_cursor: binary() | nil}} | {:error, :unavailable}
    defdelegate list_retained_delivery_metadata(credentials, request),
      to: NewYou.Temperament.HistoryMetadata,
      as: :list

    @doc false
    defdelegate delivery_fact_locked(delivery_id, right), to: NewYou.Temperament.Deliveries

    @doc "Minimum source fact for the original Commerce cutoff transaction only."
    @spec accepted_submission_cutoff_locked(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, DateTime.t()} | {:error, :unavailable}
    defdelegate accepted_submission_cutoff_locked(purchase_id, right_id, claim_id),
      to: NewYou.Temperament.Submissions,
      as: :accepted_cutoff_locked

    @doc false
    defdelegate accepted_delivery_cutoff_evidence_locked(purchase_id, right_id, claim_id),
      to: NewYou.Temperament.Submissions,
      as: :accepted_cutoff_evidence_locked

    @doc "Discover the TEST participant attempt or reauthorize a server-selected screen reference."
    @spec participant_assessment(map(), String.t(), :home | :screen | {:screen, Ecto.UUID.t()}) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate participant_assessment(credentials, locale, view), to: NewYou.Temperament.Attempts

    @doc "Read only complete currently saved neutral answers at the exact owner revision."
    @spec participant_review(map(), String.t(), Ecto.UUID.t(), non_neg_integer()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate participant_review(credentials, locale, id, revision),
      to: NewYou.Temperament.Attempts

    @doc "Re-read actual committed accepted-pending without preparing a result or report."
    @spec participant_pending(map(), String.t(), :home | :screen | {:screen, Ecto.UUID.t()}) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate participant_pending(credentials, locale, view), to: NewYou.Temperament.Attempts

    @doc "Start from the single server-selected TEST purchase and synthetic publication."
    @spec start_participant_assessment(map(), String.t(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate start_participant_assessment(credentials, locale, operation),
      to: NewYou.Temperament.Attempts

    @doc "Retain the original TEST obligation on verified technical failure without extending admission."
    @spec preserve_attempt(term()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate preserve_attempt(evidence), to: NewYou.Temperament.Attempts

    @doc "Resume the current participant's open TEST attempt under live owner authority."
    @spec resume_attempt(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate resume_attempt(credentials, id), to: NewYou.Temperament.Attempts

    alias NewYou.Temperament.Candidates
    alias NewYou.Temperament.Publications

    @doc "Activate an exact, fully approved synthetic binding. Both language variants are required."
    @spec publish_candidate(map(), map()) :: {:ok, map()} | {:error, :unavailable}
    def publish_candidate(access, binding),
      do: Publications.transition(access, binding, :published)

    @doc "End new eligibility without invalidating existing historical pins."
    @spec retire_candidate(map(), map()) :: {:ok, :retired} | {:error, :unavailable}
    def retire_candidate(access, binding), do: Publications.transition(access, binding, :retired)

    @doc "Suppress current use, including for a previously retired version."
    @spec withdraw_candidate(map(), map()) :: {:ok, :withdrawn} | {:error, :unavailable}
    def withdraw_candidate(access, binding),
      do: Publications.transition(access, binding, :withdrawn)

    @doc "Resolve a TEST binding at this instant. This is not admission or a reusable permit."
    @spec eligible_version(Ecto.UUID.t(), String.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate eligible_version(author_id, locale), to: Publications

    @typep decision :: {:ok, map()} | {:error, :unavailable}

    @doc "Append a neutral, inert candidate to the synthetic author’s version stream."
    @spec create_candidate(map(), map(), Ecto.UUID.t()) :: decision()
    defdelegate create_candidate(access, subject, id), to: Candidates, as: :create

    @doc "Record an independent methodology review against the supplied exact subject."
    @spec review_candidate(map(), Ecto.UUID.t(), map(), Ecto.UUID.t()) :: decision()
    def review_candidate(access, id, subject, request),
      do: Candidates.review(access, id, subject, request)

    @doc "Confirm the exact reviewed method without publishing or activating it."
    @spec approve_candidate(map(), Ecto.UUID.t(), String.t()) :: decision()
    def approve_candidate(access, request, digest),
      do: Candidates.approve(access, request, digest)
  end

  @type colour :: :red | :yellow | :green | :blue
  @type origin :: :self_reported | :book_derived
  @type profile :: %{
          id: Ecto.UUID.t(),
          origin: origin(),
          primary: colour(),
          secondary: colour() | nil
        }
  @type declaration_input :: %{
          required(:operation_id) => Ecto.UUID.t(),
          required(:origin) => origin(),
          required(:primary) => colour(),
          optional(:secondary) => colour() | nil
        }
  @typep unavailable :: {:error, :profile_unavailable}

  @doc """
  Append an owned declaration without selecting it. Requires a current canonical
  session, TEST Plan purchase and explicit synthetic purpose. The same operation
  and payload return the original ID. Invalid or unconfirmed requests disclose no facts.
  """
  @spec declare(map(), Ecto.UUID.t(), declaration_input()) :: {:ok, Ecto.UUID.t()} | unavailable()
  defdelegate declare(credentials, purchase, input), to: NewYou.Temperament.Declarations

  @doc """
  Explicitly choose one eligible declaration under the same current authority.
  Replay acknowledges the original choice without making it current again.
  """
  @spec select_profile(map(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Ecto.UUID.t()} | unavailable()
  defdelegate select_profile(credentials, purchase, declaration, operation),
    to: NewYou.Temperament.Declarations

  @doc """
  Open or resume the synthetic declaration journey under the same current
  authority as a declaration. Return the confirmed offer, the explicit choice
  for this purchase and the latest other saved profile, without selecting it.
  Missing authority returns no profile or commercial facts.
  """
  @spec declaration_journey(map(), Ecto.UUID.t()) ::
          {:ok, %{product: :plan | :bundle, current: profile() | nil, saved: profile() | nil}}
          | unavailable()
  defdelegate declaration_journey(credentials, purchase), to: NewYou.Temperament.Declarations

  @doc """
  Return only the current explicit choice for this authorized TEST recipient and
  purchase. Missing, foreign, unselected and ineligible choices are indistinguishable.
  """
  @spec selected_profile(map(), Ecto.UUID.t()) :: {:ok, profile()} | unavailable()
  defdelegate selected_profile(credentials, purchase), to: NewYou.Temperament.Declarations

  if Mix.env() == :test do
    @doc "Read the exact same-bundle neutral TEST eligible profile choice or current digital selection."
    @spec profile_choice(map(), Ecto.UUID.t(), Ecto.UUID.t()) :: {:ok, map()} | unavailable()
    defdelegate profile_choice(credentials, purchase, delivery),
      to: NewYou.Temperament.Declarations

    @doc "Confirm one exact current neutral TEST digital offer or retain its eligible incumbent."
    @spec confirm_profile_choice(map(), Ecto.UUID.t(), Ecto.UUID.t(), map()) ::
            {:ok, map()} | unavailable()
    defdelegate confirm_profile_choice(credentials, purchase, delivery, input),
      to: NewYou.Temperament.Declarations

    @doc "Erase all TEST attempts only under terminal Privacy authority."
    @spec erase_attempts_locked(Ecto.UUID.t()) :: :ok | {:error, :profile_unavailable}
    def erase_attempts_locked(id) do
      with :erase <- NewYou.Privacy.SyntheticSuppression.attempt_status_locked(id),
           %Ash.BulkResult{status: :success} <-
             NewYou.Temperament.Attempt
             |> Ash.Query.filter(recipient_id == ^id)
             |> Ash.bulk_destroy(:erase, %{}, strategy: :atomic, authorize?: false) do
        :ok
      else
        _ -> {:error, :profile_unavailable}
      end
    end

    @doc "Erase all TEST declarations and dependent choices only under terminal Privacy authority."
    @spec erase_declarations_locked(Ecto.UUID.t()) :: :ok | {:error, :profile_unavailable}
    def erase_declarations_locked(id) do
      with :erase <- NewYou.Privacy.SyntheticSuppression.declaration_status_locked(id),
           %Ash.BulkResult{status: :success} <-
             Declaration
             |> Ash.Query.filter(recipient_id == ^id)
             |> Ash.bulk_destroy(:erase, %{}, strategy: :atomic, authorize?: false) do
        :ok
      else
        _ -> {:error, :profile_unavailable}
      end
    end
  end

  @doc """
  Review an Identity reconciliation pair for an empty Temperament scope. A
  retained declaration, candidate authorship, review or recorded Assessment observation requires separately governed reconciliation.
  """
  @spec review_identity_reconciliation(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :temperament_scope_unavailable}
  def review_identity_reconciliation(candidate_id, canonical_id)
      when candidate_id != canonical_id do
    query =
      Ash.Query.filter(AssessmentDeliveryEvidence, recipient_id in ^[candidate_id, canonical_id])

    declarations = Ash.Query.filter(Declaration, recipient_id in ^[candidate_id, canonical_id])

    authors =
      Ash.Query.filter(NewYou.Temperament.Candidate, author_id in ^[candidate_id, canonical_id])

    reviewers =
      Ash.Query.filter(
        NewYou.Temperament.CandidateReview,
        actor_id in ^[candidate_id, canonical_id]
      )

    publishers =
      Ash.Query.filter(
        NewYou.Temperament.AssessmentPublication,
        actor_id in ^[candidate_id, canonical_id]
      )

    attempts =
      Ash.Query.filter(NewYou.Temperament.Attempt, recipient_id in ^[candidate_id, canonical_id])

    history =
      Ash.Query.filter(
        NewYou.Temperament.AssessmentDeliveryHistory,
        recipient_id in ^[candidate_id, canonical_id]
      )

    with {:ok, false} <- Ash.exists(history, authorize?: false),
         {:ok, false} <- Ash.exists(attempts, authorize?: false),
         {:ok, false} <- Ash.exists(publishers, authorize?: false),
         {:ok, false} <- Ash.exists(authors, authorize?: false),
         {:ok, false} <- Ash.exists(reviewers, authorize?: false),
         {:ok, false} <- Ash.exists(query, authorize?: false),
         {:ok, false} <- Ash.exists(declarations, authorize?: false) do
      {:ok,
       %{
         "candidate_id" => candidate_id,
         "canonical_id" => canonical_id,
         "policy" => "empty_temperament_scope",
         "commands" => []
       }}
    else
      _ ->
        {:error, :temperament_scope_unavailable}
    end
  end

  def review_identity_reconciliation(_, _), do: {:error, :temperament_scope_unavailable}

  @doc """
  Read the canonical recipient's latest successful complete paid delivery and
  its Johannesburg civil anniversary within the caller's owner transaction.
  Only explicit negative evidence returns `:none`. Unavailable history denies admission.
  """
  @spec latest_paid_assessment_delivery(Ecto.UUID.t()) ::
          {:ok, :none | %{delivered_at: DateTime.t(), anniversary: DateTime.t()}}
          | {:error, :delivery_evidence_unavailable}
  if Mix.env() == :test do
    def latest_paid_assessment_delivery(recipient_id) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentDeliveryEvidence),
           {:ok, evidence} <-
             Ash.get(AssessmentDeliveryEvidence, recipient_id,
               load: [:anniversary],
               authorize?: false,
               error?: false
             ),
           {:ok, legacy} <- delivery_result(evidence),
           {:ok, native} <- latest_native_delivery(recipient_id) do
        {:ok, newest_delivery(legacy, native)}
      else
        _ -> {:error, :delivery_evidence_unavailable}
      end
    end

    defp latest_native_delivery(recipient_id) do
      alias NewYou.Temperament.AssessmentDeliveryHistory

      with {:ok, consumption} <-
             NewYou.Entitlements.latest_native_assessment_consumption(recipient_id),
           {:ok, history} <-
             AssessmentDeliveryHistory
             |> Ash.Query.filter(recipient_id == ^recipient_id)
             |> Ash.Query.sort(successful_at: :desc, id: :desc)
             |> Ash.Query.limit(1)
             |> Ash.Query.load(:anniversary)
             |> Ash.read_one(authorize?: false) do
        match_native_history(history, consumption)
      else
        _ -> {:error, :delivery_evidence_unavailable}
      end
    end

    defp match_native_history(nil, nil), do: {:ok, :none}

    defp match_native_history(
           %{
             id: id,
             successful_at: at,
             anniversary: anniversary,
             right_id: right,
             claim_id: claim,
             purchase_id: purchase,
             recipient_id: recipient
           },
           %{
             delivery_id: id,
             consumed_at: at,
             right_id: right,
             claim_id: claim,
             purchase_id: purchase,
             recipient_id: recipient
           }
         )
         when not is_nil(anniversary) do
      delivery_result(%{status: :successful, successful_at: at, anniversary: anniversary})
    end

    defp match_native_history(_, _), do: {:error, :delivery_evidence_unavailable}

    @doc false
    # Match an exact Entitlements marker, including an older baseline right,
    # without substituting the newest unrelated consumed right.
    def native_delivery_receipt_matches?(%{delivery_id: id} = consumption) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentDeliveryEvidence),
           {:ok, %NewYou.Temperament.AssessmentDeliveryHistory{} = history} <-
             Ash.get(NewYou.Temperament.AssessmentDeliveryHistory, id,
               load: [:anniversary],
               authorize?: false
             ),
           {:ok, _} <- match_native_history(history, consumption) do
        {:ok, true}
      else
        _ -> {:error, :delivery_evidence_unavailable}
      end
    end

    defp newest_delivery(:none, right), do: right
    defp newest_delivery(left, :none), do: left

    defp newest_delivery(left, right),
      do:
        if(DateTime.compare(left.delivered_at, right.delivered_at) == :gt, do: left, else: right)

    defp delivery_result(%{status: :none}), do: {:ok, :none}

    defp delivery_result(%{
           status: :successful,
           successful_at: %DateTime{} = delivered_at,
           anniversary: %DateTime{} = anniversary
         }) do
      if DateTime.compare(delivered_at, NewYou.Temperament.Deliveries.owner_clock()) == :gt,
        do: {:error, :delivery_evidence_unavailable},
        else: {:ok, %{delivered_at: delivered_at, anniversary: anniversary}}
    end

    defp delivery_result(_), do: {:error, :delivery_evidence_unavailable}
  else
    def latest_paid_assessment_delivery(_), do: {:error, :delivery_evidence_unavailable}
  end
end
