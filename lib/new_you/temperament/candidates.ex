if Mix.env() == :test do
  defmodule NewYou.Temperament.Candidates do
    @moduledoc false
    require Ash.Query
    alias NewYou.Identity.PrivilegedAccess
    alias NewYou.Temperament.{Candidate, CandidateApproval, CandidatePackage, CandidateReview}

    @denied {:error, :unavailable}

    def create(access, subject, id) do
      with true <- uuid?(id),
           {:ok, digest} <- CandidatePackage.validate_application(subject, author_id(access)) do
        protected(access, :author, fn authority ->
          submit(authority, id, subject, digest)
        end)
      else
        _ -> @denied
      end
    end

    def review(access, id, subject, request),
      do: with_review_subject(access, :methodology, id, subject, request, &record_review/4)

    def approve(access, request, digest),
      do:
        with_approval_subject(
          access,
          :methodology,
          request,
          digest,
          &load_review/1,
          &approve_once/1
        )

    # Only the owning Domain supplies the private persistence functions.
    # The shared lock boundary never returns stored packages or grant IDs.
    def with_review_subject(access, scope, id, subject, request, record) do
      with false <- Ash.DataLayer.in_transaction?(Candidate),
           true <- uuid?(id) and uuid?(request),
           {:ok, digest} <- CandidatePackage.validate_application(subject, author_id(access)) do
        protected(access, scope, &review_locked(&1, id, subject, digest, request, record))
      else
        _ -> @denied
      end
    end

    defp review_locked(authority, id, subject, digest, request, record) do
      with true <- authority.actor_id != authority.author_id,
           {:ok, %{id: ^id, digest: ^digest, subject: ^subject} = row} <-
             latest(authority.author_id),
           {:ok, ^digest} <- CandidatePackage.validate_application(row.subject, row.author_id),
           {:ok, review} <- record.(authority, id, digest, request),
           true <- current?(row) do
        {:ok, receipt(review)}
      else
        _ -> @denied
      end
    end

    def with_approval_subject(access, scope, request, digest, load, approve) do
      if uuid?(request) and is_binary(digest) and byte_size(digest) == 64 do
        protected(access, scope, &approve_locked(&1, request, digest, load, approve))
      else
        @denied
      end
    end

    defp approve_locked(authority, request, digest, load, approve) do
      with {:ok, %{digest: ^digest, candidate_id: id} = review} <- load.(request),
           true <- Map.take(review, Map.keys(authority)) == authority,
           {:ok, %{id: ^id, digest: ^digest} = row} <- latest(authority.author_id),
           {:ok, ^digest} <- CandidatePackage.validate_application(row.subject, row.author_id),
           :ok <- NewYou.Audit.require_candidate_event(review, :reviewed),
           :ok <- approve.(review),
           true <- current?(row) do
        {:ok, receipt(review)}
      else
        _ -> @denied
      end
    end

    @doc false
    def with_publisher(access, stage, ids, operation),
      do: protected(access, {:publish, stage, ids}, operation)

    defp load_review(request), do: Ash.get(CandidateReview, request, authorize?: false)

    # Each synthetic author is the target of one grant-scoped version stream.
    # The shared target Account lock serializes successors with all reviews.
    defp submit(auth, id, subject, digest) do
      attrs =
        Map.merge(Map.take(auth, [:author_id, :grant_id, :grant_version]), %{
          id: id,
          version: subject["version"],
          subject: subject,
          digest: digest
        })

      with {:ok, ^digest} <- CandidatePackage.validate_application(subject, auth.author_id),
           {:ok, last} <- latest(auth.author_id),
           {:ok, row} <- next_version(last, attrs),
           {:ok, ^digest} <- CandidatePackage.validate_application(row.subject, row.author_id) do
        {:ok, Map.take(row, [:id, :version, :digest])}
      else
        _ -> @denied
      end
    end

    defp next_version(%{id: id} = row, %{id: id} = attrs) do
      if Map.take(row, Map.keys(attrs)) === attrs, do: {:ok, row}, else: @denied
    end

    defp next_version(last, attrs) do
      previous = if last, do: last.version, else: 0

      if attrs.version == previous + 1 do
        Ash.create(Candidate, attrs, action: :submit, authorize?: false)
      else
        @denied
      end
    end

    defp latest(author) do
      Candidate
      |> Ash.Query.filter(author_id == ^author)
      |> Ash.Query.sort(version: :desc)
      |> Ash.Query.limit(1)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    defp current?(row),
      do:
        CandidatePackage.validate_application(row.subject, row.author_id) == {:ok, row.digest} and
          PrivilegedAccess.current_authorship?(row.grant_id, row.grant_version, row.author_id)

    defp author_id(%{author_id: author}), do: author
    defp author_id(_), do: nil

    defp record_review(auth, id, digest, request) do
      attrs = Map.merge(auth, %{candidate_id: id, digest: digest, id: request})

      case Ash.get(CandidateReview, request, authorize?: false, error?: false) do
        {:ok, nil} ->
          with {:ok, review} <-
                 Ash.create(CandidateReview, attrs, action: :review, authorize?: false),
               :ok <- NewYou.Audit.record_candidate_event(review, :reviewed) do
            {:ok, review}
          end

        {:ok, row} ->
          with true <- Map.take(row, Map.keys(attrs)) == attrs,
               :ok <- NewYou.Audit.require_candidate_event(row, :reviewed) do
            {:ok, row}
          end

        _ ->
          @denied
      end
    end

    defp approve_once(review) do
      query = Ash.Query.filter(CandidateApproval, review_id == ^review.id)

      case Ash.exists(query, authorize?: false) do
        {:ok, true} ->
          NewYou.Audit.require_candidate_event(review, :approved)

        {:ok, false} ->
          with {:ok, _} <-
                 Ash.create(CandidateApproval, %{review_id: review.id},
                   action: :approve,
                   authorize?: false
                 ) do
            NewYou.Audit.record_candidate_event(review, :approved)
          end

        _ ->
          @denied
      end
    end

    defp receipt(review), do: Map.take(review, [:id, :scope, :digest, :candidate_id])

    defp protected(
           %{
             credentials: %{token: token, session_id: session},
             author_id: author,
             grant_id: grant
           } = access,
           scope,
           operation
         )
         when is_binary(token) do
      with true <- uuid?(session) and uuid?(author) and uuid?(grant),
           {:ok, result} <-
             transact(access, scope, operation) do
        {:ok, result}
      else
        _ -> @denied
      end
    end

    defp protected(_, _, _), do: @denied

    defp transact(access, scope, operation) do
      NewYou.Repo.without_query_telemetry(fn ->
        Ash.transact(Candidate, fn -> locked(access, scope, operation) end)
      end)
    end

    defp locked(access, {:publish, stage, ids}, operation) do
      run_locked(:publish, operation, fn ->
        PrivilegedAccess.assessment_authority(access, stage, ids)
      end)
    end

    defp locked(access, scope, operation) do
      run_locked(scope, operation, fn -> PrivilegedAccess.assessment_authority(access) end)
    end

    defp run_locked(scope, operation, authorize) do
      # Check again before commit, including after a wait on the subject,
      # delegation, evidence or unique key. An expired operation rolls back.
      with {:ok, %{scope: ^scope} = auth} <- authorize.(),
           {:ok, result} <- operation.(auth),
           {:ok, ^auth} <- authorize.() do
        result
      else
        _ -> @denied
      end
    end

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}
  end
end
