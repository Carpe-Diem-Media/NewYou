if Mix.env() == :test do
  defmodule NewYou.Temperament.Publications do
    @moduledoc false
    require Ash.Query

    alias NewYou.Temperament.{
      AssessmentPublication,
      Candidate,
      CandidateApproval,
      CandidatePackage,
      CandidateReview,
      Attempt,
      ExternalAssessmentParticipant
    }

    alias NewYou.Identity.PrivilegedAccess
    alias NewYou.Content.AssessmentRelease
    alias NewYou.Audit
    @denied {:error, :unavailable}
    @fields [
      :author_id,
      :actor_id,
      :grant_id,
      :grant_version,
      :candidate_id,
      :digest,
      :version,
      :reviews,
      :stage
    ]

    def eligible_version(author, locale) when is_binary(author) and locale in ["en", "af"] do
      if Ecto.UUID.cast(author) == {:ok, author} do
        resolve(author, locale, :neutral)
      else
        @denied
      end
    end

    def eligible_version(_, _), do: @denied

    # Discover the full Account lock set before the operator's session and grant.
    # A concurrent publication changes the event and invalidates this read.
    def inspect_version(access, nil) do
      with {:ok, auth} <- PrivilegedAccess.assessment_authority(access, :inspect, []),
           do: {:ok, Map.drop(auth, [:accounts]), :empty, nil}
    end

    def inspect_version(access, %{id: id, digest: digest, version: version}) do
      with {:ok, events} <- history(id),
           {:ok, ids} <- inspection_actors(Enum.find(events, &(&1.stage == :published))),
           {:ok, auth} <- PrivilegedAccess.assessment_authority(access, :inspect, ids),
           {:ok, current} <- history(id),
           {:ok, ^ids} <- inspection_actors(Enum.find(current, &(&1.stage == :published))),
           {:ok, %Candidate{digest: ^digest, version: ^version} = row} <-
             Ash.get(Candidate, id, authorize?: false),
           true <- row.author_id == auth.author_id,
           state = inspection_state(row, current, auth.accounts),
           {:ok, ^auth} <- PrivilegedAccess.assessment_authority(access, :inspect, ids) do
        {:ok, Map.drop(auth, [:accounts]), state, if(current != [], do: hd(current).reviews)}
      else
        _ -> @denied
      end
    end

    defp inspection_actors(nil), do: {:ok, []}

    defp inspection_actors(event) do
      with {:ok, ids} <- reviewer_ids(version_binding(event), :published),
           do: {:ok, [event.actor_id | ids]}
    end

    defp inspection_state(row, events, accounts) do
      stages = Enum.map(events, & &1.stage)

      cond do
        :withdrawn in stages -> :withdrawn
        :retired in stages -> :retired
        events == [] -> :unpublished
        eligible?(row, Map.take(hd(events), @fields), accounts) -> :eligible
        true -> :ineligible
      end
    end

    # Retiring a version only closes new starts. Exceptional withdrawal closes existing pins.
    def pinned(%{candidate_id: _, author_id: _} = source), do: pinned_source(source, :neutral)

    @doc "Resolve only the current owner-approved external source for an exact registered TEST attempt."
    def pinned_external_attempt(%Attempt{} = row, right) do
      if ExternalAssessmentParticipant.same_attempt_right?(row, right),
        do: pinned_source(row, {:external, right, row.locale}),
        else: @denied
    end

    def pinned_external_attempt(_, _), do: @denied

    @doc """
    Dedicated external delivery-only source pin. Consumed source is not
    admitted by ordinary external attempt operations; only exact persisted
    delivered marker and original receipt support historical delivery reads.
    """
    def pinned_external_delivery(%Attempt{} = row, right) do
      if ExternalAssessmentParticipant.same_attempt_right?(row, right),
        do: pinned_source(row, {:external_delivery, row, right}),
        else: @denied
    end

    def pinned_external_delivery(_, _), do: @denied

    @doc "Separate suspended-only exact original TEST custody publication pin."
    def pinned_external_disputed_custody(%Attempt{} = row, right),
      do: pinned_source(row, {:external_disputed_custody, row, right})

    def pinned_external_disputed_custody(_, _), do: @denied

    @doc "Separate terminal-only pin for the positively qualified ended original TEST claim."
    def pinned_external_terminal(%Attempt{} = row, right),
      do: pinned_source(row, {:external_terminal, row, right})

    def pinned_external_terminal(_, _), do: @denied

    @doc """
    Internal Content owner source pin for the distinct external fictional
    interpretation approval lane. Caller separately verifies exact original
    role-bound authority; no participant eligibility or generic source route.
    """
    def pinned_external_interpretation_owner(%{candidate_id: _, author_id: _} = source),
      do: pinned_source(source, :external_interpretation_owner)

    def pinned_external_interpretation_owner(_), do: @denied

    defp pinned_source(%{candidate_id: id, author_id: author}, source_scope) do
      with {:ok, events} <- history(id),
           %{author_id: ^author} = event <- Enum.find(events, &(&1.stage == :published)),
           {:ok, ids} <- reviewer_ids(version_binding(event), :published),
           {:ok, accounts} <-
             PrivilegedAccess.lock_assessment_stream([author, event.actor_id | ids]),
           {:ok, current} <- history(id),
           {:ok, candidate} <- Ash.get(Candidate, id, authorize?: false),
           true <- source_allowed?(candidate, version_binding(event), source_scope),
           :ok <- check_withdrawal(current),
           attrs = Map.take(event, @fields),
           true <-
             AssessmentRelease.recorded?(attrs) and Audit.publication_recorded?(attrs) and
               approvals?(candidate, attrs, accounts) do
        {:ok, version_binding(event)}
      else
        :withdrawn -> {:error, :obsolete}
        _ -> @denied
      end
    end

    defp check_withdrawal(events) do
      if Enum.any?(events, &(&1.stage == :withdrawn)), do: :withdrawn, else: :ok
    end

    @doc "Resolve an external current source only for the exact locked TEST right and receipt."
    def eligible_external_for_attempt(author, locale, right)
        when is_binary(author) and locale in ["en", "af"] do
      if uuid?(author), do: resolve(author, locale, {:external, right, locale}), else: @denied
    end

    def eligible_external_for_attempt(_, _, _), do: @denied

    defp source_allowed?(%{subject: %{"source" => "neutral-test-v1"}}, _, :neutral), do: true

    defp source_allowed?(
           %{
             subject: %{"source" => "external-test-v1"} = subject,
             author_id: author,
             digest: digest
           },
           _,
           :external_interpretation_owner
         ),
         do: CandidatePackage.validate_application(subject, author) == {:ok, digest}

    defp source_allowed?(candidate, binding, {:external, right, locale}),
      do: ExternalAssessmentParticipant.allowed?(candidate, binding, right, locale)

    defp source_allowed?(candidate, binding, {:external_delivery, row, right}),
      do: ExternalAssessmentParticipant.delivery_allowed?(candidate, binding, row, right)

    defp source_allowed?(candidate, binding, {:external_disputed_custody, row, right}),
      do: ExternalAssessmentParticipant.disputed_custody_allowed?(candidate, binding, row, right)

    defp source_allowed?(candidate, binding, {:external_terminal, row, right}),
      do: ExternalAssessmentParticipant.terminal_allowed?(candidate, binding, row, right)

    defp source_allowed?(_, _, _), do: false

    defp resolve(author, locale, source_scope) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(Candidate, fn -> resolve_locked(author, locale, source_scope) end)
        end)

      case result do
        {:ok, %{} = resolved} -> {:ok, resolved}
        _ -> @denied
      end
    end

    defp resolve_locked(author, locale, source_scope) do
      # Discover only the lock set first. Re-read the current version after
      # locking and reject a changed selection instead of switching bindings.
      with {:ok, %AssessmentPublication{} = event} <- latest_publication(author),
           {:ok, ids} <- reviewer_ids(version_binding(event), :published),
           {:ok, accounts} <-
             PrivilegedAccess.lock_assessment_stream([author, event.actor_id | ids]),
           {:ok, ^event} <- latest_publication(author),
           {:ok, [^event]} <- history(event.candidate_id),
           {:ok, candidate} <- Ash.get(Candidate, event.candidate_id, authorize?: false),
           true <- source_allowed?(candidate, version_binding(event), source_scope),
           true <- eligible?(candidate, Map.take(event, @fields), accounts) do
        %{binding: version_binding(event), locale: locale}
      else
        _ -> @denied
      end
    end

    # All commands and admission reads serialize on the author account, as
    # does T01 successor creation. A draft never displaces a publication.
    def transition(
          access,
          %{id: id, digest: digest, version: version, reviews: reviews} = binding,
          stage
        )
        when map_size(binding) == 4 and is_binary(digest) and byte_size(digest) == 64 and
               is_integer(version) and map_size(reviews) == 5 and
               stage in [:published, :retired, :withdrawn] do
      with true <-
             uuid?(id) and Enum.all?(~w(methodology content en af editorial), &uuid?(reviews[&1])),
           {:ok, ids} <- reviewer_ids(binding, stage) do
        NewYou.Temperament.Candidates.with_publisher(access, stage, ids, fn auth ->
          transition_locked(access, auth, binding, stage)
        end)
      else
        _ -> @denied
      end
    end

    def transition(_, _, _), do: @denied

    defp reviewer_ids(binding, :published) do
      with {:ok, %CandidateReview{actor_id: actor}} <-
             Ash.get(CandidateReview, binding.reviews["methodology"], authorize?: false),
           {:ok, ids} <- AssessmentRelease.reviewer_ids(binding.reviews) do
        {:ok, [actor | ids]}
      end
    end

    defp reviewer_ids(_, _), do: {:ok, []}

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

    defp transition_locked(access, auth, binding, stage) do
      with {:ok, %Candidate{} = row} <-
             Ash.get(Candidate, binding.id, authorize?: false, lock: :for_update),
           true <-
             row.author_id == auth.author_id and row.digest == binding.digest and
               row.version == binding.version,
           {:ok, events} <- history(row.id),
           true <- Enum.all?(events, &(version_binding(&1) == binding)) do
        attrs =
          Map.merge(Map.drop(auth, [:scope, :accounts]), %{
            candidate_id: row.id,
            digest: row.digest,
            version: row.version,
            reviews: binding.reviews,
            stage: stage
          })

        apply_transition(access, row, attrs, events, Map.get(auth, :accounts))
      else
        _ -> @denied
      end
    end

    defp apply_transition(access, row, %{stage: :published} = attrs, events, accounts) do
      with true <- latest_candidate?(row),
           true <- available_slot?(row.author_id, row.id),
           true <- approvals?(row, attrs, accounts),
           :ok <- record_once(access, attrs, events),
           true <- eligible?(row, attrs, accounts) do
        {:ok, version_binding(attrs)}
      else
        _ -> @denied
      end
    end

    defp apply_transition(access, _row, attrs, events, _accounts) do
      stages = Enum.map(events, & &1.stage)

      with true <- :published in stages,
           true <- attrs.stage == :withdrawn or :withdrawn not in stages,
           :ok <- record_once(access, attrs, events) do
        {:ok, attrs.stage}
      else
        _ -> @denied
      end
    end

    defp record_once(access, attrs, events) do
      case Enum.find(events, &(&1.stage == attrs.stage)) do
        nil ->
          # Stage both owner decisions under the same locks. Neither is
          # visible or eligible until Audit accepts the exact pair and the
          # transaction commits. Any denial rolls back all three writes.
          with {:ok, _} <-
                 Ash.create(AssessmentPublication, attrs, action: :record, authorize?: false),
               {:ok, _} <- AssessmentRelease.record(attrs),
               {:ok, _} <- Audit.record_publication(access, attrs) do
            :ok
          end

        event ->
          if Map.take(event, @fields) == attrs and AssessmentRelease.recorded?(attrs) and
               Audit.publication_recorded?(attrs), do: :ok, else: @denied
      end
    end

    def recorded?(attrs) do
      case history(attrs.candidate_id) do
        {:ok, events} -> Enum.any?(events, &(Map.take(&1, @fields) == attrs))
        _ -> false
      end
    end

    defp eligible?(row, attrs, accounts) do
      AssessmentRelease.current?(attrs) and Audit.publication_recorded?(attrs) and
        approvals?(row, attrs, accounts)
    end

    defp approvals?(row, attrs, accounts) do
      id = attrs.reviews["methodology"]

      with {:ok, digest} <- CandidatePackage.validate_application(row.subject, row.author_id),
           true <-
             digest == row.digest and digest == attrs.digest and row.version == attrs.version,
           {:ok, %CandidateReview{} = review} <- Ash.get(CandidateReview, id, authorize?: false),
           true <-
             review.actor_id != attrs.actor_id and review.candidate_id == row.id and
               review.digest == digest and review.author_id == row.author_id,
           {:ok, true} <-
             Ash.exists(Ash.Query.filter(CandidateApproval, review_id == ^id), authorize?: false),
           :ok <- Audit.require_candidate_event(review, :reviewed),
           :ok <- Audit.require_candidate_event(review, :approved),
           {:ok, content} <- AssessmentRelease.approvals(row, attrs.reviews) do
        author = %{
          actor_id: row.author_id,
          author_id: row.author_id,
          grant_id: row.grant_id,
          grant_version: row.grant_version,
          scope: :author
        }

        publisher = Map.put(attrs, :scope, :publish)

        PrivilegedAccess.current_assessment_grants?(
          [author, publisher, review | content],
          accounts
        )
      else
        _ -> false
      end
    end

    defp version_binding(row),
      do: %{id: row.candidate_id, digest: row.digest, version: row.version, reviews: row.reviews}

    defp history(id),
      do:
        Ash.read(Ash.Query.filter(AssessmentPublication, candidate_id == ^id), authorize?: false)

    defp latest_candidate?(row) do
      Ash.exists(
        Ash.Query.filter(Candidate, author_id == ^row.author_id and version > ^row.version),
        authorize?: false
      ) == {:ok, false}
    end

    defp latest_publication(author) do
      AssessmentPublication
      |> Ash.Query.filter(author_id == ^author and stage == :published)
      |> Ash.Query.sort(version: :desc)
      |> Ash.Query.limit(1)
      |> Ash.read_one(authorize?: false)
    end

    defp available_slot?(author, id) do
      case latest_publication(author) do
        {:ok, nil} ->
          true

        {:ok, event} ->
          case history(event.candidate_id) do
            {:ok, [_]} -> event.candidate_id == id
            {:ok, [_, _ | _]} -> event.candidate_id != id
            _ -> false
          end

        _ ->
          false
      end
    end
  end
end
