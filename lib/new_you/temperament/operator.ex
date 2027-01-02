if Mix.env() == :test do
  defmodule NewYou.Temperament.Operator do
    @moduledoc """
    Bounded, current operator view of a synthetic stream. A selection identifies
    immutable facts. Commands still traverse the original owner transactions.
    """
    require Ash.Query
    alias NewYou.{Audit, Temperament}
    alias NewYou.Identity.PrivilegedAccess
    alias NewYou.Content.AssessmentReview

    alias NewYou.Temperament.{
      Candidate,
      CandidateApproval,
      CandidatePackage,
      CandidateReview,
      Publications
    }

    @scopes [:methodology, :content, :en, :af, :editorial]
    @denied {:error, :unavailable}

    def read(access, selection, locale, {:recover, action}) when is_map(selection) do
      read(access, selection, locale, :open, action)
    end

    def read(access, selection, locale, mode), do: read(access, selection, locale, mode, nil)

    defp read(access, selection, locale, mode, recovery)
         when locale in ["en", "af"] and mode in [:status, :open, :preview] do
      if mode != :status and Ash.DataLayer.in_transaction?(Candidate) do
        @denied
      else
        operation = fn -> inspect_stream(access, selection, locale, mode, recovery) end
        result = NewYou.Repo.without_query_telemetry(fn -> Ash.transact(Candidate, operation) end)

        case result do
          {:ok, view} when is_map(view) -> {:ok, view}
          _ -> @denied
        end
      end
    end

    defp inspect_stream(
           %{scope: scope, author_id: author} = access,
           selection,
           locale,
           mode,
           recovery
         ) do
      with {:ok, versions} <- versions(author, selection),
           target <- if(selection == :open, do: List.first(versions), else: selection),
           {:ok, %{scope: ^scope} = auth, state, pinned} <-
             Publications.inspect_version(access, target),
           {:ok, ^versions} <- versions(author, selection),
           {:ok, view} <- snapshot(target, access, locale, versions, state, pinned),
           confirmed = confirmed?(recovery, view[:row], auth, access),
           {:ok, payload, admission} <- disclose(access, view, locale, mode),
           {:ok, ^auth, ^state, ^pinned} <- Publications.inspect_version(access, target) do
        Map.merge(Map.delete(view, :row), %{
          versions: versions,
          target: target,
          scope: scope,
          confirmed: confirmed,
          admission_id: admission,
          payload: payload
        })
      else
        _ -> @denied
      end
    end

    defp confirmed?(nil, _, _, _), do: nil

    defp confirmed?({:create, id, version}, row, auth, _) do
      row.id == id and row.version == version and row.grant_id == auth.grant_id and
        row.grant_version == auth.grant_version
    end

    # Publication pins the displayed decision. The caller's request can be
    # a different immutable review, even outside the bounded display window.
    defp confirmed?({action, id}, row, auth, access) when action in [:record, :approve] do
      with {:ok, review, approved} <- exact_decision(access, id),
           true <- review.candidate_id == row.id and review.digest == row.digest,
           true <- Map.take(review, Map.keys(auth)) == auth,
           :ok <- Audit.require_candidate_event(review, :reviewed) do
        action == :record or
          (approved and Audit.require_candidate_event(review, :approved) == :ok)
      else
        _ -> false
      end
    end

    defp confirmed?({action, reviews}, row, auth, _) do
      stage = Map.fetch!(%{publish: :published, retire: :retired, withdraw: :withdrawn}, action)

      auth
      |> Map.delete(:scope)
      |> Map.merge(%{
        candidate_id: row.id,
        digest: row.digest,
        version: row.version,
        stage: stage,
        reviews: reviews
      })
      |> Publications.recorded?()
    end

    defp exact_decision(%{scope: :methodology}, id) do
      with {:ok, review} <- Ash.get(CandidateReview, id, authorize?: false),
           {:ok, approved} <-
             Ash.exists(Ash.Query.filter(CandidateApproval, review_id == ^id), authorize?: false) do
        {:ok, review, approved}
      end
    end

    defp exact_decision(access, id), do: AssessmentReview.exact_decision(access, id)

    defp disclose(access, %{preview: true, row: row}, locale, :preview) do
      case Audit.admit_assessment_disclosure(access, row, locale, :approved_preview) do
        {:ok, admission} -> {:ok, questions(row, locale), admission.id}
        _ -> @denied
      end
    end

    defp disclose(
           %{scope: scope} = access,
           %{neutral: true, latest: true, state: :unpublished, row: row},
           locale,
           :open
         )
         when scope in @scopes do
      language = if scope in [:en, :af], do: Atom.to_string(scope), else: locale

      with {:ok, admission} <-
             Audit.admit_assessment_disclosure(access, row, language, :review_input),
           true <-
             PrivilegedAccess.current_authorship?(row.grant_id, row.grant_version, row.author_id) do
        {:ok, questions(row, language), admission.id}
      else
        _ -> @denied
      end
    end

    defp disclose(_, _, _, _), do: {:ok, nil, nil}

    defp questions(row, locale) do
      %{
        locale: locale,
        questions: Enum.map(row.subject["scored"], &Map.fetch!(row.subject[locale], &1))
      }
    end

    # Include the immediate successor to distinguish historical opens from the
    # stream head. The oldest visible version can open another bounded window.
    defp versions(author, selection) do
      ceiling = if selection == :open, do: 2_147_483_647, else: selection.version + 1

      # Generic browser review does not expose private external source metadata,
      # even when a historical neutral version was selected before import. Fail
      # closed for the whole mixed stream, rather than misrepresent an older
      # neutral version as current.
      non_neutral =
        Ash.Query.filter(
          Candidate,
          author_id == ^author and fragment("? ->> 'source' <> 'neutral-test-v1'", subject)
        )

      case Ash.exists(non_neutral, authorize?: false) do
        {:ok, false} ->
          Candidate
          |> Ash.Query.filter(author_id == ^author and version <= ^ceiling)
          |> Ash.Query.sort(version: :desc)
          |> Ash.Query.limit(20)
          |> Ash.Query.select([:id, :version, :digest])
          |> Ash.read(authorize?: false)
          |> case do
            {:ok, rows} -> {:ok, Enum.map(rows, &Map.take(&1, [:id, :version, :digest]))}
            _ -> @denied
          end

        _ ->
          @denied
      end
    end

    defp snapshot(nil, _, _, [], :empty, nil), do: {:ok, %{}}

    defp snapshot(
           %{id: id, digest: digest, version: v} = target,
           access,
           locale,
           versions,
           state,
           pinned
         ) do
      with {:ok, %Candidate{digest: ^digest, version: ^v} = row} <-
             Ash.get(Candidate, id, authorize?: false),
           true <- row.author_id == access.author_id,
           {:ok, ^digest} <- CandidatePackage.validate(row.subject),
           {:ok, content} <- AssessmentReview.decisions(access, id) do
        rows = Map.put(content, :methodology, methodology_decisions(id))

        decisions =
          Map.new(rows, fn {scope, entries} ->
            {scope, decision(entries, scope, access, pinned)}
          end)

        reviews =
          for {scope, {:approved, request}} <- decisions,
              into: %{},
              do: {Atom.to_string(scope), request}

        preview =
          state == :eligible and
            (access.scope not in [:en, :af] or Atom.to_string(access.scope) == locale)

        {:ok,
         %{
           row: row,
           state: state,
           decisions: decisions,
           reviews: pinned || reviews,
           preview: preview,
           latest: target == List.first(versions),
           neutral: row.subject == CandidatePackage.neutral(v)
         }}
      else
        _ -> @denied
      end
    end

    defp decision(decisions, scope, auth, pinned) do
      selected =
        cond do
          pinned ->
            Enum.find(decisions, fn {r, _} -> r.id == pinned[Atom.to_string(scope)] end)

          scope == auth.scope ->
            Enum.find(decisions, fn {r, _} -> r.grant_id == auth.grant_id end)

          true ->
            Enum.find(decisions, &elem(&1, 1)) || List.first(decisions)
        end

      case selected do
        nil ->
          {:missing, nil}

        {r, approved} ->
          :ok = Audit.require_candidate_event(r, :reviewed)
          if approved, do: :ok = Audit.require_candidate_event(r, :approved)
          {if(approved, do: :approved, else: :recorded), r.id}
      end
    end

    defp methodology_decisions(id) do
      CandidateReview
      |> Ash.Query.filter(candidate_id == ^id)
      |> Ash.Query.sort(created_at: :desc, id: :asc)
      |> Ash.Query.limit(16)
      |> Ash.read!(authorize?: false)
      |> Enum.map(fn row ->
        {row,
         Ash.exists?(Ash.Query.filter(CandidateApproval, review_id == ^row.id), authorize?: false)}
      end)
    end

    # Creation names the new immutable version, not the page it was submitted from.
    def recovery_target(_, {:create, id, version}) do
      {:ok, digest} = CandidatePackage.validate(CandidatePackage.neutral(version))
      %{id: id, version: version, digest: digest}
    end

    def recovery_target(target, _), do: target

    def execute(access, %{scope: :author}, {:create, id, version}) do
      Temperament.create_candidate(access, CandidatePackage.neutral(version), id)
    end

    def execute(access, %{target: c, scope: scope, neutral: true}, {:record, request}) do
      subject = CandidatePackage.neutral(c.version)

      if scope == :methodology,
        do: Temperament.review_candidate(access, c.id, subject, request),
        else: AssessmentReview.review(access, scope, c.id, subject, request)
    end

    def execute(access, %{target: c, scope: scope, decisions: decisions}, {:approve, request}) do
      case decisions[scope] do
        {status, ^request} when status in [:recorded, :approved] and scope == :methodology ->
          Temperament.approve_candidate(access, request, c.digest)

        {status, ^request} when status in [:recorded, :approved] ->
          AssessmentReview.approve(access, scope, request, c.digest)

        _ ->
          @denied
      end
    end

    def execute(access, %{target: c, scope: :publish}, {stage, reviews}) do
      binding = Map.put(c, :reviews, reviews)

      case stage do
        :publish -> Temperament.publish_candidate(access, binding)
        :retire -> Temperament.retire_candidate(access, binding)
        :withdraw -> Temperament.withdraw_candidate(access, binding)
      end
    end

    def execute(_, _, _), do: @denied
  end
end
