if Mix.env() == :test do
  defmodule NewYou.Temperament.Publications do
    @moduledoc false
    require Ash.Query

    alias NewYou.Temperament.{
      AssessmentPublication,
      Candidate,
      CandidateApproval,
      CandidatePackage,
      CandidateReview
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
        resolve(author, locale)
      else
        @denied
      end
    end

    def eligible_version(_, _), do: @denied

    defp resolve(author, locale) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(Candidate, fn -> resolve_locked(author, locale) end)
        end)

      case result do
        {:ok, %{} = resolved} -> {:ok, resolved}
        _ -> @denied
      end
    end

    defp resolve_locked(author, locale) do
      with :ok <- PrivilegedAccess.lock_assessment_stream(author),
           {:ok, %AssessmentPublication{} = event} <- latest_publication(author),
           {:ok, [^event]} <- history(event.candidate_id),
           {:ok, candidate} <- Ash.get(Candidate, event.candidate_id, authorize?: false),
           true <- eligible?(candidate, Map.take(event, @fields)) do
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
      if uuid?(id) and Enum.all?(~w(methodology content en af editorial), &uuid?(reviews[&1])) do
        NewYou.Temperament.Candidates.with_publisher(access, fn auth ->
          transition_locked(access, auth, binding, stage)
        end)
      else
        @denied
      end
    end

    def transition(_, _, _), do: @denied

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
          Map.merge(Map.delete(auth, :scope), %{
            candidate_id: row.id,
            digest: row.digest,
            version: row.version,
            reviews: binding.reviews,
            stage: stage
          })

        apply_transition(access, row, attrs, events)
      else
        _ -> @denied
      end
    end

    defp apply_transition(access, row, %{stage: :published} = attrs, events) do
      with true <- latest_candidate?(row),
           true <- available_slot?(row.author_id, row.id),
           true <- approvals?(row, attrs),
           :ok <- record_once(access, attrs, events),
           true <- eligible?(row, attrs) do
        {:ok, version_binding(attrs)}
      else
        _ -> @denied
      end
    end

    defp apply_transition(access, _row, attrs, events) do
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
          # Synchronous, append-only Audit evidence precedes both writes.
          # No exporter or materializer participates in restriction acceptance.
          with {:ok, _} <- Audit.record_publication(access, attrs),
               {:ok, _} <- AssessmentRelease.record(attrs),
               {:ok, _} <-
                 Ash.create(AssessmentPublication, attrs, action: :record, authorize?: false) do
            :ok
          end

        event ->
          if Map.take(event, @fields) == attrs, do: :ok, else: @denied
      end
    end

    defp eligible?(row, attrs) do
      AssessmentRelease.current?(attrs) and Audit.publication_recorded?(attrs) and
        approvals?(row, attrs)
    end

    defp approvals?(row, attrs) do
      id = attrs.reviews["methodology"]

      with {:ok, digest} <- CandidatePackage.validate(row.subject),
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
        PrivilegedAccess.current_assessment_grants?([author, publisher, review | content])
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
