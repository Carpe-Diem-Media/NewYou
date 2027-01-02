if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentInterpretations do
    @moduledoc """
    Actual separate Content owner for neutral fictional paid report preparation.
    The bounded TEST authority uses the exact original synthetic questionnaire
    actor/grant set to preserve existing ordered locks, but every interpretation
    review, approval and release is a separate exact persisted decision.
    """

    require Ash.Query

    alias NewYou.Content.{
      AssessmentInterpretation,
      AssessmentInterpretationApproval,
      AssessmentInterpretationPackage,
      AssessmentInterpretationPublication,
      AssessmentInterpretationReview
    }

    alias NewYou.Identity.PrivilegedAccess

    alias NewYou.Temperament.{
      AssessmentPublication,
      Candidate,
      CandidatePackage,
      CandidateReview,
      Publications
    }

    @denied {:error, :unavailable}
    @scopes [:methodology, :content, :en, :af, :editorial]
    @auth_fields [:actor_id, :author_id, :grant_id, :grant_version, :scope]

    @doc "Creation without separate exact bounded interpretation authority is denied."
    def create(_, _, _, _), do: @denied

    @doc "Create one immutable interpretation after exact separate fixture authority."
    def create(access, candidate_id, package, id, fixture_authority) do
      with true <- uuid?(id),
           {:ok, digest} <- AssessmentInterpretationPackage.validate(package) do
        protected(
          access,
          candidate_id,
          :author,
          :current,
          &create_locked(&1, &2, package, id, digest, fixture_authority)
        )
      else
        _ -> @denied
      end
    end

    defp create_locked(ctx, auth, package, id, digest, fixture_authority) do
      with {:ok, %{method_pin: pin}} <-
             CandidatePackage.scoring_method(ctx.candidate.subject, ctx.candidate.author_id),
           fields = authority_fields(ctx, id, digest, package, pin),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(fixture_authority),
           attrs =
             Map.merge(Map.drop(auth, [:actor_id, :scope]), %{
               id: id,
               candidate_id: ctx.candidate.id,
               candidate_version: ctx.candidate.version,
               candidate_digest: ctx.candidate.digest,
               method_id: pin.id,
               method_version: pin.version,
               method_digest: pin.digest,
               version: package["version"],
               digest: digest,
               package: package,
               authority_receipt_digest: AssessmentInterpretationPackage.digest(fields),
               authority_bindings: fields.authorities
             }),
           {:ok, row} <- create_once(attrs) do
        {:ok, reference(row)}
      else
        _ -> @denied
      end
    end

    @doc "Record a separate review of the exact immutable interpretation digest."
    def review(access, scope, id, digest, request) when scope in @scopes do
      with true <- uuid?(request), {:ok, row} <- find(id, digest) do
        protected(
          access,
          row.candidate_id,
          scope,
          :current,
          &review_locked(&1, &2, id, digest, request)
        )
      else
        _ -> @denied
      end
    end

    def review(_, _, _, _, _), do: @denied

    defp review_locked(ctx, auth, id, digest, request) do
      with {:ok, exact} <- find(id, digest),
           true <- valid?(exact, ctx),
           :ok <- before_release(exact.id),
           attrs =
             Map.merge(auth, %{id: request, interpretation_id: exact.id, digest: exact.digest}),
           {:ok, review} <- review_once(attrs) do
        {:ok, Map.take(review, [:id, :scope, :digest, :interpretation_id])}
      else
        _ -> @denied
      end
    end

    @doc "Approve the exact independently reviewed interpretation with the same current delegation."
    def approve(access, scope, request, digest) when scope in @scopes do
      with true <- uuid?(request),
           {:ok, %{interpretation_id: id} = review} <-
             Ash.get(AssessmentInterpretationReview, request, authorize?: false),
           {true, {:ok, row}} <- {review.digest == digest, find(id, digest)} do
        protected(
          access,
          row.candidate_id,
          scope,
          :current,
          &approve_locked(&1, &2, review, id, digest)
        )
      else
        _ -> @denied
      end
    end

    def approve(_, _, _, _), do: @denied

    defp approve_locked(ctx, auth, review, id, digest) do
      with {:ok, exact} <- find(id, digest),
           true <- valid?(exact, ctx),
           true <- Map.take(review, @auth_fields) == auth,
           :ok <- before_release(exact.id),
           :ok <- NewYou.Audit.require_candidate_event(review, :reviewed),
           :ok <- approve_once(review) do
        {:ok, Map.take(review, [:id, :scope, :digest, :interpretation_id])}
      else
        _ -> @denied
      end
    end

    @doc "Persist a release of separately approved fictional interpretation content."
    def publish(access, id, digest, decisions) do
      with true <- decision_ids?(decisions), {:ok, row} <- find(id, digest) do
        protected(
          access,
          row.candidate_id,
          :publish,
          :current,
          &publish_locked(&1, &2, id, digest, decisions)
        )
      else
        _ -> @denied
      end
    end

    defp publish_locked(ctx, auth, id, digest, decisions) do
      with {:ok, exact} <- find(id, digest),
           true <- valid?(exact, ctx),
           :ok <- exact_approvals(exact, ctx, decisions),
           {:ok, event} <- release_once(exact, auth, decisions),
           true <- event.stage == :published do
        {:ok, reference(exact)}
      else
        _ -> @denied
      end
    end

    @doc "Withdraw exact interpretation use permanently; no successor fallback."
    def withdraw(access, id, digest) do
      case find(id, digest) do
        {:ok, row} ->
          protected(access, row.candidate_id, :publish, :withdrawn, fn _ctx, auth ->
            withdraw_locked(auth, id, digest)
          end)

        _ ->
          @denied
      end
    end

    defp withdraw_locked(auth, id, digest) do
      with {:ok, exact} <- find(id, digest),
           {:ok, %AssessmentInterpretationPublication{} = published, previous} <-
             history(exact.id),
           true <-
             Map.take(published, List.delete(@auth_fields, :scope)) == Map.delete(auth, :scope),
           {:ok, _} <- withdraw_once(exact, auth, published, previous) do
        {:ok, :withdrawn}
      else
        _ -> @denied
      end
    end

    @doc false
    # Called only inside the current original attempt owner transaction. All
    # identities and grants below are the same exact ones already locked by
    # Publications.pinned; there is no new/late account lock set.
    def current_locked(result) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentInterpretation),
           {:ok, ctx} <- original(result.candidate_id),
           {:ok, _} <-
             Publications.pinned(%{
               candidate_id: result.candidate_id,
               author_id: ctx.candidate.author_id
             }),
           {:ok, row} <-
             AssessmentInterpretation
             |> Ash.Query.filter(candidate_id == ^result.candidate_id)
             |> Ash.read_one(authorize?: false),
           true <- valid?(row, ctx) and exact_result?(row, result),
           {:ok, %AssessmentInterpretationPublication{} = published, nil} <- history(row.id),
           true <-
             Map.take(published, List.delete(@auth_fields, :scope)) ==
               Map.delete(ctx.authorities.publish, :scope),
           :ok <- exact_approvals(row, ctx, published.reviews) do
        {:ok, row}
      else
        _ -> @denied
      end
    end

    defp exact_result?(row, result),
      do:
        row.candidate_version == result.candidate_version and
          row.candidate_digest == result.candidate_digest and
          row.method_id == result.method_id and row.method_version == result.method_version and
          row.method_digest == result.method_digest

    defp original(id) do
      with true <- uuid?(id),
           {:ok, %Candidate{subject: %{"source" => "neutral-test-v1"}} = candidate} <-
             Ash.get(Candidate, id, authorize?: false),
           {:ok, published} <-
             AssessmentPublication
             |> Ash.Query.filter(candidate_id == ^id and stage == :published)
             |> Ash.read_one(authorize?: false),
           true <- not is_nil(published) and published.digest == candidate.digest,
           {:ok, reviewers} <- original_reviewers(published) do
        author = %{
          actor_id: candidate.author_id,
          author_id: candidate.author_id,
          scope: :author,
          grant_id: candidate.grant_id,
          grant_version: candidate.grant_version
        }

        publisher = published |> Map.take(@auth_fields) |> Map.put(:scope, :publish)
        authorities = Map.merge(reviewers, %{author: author, publish: publisher})

        {:ok,
         %{
           candidate:
             Map.take(candidate, [
               :id,
               :author_id,
               :grant_id,
               :grant_version,
               :version,
               :digest,
               :subject
             ]),
           authorities: authorities
         }}
      else
        _ -> @denied
      end
    end

    defp original_reviewers(published) do
      Enum.reduce_while(@scopes, {:ok, %{}}, fn scope, {:ok, acc} ->
        case original_reviewer(published, scope) do
          {:ok, auth} -> {:cont, {:ok, Map.put(acc, scope, auth)}}
          _ -> {:halt, @denied}
        end
      end)
    end

    defp original_reviewer(published, scope) do
      resource =
        if scope == :methodology, do: CandidateReview, else: NewYou.Content.CandidateReview

      with {:ok, review} <-
             Ash.get(resource, published.reviews[Atom.to_string(scope)], authorize?: false),
           true <-
             review.candidate_id == published.candidate_id and review.digest == published.digest do
        {:ok, review |> Map.take(@auth_fields) |> Map.put(:scope, scope)}
      else
        _ -> @denied
      end
    end

    defp protected(
           %{
             credentials: %{token: token, session_id: session},
             grant_id: grant,
             author_id: author
           } = access,
           candidate,
           scope,
           mode,
           run
         )
         when is_binary(token) and byte_size(token) <= 8192 do
      with true <- uuid?(session) and uuid?(grant) and uuid?(author),
           {:ok, before} <- original(candidate),
           {:ok, data} <- protected_transaction(before, access, scope, mode, run) do
        {:ok, data}
      else
        _ -> @denied
      end
    end

    defp protected(_, _, _, _, _), do: @denied

    defp protected_transaction(before, access, scope, mode, run) do
      NewYou.Repo.without_query_telemetry(fn ->
        Ash.transact(AssessmentInterpretation, fn ->
          authorize_and_run(before, access, scope, mode, run)
        end)
      end)
    end

    defp authorize_and_run(before, access, scope, mode, run) do
      ids = before.authorities |> Map.values() |> Enum.map(& &1.actor_id)
      stage = if mode == :withdrawn, do: :withdrawn, else: :published

      with {:ok, auth} <- PrivilegedAccess.assessment_authority(access, stage, ids),
           {:ok, ^before} <- original(before.candidate.id),
           true <- Map.take(auth, @auth_fields) == before.authorities[scope],
           :ok <- current_original(before, mode),
           {:ok, data} <- run.(before, Map.take(auth, @auth_fields)),
           {:ok, again} <- PrivilegedAccess.assessment_authority(access, stage, ids),
           true <- again == auth,
           :ok <- current_original(before, mode) do
        data
      else
        _ -> @denied
      end
    end

    defp current_original(_, :withdrawn), do: :ok

    defp current_original(ctx, :current) do
      case Publications.pinned(%{
             candidate_id: ctx.candidate.id,
             author_id: ctx.candidate.author_id
           }) do
        {:ok, _} -> :ok
        _ -> @denied
      end
    end

    defp create_once(attrs) do
      case AssessmentInterpretation
           |> Ash.Query.filter(candidate_id == ^attrs.candidate_id)
           |> Ash.read_one(authorize?: false) do
        {:ok, nil} ->
          Ash.create(AssessmentInterpretation, attrs, action: :record, authorize?: false)

        {:ok, row} ->
          if Map.take(row, Map.keys(attrs)) == attrs, do: {:ok, row}, else: @denied

        _ ->
          @denied
      end
    end

    defp find(id, digest) do
      with true <- uuid?(id) and is_binary(digest) and byte_size(digest) == 64,
           {:ok, %AssessmentInterpretation{digest: ^digest} = row} <-
             Ash.get(AssessmentInterpretation, id, authorize?: false),
           {:ok, ^digest} <- AssessmentInterpretationPackage.validate(row.package) do
        {:ok, row}
      else
        _ -> @denied
      end
    end

    # This separate signed fixture receipt is not an interpretation right
    # inferred from a questionnaire grant. It pins the entire existing
    # synthetic actor set, exact method, locale and immutable package.
    defp authority_fields(ctx, id, digest, package, pin) do
      authorities =
        Map.new(ctx.authorities, fn {scope, auth} ->
          {Atom.to_string(scope),
           %{
             "actor_id" => auth.actor_id,
             "author_id" => auth.author_id,
             "grant_id" => auth.grant_id,
             "grant_version" => auth.grant_version,
             "scope" => Atom.to_string(scope)
           }}
        end)

      %{
        scope: :assessment_interpretation_initial,
        candidate_id: ctx.candidate.id,
        candidate_version: ctx.candidate.version,
        candidate_digest: ctx.candidate.digest,
        method_pin: pin,
        interpretation_id: id,
        interpretation_version: package["version"],
        interpretation_digest: digest,
        authorities: authorities,
        locale_digests: %{"en" => package["en"]["digest"], "af" => package["af"]["digest"]}
      }
    end

    defp valid?(%AssessmentInterpretation{} = row, ctx) do
      candidate = ctx.candidate

      with {:ok, digest} <- AssessmentInterpretationPackage.validate(row.package),
           {:ok, %{method_pin: pin}} <-
             CandidatePackage.scoring_method(candidate.subject, candidate.author_id) do
        fields = authority_fields(ctx, row.id, digest, row.package, pin)

        exact_receipt?(row, fields) and exact_candidate?(row, candidate) and
          exact_method?(row, pin, digest)
      else
        _ -> false
      end
    end

    defp valid?(_, _), do: false

    defp exact_receipt?(row, fields),
      do:
        row.authority_bindings == fields.authorities and
          row.authority_receipt_digest == AssessmentInterpretationPackage.digest(fields)

    defp exact_candidate?(row, candidate),
      do:
        row.candidate_id == candidate.id and row.candidate_digest == candidate.digest and
          row.candidate_version == candidate.version and row.author_id == candidate.author_id and
          row.grant_id == candidate.grant_id and row.grant_version == candidate.grant_version

    defp exact_method?(row, pin, digest),
      do:
        row.digest == digest and row.version == row.package["version"] and
          row.method_id == pin.id and row.method_version == pin.version and
          row.method_digest == pin.digest

    defp review_once(attrs) do
      case Ash.get(AssessmentInterpretationReview, attrs.id, authorize?: false, error?: false) do
        {:ok, nil} ->
          with true <- new_review_identity?(attrs.id),
               {:ok, review} <-
                 Ash.create(AssessmentInterpretationReview, attrs,
                   action: :record,
                   authorize?: false
                 ),
               :ok <- NewYou.Audit.record_candidate_event(review, :reviewed),
               do: {:ok, review}

        {:ok, existing} ->
          with true <- Map.take(existing, Map.keys(attrs)) == attrs,
               :ok <- NewYou.Audit.require_candidate_event(existing, :reviewed),
               do: {:ok, existing}

        _ ->
          @denied
      end
    end

    defp new_review_identity?(id) do
      no_questionnaire_review?(id) and
        Ash.exists(Ash.Query.filter(NewYou.Audit.CandidateEvent, review_id == ^id),
          authorize?: false
        ) == {:ok, false}
    end

    defp no_questionnaire_review?(id) do
      Enum.all?([CandidateReview, NewYou.Content.CandidateReview], fn resource ->
        Ash.exists(Ash.Query.filter(resource, id == ^id), authorize?: false) == {:ok, false}
      end)
    end

    defp approve_once(review) do
      case Ash.exists(Ash.Query.filter(AssessmentInterpretationApproval, review_id == ^review.id),
             authorize?: false
           ) do
        {:ok, false} ->
          with {:ok, _} <-
                 Ash.create(AssessmentInterpretationApproval, %{review_id: review.id},
                   action: :record,
                   authorize?: false
                 ) do
            NewYou.Audit.record_candidate_event(review, :approved)
          end

        {:ok, true} ->
          NewYou.Audit.require_candidate_event(review, :approved)

        _ ->
          @denied
      end
    end

    defp exact_approvals(row, ctx, ids) do
      if decision_ids?(ids) and Enum.all?(@scopes, &exact_approval?(row, ctx, ids, &1)),
        do: :ok,
        else: @denied
    end

    defp exact_approval?(row, ctx, ids, scope) do
      id = ids[Atom.to_string(scope)]

      with {:ok, %{interpretation_id: interpretation_id, digest: digest} = review} <-
             Ash.get(AssessmentInterpretationReview, id, authorize?: false),
           true <- interpretation_id == row.id and digest == row.digest,
           true <- Map.take(review, @auth_fields) == ctx.authorities[scope],
           true <- no_questionnaire_review?(id),
           true <- review.actor_id != ctx.authorities.publish.actor_id,
           {:ok, true} <-
             Ash.exists(Ash.Query.filter(AssessmentInterpretationApproval, review_id == ^id),
               authorize?: false
             ),
           :ok <- NewYou.Audit.require_candidate_event(review, :reviewed),
           :ok <- NewYou.Audit.require_candidate_event(review, :approved) do
        true
      else
        _ -> false
      end
    end

    defp before_release(id) do
      case history(id) do
        {:ok, nil, nil} -> :ok
        _ -> @denied
      end
    end

    defp history(id) do
      with {:ok, rows} <-
             AssessmentInterpretationPublication
             |> Ash.Query.filter(interpretation_id == ^id)
             |> Ash.read(authorize?: false) do
        {:ok, Enum.find(rows, &(&1.stage == :published)),
         Enum.find(rows, &(&1.stage == :withdrawn))}
      end
    end

    defp release_once(row, auth, decisions) do
      attrs =
        Map.merge(Map.delete(auth, :scope), %{
          interpretation_id: row.id,
          digest: row.digest,
          reviews: decisions,
          stage: :published
        })

      case history(row.id) do
        {:ok, nil, nil} ->
          Ash.create(AssessmentInterpretationPublication, attrs,
            action: :record,
            authorize?: false
          )

        {:ok, existing, nil} ->
          if Map.take(existing, Map.keys(attrs)) == attrs, do: {:ok, existing}, else: @denied

        _ ->
          @denied
      end
    end

    defp withdraw_once(row, auth, published, previous) do
      attrs =
        Map.merge(Map.delete(auth, :scope), %{
          interpretation_id: row.id,
          digest: row.digest,
          reviews: published.reviews,
          stage: :withdrawn
        })

      case previous do
        nil ->
          Ash.create(AssessmentInterpretationPublication, attrs,
            action: :record,
            authorize?: false
          )

        row ->
          if Map.take(row, Map.keys(attrs)) == attrs, do: {:ok, row}, else: @denied
      end
    end

    defp decision_ids?(map) when is_map(map) and map_size(map) == 5,
      do:
        Enum.all?(@scopes, &uuid?(map[Atom.to_string(&1)])) and
          length(Enum.uniq(Map.values(map))) == 5

    defp decision_ids?(_), do: false
    defp uuid?(v), do: is_binary(v) and byte_size(v) == 36 and Ecto.UUID.cast(v) == {:ok, v}
    defp reference(row), do: Map.take(row, [:id, :version, :digest, :candidate_id])
  end
end
