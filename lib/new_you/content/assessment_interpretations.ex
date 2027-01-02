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
      AssessmentResult,
      Attempt,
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
    def create(access, candidate_id, package, id, fixture_authority),
      do: create_source(access, candidate_id, package, id, fixture_authority, :neutral)

    @doc "Create separately authorized fictional interpretation for the exact external TEST owner."
    def create_external(access, candidate_id, package, id, fixture_authority),
      do: create_source(access, candidate_id, package, id, fixture_authority, :external)

    defp create_source(access, candidate_id, package, id, fixture_authority, source_scope) do
      with true <- uuid?(id),
           {:ok, digest} <- AssessmentInterpretationPackage.validate(package) do
        protected(
          access,
          candidate_id,
          :author,
          :current,
          source_scope,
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
    def review(access, scope, id, digest, request),
      do: review_source(access, scope, id, digest, request, :neutral)

    @doc "Record separate role-bound exact external fictional interpretation review."
    def review_external(access, scope, id, digest, request),
      do: review_source(access, scope, id, digest, request, :external)

    defp review_source(access, scope, id, digest, request, source_scope) when scope in @scopes do
      with true <- uuid?(request), {:ok, row} <- find(id, digest) do
        protected(
          access,
          row.candidate_id,
          scope,
          :current,
          source_scope,
          &review_locked(&1, &2, id, digest, request)
        )
      else
        _ -> @denied
      end
    end

    defp review_source(_, _, _, _, _, _), do: @denied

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
    def approve(access, scope, request, digest),
      do: approve_source(access, scope, request, digest, :neutral)

    @doc "Approve exact independently reviewed external fictional interpretation."
    def approve_external(access, scope, request, digest),
      do: approve_source(access, scope, request, digest, :external)

    defp approve_source(access, scope, request, digest, source_scope) when scope in @scopes do
      with true <- uuid?(request),
           {:ok, %{interpretation_id: id} = review} <-
             Ash.get(AssessmentInterpretationReview, request, authorize?: false),
           {true, {:ok, row}} <- {review.digest == digest, find(id, digest)} do
        protected(
          access,
          row.candidate_id,
          scope,
          :current,
          source_scope,
          &approve_locked(&1, &2, review, id, digest)
        )
      else
        _ -> @denied
      end
    end

    defp approve_source(_, _, _, _, _), do: @denied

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
    def publish(access, id, digest, decisions),
      do: publish_source(access, id, digest, decisions, :neutral)

    @doc "Release only separately approved exact external fictional interpretation."
    def publish_external(access, id, digest, decisions),
      do: publish_source(access, id, digest, decisions, :external)

    defp publish_source(access, id, digest, decisions, source_scope) do
      with true <- decision_ids?(decisions), {:ok, row} <- find(id, digest) do
        protected(
          access,
          row.candidate_id,
          :publish,
          :current,
          source_scope,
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
    def withdraw(access, id, digest),
      do: withdraw_source(access, id, digest, :neutral)

    @doc "Narrow exact external fictional interpretation under original publisher authority."
    def withdraw_external(access, id, digest),
      do: withdraw_source(access, id, digest, :external)

    defp withdraw_source(access, id, digest, source_scope) do
      case find(id, digest) do
        {:ok, row} ->
          protected(access, row.candidate_id, :publish, :withdrawn, source_scope, fn _ctx, auth ->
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
    def current_locked(result), do: current_source_locked(result, :neutral)

    @doc """
    Internal exact external recipient report interpretation resolution.
    Caller holds the original right, publication role Account/Privacy and
    attempt locks. No generic external read or request-selected interpretation.
    """
    def current_external_locked(
          %AssessmentResult{} = result,
          %Attempt{} = row,
          binding,
          %{claim_id: claim} = right
        ) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentInterpretation),
           true <- same_accepted_result?(result, row, binding),
           true <- not is_nil(row.claim_id) and row.claim_id == claim,
           {:ok, ^binding} <- Publications.pinned_external_attempt(row, right) do
        current_source_locked(result, {:external_recipient, row, binding, right})
      else
        _ -> @denied
      end
    end

    def current_external_locked(_, _, _, _), do: @denied

    @doc """
    Read the exact accepted external result's Content disposition under the
    original current held owner locks. Only a verified published-then-withdrawn
    interpretation is an unavailable fact. No row or unpublished/current
    interpretation remains pending; unknown evidence denies, never classifies.
    No report preparation, recovery, disclosure or write is performed here.
    """
    def external_pending_disposition_locked(
          %AssessmentResult{} = result,
          %Attempt{state: :active} = row,
          binding,
          %{state: :held_unconsumed, claim_id: claim} = right
        ) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentInterpretation),
           true <- same_accepted_result?(result, row, binding),
           true <- not is_nil(row.claim_id) and row.claim_id == claim,
           {:ok, ^binding} <- Publications.pinned_external_attempt(row, right),
           {:ok, ctx} <- original(result.candidate_id, :external),
           :ok <- pinned_result_source(ctx, {:external_recipient, row, binding, right}),
           {:ok, interpretation} <-
             AssessmentInterpretation
             |> Ash.Query.filter(candidate_id == ^result.candidate_id)
             |> Ash.read_one(authorize?: false) do
        pending_disposition(interpretation, ctx, result)
      else
        _ -> @denied
      end
    end

    def external_pending_disposition_locked(_, _, _, _), do: @denied

    defp pending_disposition(nil, _ctx, _result), do: {:ok, :accepted_pending}

    defp pending_disposition(%AssessmentInterpretation{} = row, ctx, result) do
      with true <- valid?(row, ctx) and exact_result?(row, result),
           {:ok, published, withdrawn} <- history(row.id) do
        pending_history_disposition(row, ctx, published, withdrawn)
      else
        _ -> @denied
      end
    end

    defp pending_disposition(_, _, _), do: @denied

    defp pending_history_disposition(_row, _ctx, nil, nil), do: {:ok, :accepted_pending}

    defp pending_history_disposition(
           row,
           ctx,
           %AssessmentInterpretationPublication{} = published,
           nil
         ) do
      with :ok <- exact_pending_publication(row, ctx, published), do: {:ok, :accepted_pending}
    end

    defp pending_history_disposition(
           row,
           ctx,
           %AssessmentInterpretationPublication{} = published,
           %AssessmentInterpretationPublication{} = withdrawn
         ) do
      with :ok <- exact_pending_publication(row, ctx, published),
           true <- withdrawn.stage == :withdrawn,
           true <- same_interpretation_receipts?(published, withdrawn) do
        {:ok, :report_unavailable}
      else
        _ -> @denied
      end
    end

    defp pending_history_disposition(_, _, _, _), do: @denied

    defp exact_pending_publication(row, ctx, published) do
      with true <- published.stage == :published and published.interpretation_id == row.id,
           true <- published.digest == row.digest,
           true <-
             Map.take(published, List.delete(@auth_fields, :scope)) ==
               Map.delete(ctx.authorities.publish, :scope),
           :ok <- exact_approvals(row, ctx, published.reviews) do
        :ok
      else
        _ -> @denied
      end
    end

    defp same_interpretation_receipts?(published, withdrawn) do
      fields = [
        :author_id,
        :actor_id,
        :grant_id,
        :grant_version,
        :digest,
        :reviews,
        :interpretation_id
      ]

      Map.take(published, fields) == Map.take(withdrawn, fields) and
        DateTime.compare(withdrawn.created_at, published.created_at) != :lt
    end

    @doc """
    Exact external delivery-only interpretation read. The owner has locked
    the originally accepted row, original paid right and current recipient
    authority; only the exact delivered/consumed marker admits history.
    """
    def current_external_delivery_locked(
          %AssessmentResult{} = result,
          %Attempt{} = row,
          binding,
          %{claim_id: claim} = right
        ) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentInterpretation),
           true <- same_accepted_result?(result, row, binding),
           true <- not is_nil(row.claim_id) and row.claim_id == claim,
           {:ok, ^binding} <- Publications.pinned_external_delivery(row, right) do
        current_source_locked(result, {:external_delivery, row, binding, right})
      else
        _ -> @denied
      end
    end

    def current_external_delivery_locked(_, _, _, _), do: @denied

    defp current_source_locked(result, source_scope) do
      with true <- Ash.DataLayer.in_transaction?(AssessmentInterpretation),
           {:ok, ctx} <- original(result.candidate_id, original_scope(source_scope)),
           :ok <- pinned_result_source(ctx, source_scope),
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

    defp original_scope(:neutral), do: :neutral
    defp original_scope({:external_recipient, _, _, _}), do: :external
    defp original_scope({:external_delivery, _, _, _}), do: :external

    defp pinned_result_source(ctx, :neutral), do: current_original(ctx, :current, :neutral)

    defp pinned_result_source(ctx, {:external_recipient, row, binding, right}) do
      with true <-
             ctx.candidate.id == row.candidate_id and ctx.candidate.author_id == row.author_id,
           {:ok, ^binding} <- Publications.pinned_external_attempt(row, right) do
        :ok
      else
        _ -> @denied
      end
    end

    defp pinned_result_source(ctx, {:external_delivery, row, binding, right}) do
      with true <-
             ctx.candidate.id == row.candidate_id and ctx.candidate.author_id == row.author_id,
           {:ok, ^binding} <- Publications.pinned_external_delivery(row, right) do
        :ok
      else
        _ -> @denied
      end
    end

    defp same_accepted_result?(result, row, binding) do
      expected = %{
        attempt_id: row.id,
        candidate_id: row.candidate_id,
        candidate_version: binding.version,
        candidate_digest: row.frozen_candidate_digest,
        submission_operation_id: row.submission_operation_id,
        frozen_revision: row.frozen_revision,
        locale: row.locale,
        method_id: row.frozen_method_id,
        method_version: row.frozen_method_version,
        method_digest: row.frozen_method_digest,
        source_digest: row.frozen_source_digest,
        accepted_at: row.accepted_at
      }

      binding.id == row.candidate_id and binding.digest == row.frozen_candidate_digest and
        Map.take(result, Map.keys(expected)) == expected
    end

    defp exact_result?(row, result),
      do:
        row.candidate_version == result.candidate_version and
          row.candidate_digest == result.candidate_digest and
          row.method_id == result.method_id and row.method_version == result.method_version and
          row.method_digest == result.method_digest

    defp original(id, source_scope) do
      with true <- uuid?(id),
           {:ok, %Candidate{} = candidate} <- Ash.get(Candidate, id, authorize?: false),
           true <- source_discriminator?(candidate.subject, source_scope),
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

    defp source_discriminator?(%{"source" => "neutral-test-v1"}, :neutral), do: true
    defp source_discriminator?(%{"source" => "external-test-v1"}, :external), do: true
    defp source_discriminator?(_, _), do: false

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
           source_scope,
           run
         )
         when is_binary(token) and byte_size(token) <= 8192 do
      with true <- uuid?(session) and uuid?(grant) and uuid?(author),
           {:ok, before} <- original(candidate, source_scope),
           {:ok, data} <- protected_transaction(before, access, scope, mode, source_scope, run) do
        {:ok, data}
      else
        _ -> @denied
      end
    end

    defp protected(_, _, _, _, _, _), do: @denied

    defp protected_transaction(before, access, scope, mode, source_scope, run) do
      NewYou.Repo.without_query_telemetry(fn ->
        Ash.transact(AssessmentInterpretation, fn ->
          authorize_and_run(before, access, scope, mode, source_scope, run)
        end)
      end)
    end

    defp authorize_and_run(before, access, scope, mode, source_scope, run) do
      ids = before.authorities |> Map.values() |> Enum.map(& &1.actor_id)
      stage = if mode == :withdrawn, do: :withdrawn, else: :published

      with {:ok, auth} <- PrivilegedAccess.assessment_authority(access, stage, ids),
           {:ok, ^before} <- original(before.candidate.id, source_scope),
           true <- Map.take(auth, @auth_fields) == before.authorities[scope],
           :ok <- current_original(before, mode, source_scope),
           {:ok, data} <- run.(before, Map.take(auth, @auth_fields)),
           {:ok, again} <- PrivilegedAccess.assessment_authority(access, stage, ids),
           true <- again == auth,
           :ok <- current_original(before, mode, source_scope) do
        data
      else
        _ -> @denied
      end
    end

    defp current_original(_, :withdrawn, _), do: :ok

    defp current_original(ctx, :current, :neutral) do
      case Publications.pinned(%{
             candidate_id: ctx.candidate.id,
             author_id: ctx.candidate.author_id
           }) do
        {:ok, _} -> :ok
        _ -> @denied
      end
    end

    defp current_original(ctx, :current, :external) do
      case Publications.pinned_external_interpretation_owner(%{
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

      fields = %{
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

      case ctx.candidate.subject do
        %{"source" => "external-test-v1", "receipt" => receipt} ->
          fields
          |> Map.put(:scope, :assessment_external_interpretation_initial)
          |> Map.put(:questionnaire_source_digests, receipt["locale_digests"])

        _ ->
          fields
      end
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
