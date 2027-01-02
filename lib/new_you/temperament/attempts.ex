if Mix.env() == :test do
  defmodule NewYou.Temperament.Attempts do
    @moduledoc false
    alias NewYou.{Identity, Entitlements, Temperament, Repo}

    alias NewYou.Temperament.{
      Attempt,
      Candidate,
      ExternalAssessmentParticipant,
      Progress,
      Publications,
      Submissions
    }

    alias NewYou.Privacy.SyntheticSuppression
    require Ash.Query
    @denied {:error, :unavailable}

    def start_attempt(
          credentials,
          %{
            purchase_id: purchase,
            operation_id: op,
            author_id: author,
            locale: locale,
            binding: binding
          } = request
        )
        when map_size(request) == 5 and locale in ["en", "af"] and is_map(binding) and
               map_size(binding) == 4 do
      with true <- bounded?(credentials, binding),
           true <- Enum.all?([purchase, op, author], &uuid?/1) do
        transaction(fn -> start_locked(credentials, request, :neutral) end)
      else
        _ -> @denied
      end
    end

    def start_attempt(_, _), do: @denied

    @doc "Start only the exact server-derived external TEST source for an independently registered recipient."
    def start_external_attempt(credentials, locale, operation) when locale in ["en", "af"] do
      with true <- credentials?(credentials) and uuid?(operation),
           {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, purchase} <- Entitlements.assessment_purchase(credentials),
           {:ok, source} <- ExternalAssessmentParticipant.request(recipient, purchase, locale) do
        request = Map.put(source, :operation_id, operation)
        transaction(fn -> start_locked(credentials, request, :external) end)
      else
        _ -> @denied
      end
    end

    def start_external_attempt(_, _, _), do: @denied

    def external_status(credentials, id), do: current(id, {:external, {:status, credentials}})

    def expire_external_attempt(credentials, id),
      do: current(id, {:external, {:expire, credentials}})

    def external_resume(credentials, id), do: current(id, {:external, {:resume, credentials}})
    def external_screen(credentials, id), do: current(id, {:external, {:screen, credentials}})

    def external_save(credentials, id, input) do
      if Progress.valid?(input) and bounded?(credentials, input.binding),
        do: current(id, {:external, {{:save, input}, credentials}}),
        else: @denied
    end

    def attempt_status(credentials, id), do: current(id, {:status, credentials})

    def resume_attempt(credentials, id), do: current(id, {:resume, credentials})

    def save_progress(credentials, id, input) do
      if Progress.valid?(input) and bounded?(credentials, input.binding),
        do: current(id, {{:save, input}, credentials}),
        else: @denied
    end

    def submit_attempt(
          credentials,
          id,
          %{binding: binding, locale: locale, revision: revision, operation_id: operation} = input
        )
        when map_size(input) == 4 and locale in ["en", "af"] and is_integer(revision) and
               revision >= 0 do
      if bounded?(credentials, binding) and uuid?(operation),
        do: current(id, {{:submit, input}, credentials}),
        else: @denied
    end

    def submit_attempt(_, _, _), do: @denied
    def recover_submission(credentials, id), do: current(id, {:recover_submission, credentials})
    def recover_report(credentials, id), do: current(id, {:recover_report, credentials})

    @doc "Recover one exact isolated external TEST fictional report, never participant delivery."
    def recover_external_report(credentials, id),
      do: current(id, {:external, {:recover_report, credentials}})

    @doc "Freeze only exact complete persisted choices of the recipient-bound external TEST source."
    def submit_external_attempt(
          credentials,
          id,
          %{binding: binding, locale: locale, revision: revision, operation_id: operation} = input
        )
        when map_size(input) == 4 and locale in ["en", "af"] and is_integer(revision) and
               revision >= 0 do
      if bounded?(credentials, binding) and uuid?(operation),
        do: current(id, {:external, {{:submit, input}, credentials}}),
        else: @denied
    end

    def submit_external_attempt(_, _, _), do: @denied

    @doc "Recover the same immutable raw external TEST result under live exact recipient authority."
    def recover_external_submission(credentials, id),
      do: current(id, {:external, {:recover_submission, credentials}})

    def deliver_report(credentials, id, operation, authority),
      do: deliver_source(credentials, id, operation, authority, :neutral)

    @doc "Dedicated external receipt-bound TEST fictional availability; no generic route."
    def deliver_external_report(credentials, id, operation, authority),
      do: deliver_source(credentials, id, operation, authority, :external)

    defp deliver_source(credentials, id, operation, authority, scope) do
      if credentials?(credentials) and uuid?(id) and uuid?(operation),
        do: transaction(fn -> deliver_locked(credentials, id, operation, authority, scope) end),
        else: @denied
    end

    def read_delivered_report(credentials, delivery_id),
      do: read_delivery_source(credentials, delivery_id, :neutral, :report)

    @doc "Read one committed neutral TEST delivery's own retained exact submitted labels."
    def read_delivered_answers(credentials, delivery_id),
      do: read_delivery_source(credentials, delivery_id, :neutral, :answers)

    @doc false
    def read_neutral_delivery_metadata(credentials, delivery_id),
      do: read_delivery_source(credentials, delivery_id, :neutral, :metadata)

    @doc "Read one committed external TEST delivery's own original submitted labels."
    def read_external_delivered_answers(credentials, delivery_id),
      do: read_delivery_source(credentials, delivery_id, :external, :answers)

    @doc "Dedicated committed external consumed-original TEST report read under current exact receipt."
    def read_external_delivered_report(credentials, delivery_id),
      do: read_delivery_source(credentials, delivery_id, :external, :report)

    @doc """
    Read-only current neutral TEST same-bundle choice qualification inside
    the selection owner's transaction. The actual source, both original rights,
    publication, canonical session, Privacy and delivery are checked; no
    choice or caller-supplied authority is accepted.
    """
    def profile_choice_authority_locked(credentials, purchase, delivery) do
      with true <- Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials),
           true <- uuid?(purchase) and uuid?(delivery),
           {:ok, {recipient, :bundle}} <- Entitlements.locked_declaration_source(purchase),
           {:ok,
            %NewYou.Temperament.AssessmentAvailability{
              attempt_id: id,
              purchase_id: ^purchase,
              recipient_id: ^recipient
            }} <-
             Ash.get(NewYou.Temperament.AssessmentAvailability, delivery, authorize?: false),
           {:ok, %{purchase_id: ^purchase, recipient_id: ^recipient} = row, right, binding} <-
             delivery_authority(credentials, id, :neutral),
           :ok <- profile_choice_authority(credentials, recipient, row, right, binding, delivery) do
        {:ok, recipient}
      else
        _ -> @denied
      end
    end

    defp profile_choice_authority(credentials, recipient, row, right, binding, delivery) do
      with :allowed <- SyntheticSuppression.declaration_status_locked(recipient),
           %{delivery_ref: ^delivery} <-
             read_delivery_owner(:neutral, :metadata, credentials, row, right, binding, delivery),
           :ok <- authorize(credentials, recipient),
           :allowed <- SyntheticSuppression.declaration_status_locked(recipient) do
        :ok
      else
        _ -> @denied
      end
    end

    defp read_delivery_source(credentials, delivery_id, scope, projection) do
      # A nested availability acknowledgement is not a durable fact in either
      # owner scope: rollback or a deferred database guard can still reject it.
      if not Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials) and
           uuid?(delivery_id),
         do:
           transaction(fn ->
             read_delivery_locked(credentials, delivery_id, scope, projection)
           end),
         else: @denied
    end

    defp deliver_locked(credentials, id, operation, authority, scope) do
      with {:ok, row, right, binding} <- delivery_authority(credentials, id, scope),
           :ok <- eligible_delivery_state(row, right) do
        deliver_owner(scope, credentials, row, right, binding, operation, authority)
      else
        _ -> @denied
      end
    end

    defp deliver_owner(:neutral, credentials, row, right, binding, operation, authority),
      do:
        NewYou.Temperament.Deliveries.deliver(row, right, operation, authority, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp deliver_owner(:external, credentials, row, right, binding, operation, authority),
      do:
        NewYou.Temperament.Deliveries.deliver_external(
          row,
          right,
          binding,
          operation,
          authority,
          fn ->
            external_delivery_reauthorize(credentials, row.id, binding)
          end
        )

    defp read_delivery_locked(credentials, delivery_id, scope, projection) do
      with {:ok, %NewYou.Temperament.AssessmentAvailability{attempt_id: id}} <-
             Ash.get(NewYou.Temperament.AssessmentAvailability, delivery_id, authorize?: false),
           {:ok, row, right, binding} <- delivery_authority(credentials, id, scope) do
        read_delivery_owner(scope, projection, credentials, row, right, binding, delivery_id)
      else
        _ -> @denied
      end
    end

    defp read_delivery_owner(:neutral, :report, credentials, row, right, binding, delivery_id),
      do:
        NewYou.Temperament.Deliveries.read(row, right, delivery_id, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp read_delivery_owner(:neutral, :answers, credentials, row, right, binding, delivery_id),
      do:
        NewYou.Temperament.Deliveries.read_answers(row, right, binding, delivery_id, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp read_delivery_owner(:neutral, :metadata, credentials, row, right, binding, delivery_id),
      do:
        NewYou.Temperament.Deliveries.read_metadata(row, right, delivery_id, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp read_delivery_owner(:external, :answers, credentials, row, right, binding, delivery_id),
      do:
        NewYou.Temperament.Deliveries.read_external_answers(
          row,
          right,
          binding,
          delivery_id,
          fn ->
            external_delivery_reauthorize(credentials, row.id, binding)
          end
        )

    defp read_delivery_owner(:external, :report, credentials, row, right, binding, delivery_id),
      do:
        NewYou.Temperament.Deliveries.read_external(row, right, binding, delivery_id, fn ->
          external_delivery_reauthorize(credentials, row.id, binding)
        end)

    defp delivery_authority(credentials, id, scope) do
      with {:ok, %Attempt{} = original} <- Ash.get(Attempt, id, authorize?: false),
           {:ok, right} <-
             Entitlements.locked_delivery_source(
               original.purchase_id,
               {original.recipient_id, original.right_id, original.claim_id}
             ),
           {:ok, binding} <- delivery_pin(scope, original, right),
           :ok <- authorize(credentials, original.recipient_id),
           {:ok, %Attempt{} = row} <- Ash.get(Attempt, id, lock: :for_update, authorize?: false),
           true <-
             row.claim_id == right.claim_id and row.recipient_id == right.recipient_id and
               row.right_id == right.id,
           :ok <- delivery_current(scope, credentials, row, right, binding) do
        {:ok, row, right, binding}
      else
        _ -> @denied
      end
    end

    defp delivery_pin(:neutral, row, _right), do: Publications.pinned(row)

    defp delivery_pin(:external, row, right),
      do: Publications.pinned_external_delivery(row, right)

    defp delivery_current(:neutral, credentials, row, _right, binding),
      do: submission_authority(credentials, row, binding)

    defp delivery_current(:external, credentials, row, right, binding) do
      with :ok <- authorize(credentials, row.recipient_id),
           {:ok, ^binding} <- Publications.pinned_external_delivery(row, right),
           do: :ok
    end

    # Re-read the actual locked attempt and right on every external effect,
    # including after original consumption and mark-delivered. The original
    # held receipt must never be reused as proof of a consumed right.
    defp external_delivery_reauthorize(credentials, id, binding) do
      with {:ok, _, _, ^binding} <- delivery_authority(credentials, id, :external), do: :ok
    end

    defp eligible_delivery_state(%{state: :delivered}, %{state: :consumed}), do: :ok

    defp eligible_delivery_state(%{state: :active, accepted_at: at, recipient_id: recipient}, %{
           state: :held_unconsumed
         })
         when not is_nil(at) do
      with {:ok, history} <- Temperament.latest_paid_assessment_delivery(recipient),
           true <- eligible?(history, now()) do
        :ok
      else
        _ -> @denied
      end
    end

    defp eligible_delivery_state(_, _), do: @denied

    @doc "Fixed external TEST journey discovery. No caller-selected source or delivery ID."
    def external_participant_assessment(credentials, locale, view) when locale in ["en", "af"] do
      if not Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials) do
        Repo.without_query_telemetry(fn -> external_discover(credentials, locale, view) end)
      else
        @denied
      end
    end

    def external_participant_assessment(_, _, _), do: @denied

    @doc "Read the current complete saved external revision for explicit final confirmation."
    def external_participant_review(credentials, locale, id, revision)
        when locale in ["en", "af"] and is_integer(revision) and revision >= 0 do
      if not Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials) and uuid?(id) do
        current(id, {:external, {{:journey_review, locale, revision}, credentials}})
      else
        @denied
      end
    end

    def external_participant_review(_, _, _, _), do: @denied

    @doc "Read committed external accepted-pending or positively withdrawn report status with the exact original cutoff."
    def external_participant_pending(credentials, locale, {:screen, id})
        when locale in ["en", "af"] do
      if not Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials) and uuid?(id) do
        current(id, {:external, {{:journey_pending, locale}, credentials}})
      else
        @denied
      end
    end

    def external_participant_pending(_, _, _), do: @denied

    defp external_discover(credentials, locale, view) do
      with {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, reference} <- ExternalAssessmentParticipant.journey_reference(recipient, locale),
           {:ok, selected} <- external_journey_id(reference, locale) do
        external_journey_view(credentials, locale, view, reference, selected)
      else
        _ -> @denied
      end
    end

    defp external_journey_id(
           %{
             recipient_id: recipient,
             purchase_id: purchase,
             right_id: right,
             binding: %{id: candidate}
           },
           locale
         ) do
      Attempt
      |> Ash.Query.filter(
        recipient_id == ^recipient and purchase_id == ^purchase and right_id == ^right and
          candidate_id == ^candidate and locale == ^locale and state in [:active, :delivered]
      )
      |> Ash.Query.select([:id, :state, :delivery_id])
      |> Ash.Query.limit(2)
      |> Ash.read_one(authorize?: false)
    end

    defp external_journey_view(credentials, locale, view, _, %{id: id, state: :active})
         when view in [:home, :screen] or view == {:screen, id} do
      case external_screen(credentials, id) do
        {:ok, %{locale: ^locale, state: :editing}} when view == :home ->
          {:ok, %{state: :continue}}

        {:ok, %{locale: ^locale, state: :editing} = screen} ->
          {:ok, screen}

        _ ->
          external_participant_pending(credentials, locale, {:screen, id})
      end
    end

    defp external_journey_view(credentials, locale, view, _, %{
           id: id,
           state: :delivered,
           delivery_id: delivery
         })
         when view in [:home, :screen] or view == {:screen, id} do
      case read_external_delivered_report(credentials, delivery) do
        {:ok, %{state: :available, locale: ^locale, sections: sections, generated_on: generated}} ->
          if view == :home,
            do: {:ok, %{state: :available, id: id}},
            else:
              {:ok,
               %{
                 state: :available,
                 id: id,
                 locale: locale,
                 sections: sections,
                 generated_on: generated
               }}

        _ ->
          @denied
      end
    end

    defp external_journey_view(credentials, locale, :home, %{purchase_id: purchase}, nil) do
      # The receipt is only selection. Check the actual current unclaimed
      # original right and source in the normal owning lock order, no writes.
      with {:ok, ^purchase} <- Entitlements.assessment_purchase(credentials),
           {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, request} <- ExternalAssessmentParticipant.request(recipient, purchase, locale) do
        transaction(fn -> external_start_projection(credentials, request) end)
      else
        _ -> @denied
      end
    end

    defp external_journey_view(_, _, _, _, _), do: @denied

    defp external_start_projection(credentials, request) do
      with {:ok, %{claim_id: nil} = right} <-
             Entitlements.locked_attempt_source(request.purchase_id),
           {:ok, nil, _} <- start_admission(credentials, request, right, :external) do
        %{state: :start}
      else
        _ -> @denied
      end
    end

    def participant_assessment(credentials, locale, view)
        when locale in ["en", "af"] and view in [:home, :screen] do
      if credentials?(credentials),
        do: Repo.without_query_telemetry(fn -> discover(credentials, locale, view) end),
        else: @denied
    end

    # A server-owned screen reference selects one attempt but grants no authority.
    def participant_assessment(credentials, locale, {:screen, id}) when locale in ["en", "af"],
      do: current(id, {{:participant, locale, :screen}, credentials})

    def participant_assessment(_, _, _), do: @denied

    @doc "Read the complete exact saved neutral revision for deliberate final confirmation."
    def participant_review(credentials, locale, id, revision)
        when locale in ["en", "af"] and is_integer(revision) and revision >= 0 do
      if Ash.DataLayer.in_transaction?(Attempt),
        do: @denied,
        else: current(id, {{:participant_review, locale, revision}, credentials})
    end

    def participant_review(_, _, _, _), do: @denied

    @doc "Re-read only committed accepted-pending under the current canonical original owner."
    def participant_pending(credentials, locale, view) when locale in ["en", "af"] do
      if not Ash.DataLayer.in_transaction?(Attempt) and credentials?(credentials) do
        Repo.without_query_telemetry(fn -> pending_projection(credentials, locale, view) end)
      else
        @denied
      end
    end

    def participant_pending(_, _, _), do: @denied

    defp pending_projection(credentials, locale, view) do
      with {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, %{id: id}} <- active_id(recipient),
           true <- view in [:home, :screen] or view == {:screen, id} do
        current(id, {{:participant_pending, locale, view}, credentials})
      else
        _ -> @denied
      end
    end

    def start_participant_assessment(credentials, locale, operation)
        when locale in ["en", "af"] do
      if credentials?(credentials) and uuid?(operation),
        do:
          Repo.without_query_telemetry(fn -> start_selected(credentials, locale, operation) end),
        else: @denied
    end

    def start_participant_assessment(_, _, _), do: @denied

    defp discover(credentials, locale, view) do
      with {:ok, %{account_id: recipient}} <- Identity.authorize_canonical_session(credentials),
           {:ok, active} <- active_id(recipient) do
        participant_view(credentials, recipient, locale, view, active)
      else
        _ -> @denied
      end
    end

    defp start_selected(credentials, locale, operation) do
      with {:ok, source} <- start_source(credentials, locale) do
        start_attempt(credentials, Map.put(source, :operation_id, operation))
      end
    end

    defp active_id(recipient) do
      Attempt
      |> Ash.Query.filter(recipient_id == ^recipient and state == :active)
      |> Ash.Query.select([:id])
      |> Ash.read_one(authorize?: false)
    end

    defp participant_view(credentials, _, locale, view, %{id: id}) do
      case current(id, {{:participant, locale, view}, credentials}) do
        # Settlement must commit before Home checks the released right.
        {:ok, %{state: :expired}} when view == :home -> start_projection(credentials, locale)
        result -> result
      end
    end

    defp participant_view(credentials, _, locale, :home, nil),
      do: start_projection(credentials, locale)

    defp participant_view(credentials, recipient, locale, :screen, nil) do
      # With no active draft, only rediscover an unambiguous terminal attempt
      # on the existing single held purchase. Never choose among old cycles.
      with {:ok, purchase} <- Entitlements.assessment_purchase(credentials),
           {:ok, %{id: id}} <- terminal_id(recipient, purchase) do
        current(id, {{:participant, locale, :screen}, credentials})
      else
        _ -> @denied
      end
    end

    defp terminal_id(recipient, purchase) do
      Attempt
      |> Ash.Query.filter(
        recipient_id == ^recipient and purchase_id == ^purchase and state in [:expired, :closed]
      )
      |> Ash.Query.select([:id])
      |> Ash.Query.limit(2)
      |> Ash.read_one(authorize?: false)
    end

    defp start_projection(credentials, locale) do
      case start_source(credentials, locale) do
        {:ok, request} -> transaction(fn -> locked_start_projection(credentials, request) end)
        _ -> {:ok, %{state: :unavailable}}
      end
    end

    defp locked_start_projection(credentials, request) do
      with {:ok, %{claim_id: nil} = right} <-
             Entitlements.locked_attempt_source(request.purchase_id),
           {:ok, nil, _} <- start_admission(credentials, request, right, :neutral) do
        %{state: :start}
      else
        _ -> %{state: :unavailable}
      end
    end

    defp start_source(credentials, locale) do
      # Only synthetic test setup can select this publisher. Neither a URL,
      # socket parameter nor cookie can choose the Assessment publication.
      author = Application.get_env(:new_you, :synthetic_participant_assessment_publisher)

      with true <- uuid?(author),
           {:ok, purchase} <- Entitlements.assessment_purchase(credentials),
           {:ok, %{binding: binding}} <- Publications.eligible_version(author, locale) do
        {:ok, %{purchase_id: purchase, author_id: author, locale: locale, binding: binding}}
      else
        _ -> @denied
      end
    end

    # A page cursor lets the TEST dispatcher advance past an unavailable
    # source without losing that obligation on the next sweep.
    def due(cursor) do
      now = now()

      Repo.without_query_telemetry(fn ->
        Attempt
        |> Ash.Query.filter(
          state == :active and is_nil(accepted_at) and
            fragment(
              "NOT EXISTS (SELECT 1 FROM temperament_candidates c WHERE c.id = ? AND c.subject ->> 'source' IS DISTINCT FROM 'neutral-test-v1')",
              candidate_id
            ) and
            (recovery_required or deadline <= ^now or
               (not exists(reminder, true) and warning_at <= ^now))
        )
        |> after_cursor(cursor)
        |> Ash.Query.sort([:warning_at, :id])
        |> Ash.Query.select([:id, :warning_at, :deadline, :recovery_required])
        |> Ash.Query.limit(16)
        |> Ash.read(authorize?: false)
      end)
    end

    defp after_cursor(query, nil), do: query

    defp after_cursor(query, {time, id}),
      do: Ash.Query.filter(query, warning_at > ^time or (warning_at == ^time and id > ^id))

    def preserve_attempt(evidence) do
      with {:ok, %{scope: :assessment_technical_failure, attempt_id: id, claim_id: cycle}} <-
             NewYou.Proof.PlanPaymentObservation.verify(evidence),
           true <- uuid?(id) and uuid?(cycle) do
        transaction(fn -> preserve_locked(id, cycle) end)
      else
        _ -> @denied
      end
    end

    defp preserve_locked(id, cycle) do
      with {:ok, %{claim_id: ^cycle} = source} <- Ash.get(Attempt, id, authorize?: false),
           true <- neutral_candidate?(source),
           {:ok, :outstanding} <- claim_source(source),
           {:ok, %{state: :active, claim_id: ^cycle, accepted_at: nil} = row} <-
             Ash.get(Attempt, id, lock: :for_update, authorize?: false),
           {:ok, _} <- Ash.update(row, %{}, action: :preserve, authorize?: false) do
        %{state: :recovery_required}
      else
        _ -> @denied
      end
    end

    # Separate external technical authority, never the generic neutral
    # certificate or a participant selected flag. Initial preserve is a
    # one-way marker for a live current claimed saved attempt only.
    @doc false
    def preserve_external_attempt(evidence) do
      case ExternalAssessmentParticipant.technical_authority(evidence) do
        {:ok, _} -> transaction(fn -> preserve_external_locked(evidence) end)
        _ -> @denied
      end
    end

    defp preserve_external_locked(evidence) do
      with {:ok, fields} <- ExternalAssessmentParticipant.technical_authority(evidence),
           {:ok, row, binding, at, right} <- locked_source(fields.attempt_id, {:external, :post}),
           true <- ExternalAssessmentParticipant.technical_matches?(fields, row, binding, right),
           :ok <- mark_external_preserved(row, at),
           :ok <- preserved_external_authority(evidence, fields, row, binding, right) do
        %{state: :recovery_required}
      else
        _ -> @denied
      end
    end

    # Existing exact stable tuple is the replay identity. The marker is not a
    # new event ledger or remedy. A previously preserved row never writes again.
    defp mark_external_preserved(%{recovery_required: true}, _), do: :ok

    defp mark_external_preserved(%{recovery_required: false} = row, at) do
      with true <- DateTime.before?(at, row.deadline),
           {:ok, _} <- Ash.update(row, %{}, action: :preserve, authorize?: false) do
        :ok
      else
        _ -> @denied
      end
    end

    # Re-read the actual locked post-effect row and original held claim. A
    # failed current receipt/source/purpose check or elapsed initial deadline
    # aborts the owner transaction; a historical current replay is read-only.
    defp preserved_external_authority(evidence, fields, row, binding, original_right) do
      with {:ok, %{recovery_required: true} = preserved, ^binding, _, right} <-
             locked_source(row.id, {:external, :post}),
           true <-
             ExternalAssessmentParticipant.technical_matches?(fields, preserved, binding, right),
           true <- expiry_identity(preserved) == expiry_identity(row),
           true <- right_identity(right) == right_identity(original_right),
           {:ok, ^fields} <- ExternalAssessmentParticipant.technical_authority(evidence),
           true <- row.recovery_required or DateTime.before?(now(), row.deadline) do
        :ok
      else
        _ -> @denied
      end
    end

    # This separate owner admits custody, never ordinary exercise, from
    # the positively qualified still-current local staff owed restriction.
    @doc false
    def preserve_external_owed_attempt(evidence) do
      case ExternalAssessmentParticipant.owed_technical_authority(evidence) do
        {:ok, _} -> transaction(fn -> preserve_external_owed_locked(evidence) end)
        _ -> @denied
      end
    end

    defp preserve_external_owed_locked(evidence) do
      with {:ok, fields} <- ExternalAssessmentParticipant.owed_technical_authority(evidence),
           {:ok, row, binding, at, right, restriction} <- external_owed_source(fields),
           :ok <- mark_external_preserved(row, at),
           {:ok, %{recovery_required: true} = preserved, ^binding, _, ^right, ^restriction} <-
             external_owed_source(fields),
           true <- expiry_identity(preserved) == expiry_identity(row),
           {:ok, ^fields} <- ExternalAssessmentParticipant.owed_technical_authority(evidence),
           true <- row.recovery_required or DateTime.before?(now(), row.deadline) do
        %{state: :recovery_required}
      else
        _ -> @denied
      end
    end

    defp external_owed_source(fields) do
      entry = fields.recipient_receipt
      expected = {entry.recipient_id, entry.right_id, fields.claim_id, entry.payment_id}

      with {:ok, original} <- Ash.get(Attempt, fields.attempt_id, authorize?: false),
           true <- original.purchase_id == entry.purchase_id,
           {:ok, right, restriction} <-
             Entitlements.locked_external_owed_claim(
               entry.purchase_id,
               expected,
               fields.refund_id
             ),
           {:ok, row, binding, at} <- authorized_row(original, {:external, :post}, right),
           true <- ExternalAssessmentParticipant.technical_matches?(fields, row, binding, right) do
        {:ok, row, binding, at, right, restriction}
      else
        _ -> @denied
      end
    end

    # A distinct acknowledged suspended dispute is custody, never exercise.
    @doc false
    def preserve_external_disputed_attempt(evidence) do
      case ExternalAssessmentParticipant.disputed_technical_authority(evidence) do
        {:ok, _} -> transaction(fn -> preserve_external_disputed_locked(evidence) end)
        _ -> @denied
      end
    end

    defp preserve_external_disputed_locked(evidence) do
      with {:ok, fields} <- ExternalAssessmentParticipant.disputed_technical_authority(evidence),
           {:ok, row, binding, at, right, restriction} <- external_disputed_source(fields),
           :ok <- mark_external_preserved(row, at),
           {:ok, %{recovery_required: true} = preserved, ^binding, _, ^right, ^restriction} <-
             external_disputed_source(fields),
           true <- expiry_identity(preserved) == expiry_identity(row),
           {:ok, ^fields} <- ExternalAssessmentParticipant.disputed_technical_authority(evidence),
           true <- row.recovery_required or DateTime.before?(now(), row.deadline) do
        %{state: :recovery_required}
      else
        _ -> @denied
      end
    end

    defp external_disputed_source(fields) do
      entry = fields.recipient_receipt
      expected = {entry.recipient_id, entry.right_id, fields.claim_id, entry.payment_id}

      with {:ok, original} <- Ash.get(Attempt, fields.attempt_id, authorize?: false),
           true <- original.purchase_id == entry.purchase_id,
           {:ok, right, restriction} <-
             Entitlements.locked_external_disputed_claim(
               entry.purchase_id,
               expected,
               fields.dispute_case_id,
               fields.dispute_receipt_id
             ),
           {:ok, row, binding, at} <-
             authorized_row(original, {:external_disputed_custody, :post}, right),
           true <-
             ExternalAssessmentParticipant.disputed_technical_matches?(
               fields,
               row,
               binding,
               right
             ) do
        {:ok, row, binding, at, right, restriction}
      else
        _ -> @denied
      end
    end

    # A positively qualified staff settlement is required, not generic
    # obsolete status or a participant-supplied terminal flag.
    @doc false
    def reconcile_external_attempt(evidence) do
      case ExternalAssessmentParticipant.terminal_authority(evidence) do
        {:ok, _} -> transaction(fn -> reconcile_external_locked(evidence) end)
        _ -> @denied
      end
    end

    defp reconcile_external_locked(evidence) do
      with {:ok, fields} <- ExternalAssessmentParticipant.terminal_authority(evidence),
           {:ok, row, binding, right, terminal} <- external_terminal_source(fields),
           :closed <- close_obligation(row),
           {:ok, %{state: :closed, recovery_required: false} = closed, ^binding, ^right,
            ^terminal} <-
             external_terminal_source(fields),
           true <- expiry_identity(row) == expiry_identity(closed),
           {:ok, ^fields} <- ExternalAssessmentParticipant.terminal_authority(evidence) do
        :closed
      else
        _ -> @denied
      end
    end

    defp external_terminal_source(fields) do
      entry = fields.recipient_receipt
      expected = {entry.recipient_id, entry.right_id, fields.claim_id, entry.payment_id}

      with {:ok, original} <- Ash.get(Attempt, fields.attempt_id, authorize?: false),
           true <- original.purchase_id == entry.purchase_id,
           {:ok, right, terminal} <-
             Entitlements.locked_external_terminal_claim(
               entry.purchase_id,
               expected,
               fields.refund_id,
               fields.processed_receipt_id
             ),
           {:ok, binding} <- Publications.pinned_external_terminal(original, right),
           :ok <- access({:external, :post}, entry.recipient_id),
           {:ok, row} <- Ash.get(Attempt, fields.attempt_id, lock: :for_update, authorize?: false),
           true <- ExternalAssessmentParticipant.terminal_matches?(fields, row, binding, right),
           {:ok, ^binding} <- Publications.pinned_external_terminal(row, right),
           :ok <- access({:external, :post}, entry.recipient_id) do
        {:ok, row, binding, right, terminal}
      else
        _ -> @denied
      end
    end

    defp claim_source(row) do
      Entitlements.locked_attempt_claim(
        row.purchase_id,
        {row.recipient_id, row.right_id, row.claim_id}
      )
    end

    # A reversible restriction does not settle the paid obligation. Only a
    # terminal owner decision may remove the active fence without a release.
    def reconcile(id) do
      transaction(fn ->
        with {:ok, %Attempt{claim_id: cycle} = source} when not is_nil(cycle) <-
               Ash.get(Attempt, id, authorize?: false),
             true <- neutral_candidate?(source),
             {:error, :obsolete} <- claim_source(source),
             {:ok, %{claim_id: ^cycle, accepted_at: nil} = row} <-
               Ash.get(Attempt, id, lock: :for_update, authorize?: false) do
          close_obligation(row)
        else
          _ -> @denied
        end
      end)
    end

    defp close_obligation(%{state: :closed}), do: :closed

    defp close_obligation(%{state: :active, recovery_required: true} = row) do
      with {:ok, _} <- Ash.update(row, %{}, action: :close_obligation, authorize?: false),
           do: :closed
    end

    defp close_obligation(_), do: @denied

    def expire(id) do
      transaction(fn ->
        with {:ok, %Attempt{} = source} <- Ash.get(Attempt, id, authorize?: false),
             true <- neutral_candidate?(source),
             {:ok, _} <- NewYou.Commerce.FixtureCorrectionSource.lock_purchase(source.purchase_id),
             {:ok, %Attempt{} = row} <- Ash.get(Attempt, id, lock: :for_update, authorize?: false),
             false <- DateTime.before?(now(), row.deadline),
             :ok <- settle(row) do
          :expired
        else
          _ -> @denied
        end
      end)
    end

    # The isolated external journey has no generic sweep or scheduled expiry entry.
    # Read only the immutable candidate discriminator; never depend on a mutable
    # local registry for safety after the receipt has been removed.
    defp neutral_candidate?(row) do
      case Ash.get(Candidate, row.candidate_id, authorize?: false) do
        {:ok, %{subject: %{"source" => "neutral-test-v1"}}} -> true
        _ -> false
      end
    end

    defp settle(%{accepted_at: accepted}) when not is_nil(accepted), do: @denied
    defp settle(%{state: :expired}), do: :ok

    defp settle(%{state: :closed}), do: @denied
    defp settle(%{recovery_required: true}), do: @denied

    defp settle(row) do
      with :ok <- release(row),
           {:ok, _} <- Ash.update(row, %{}, action: :expire, authorize?: false),
           do: :ok
    end

    defp release(%{claim_id: nil}), do: :ok
    defp release(row), do: Entitlements.release_assessment(row.right_id, row.claim_id)

    defp now, do: Process.get({__MODULE__, :clock}, DateTime.utc_now())

    defp start_locked(credentials, request, source_scope) do
      with {:ok, right} <- Entitlements.locked_attempt_source(request.purchase_id),
           query = Ash.Query.filter(Attempt, recipient_id == ^right.recipient_id),
           {:ok, previous} <-
             Ash.read_one(Ash.Query.filter(query, operation_id == ^request.operation_id),
               authorize?: false
             ) do
        recover_or_start(previous, credentials, request, right, source_scope)
      else
        _ -> @denied
      end
    end

    # Only the exact committed operation may use a retired pin.
    defp recover_or_start(%Attempt{} = row, credentials, request, right, source_scope) do
      with true <-
             row.right_id == right.id and row.purchase_id == request.purchase_id and
               row.author_id == request.author_id and row.locale == request.locale,
           {:ok, current, binding, at} <-
             authorized_row(row, start_operation(source_scope, credentials), right),
           true <- binding == request.binding and open?(current, at),
           true <- source_scope == :neutral or right.claim_id == current.claim_id do
        view(current, binding)
      else
        _ -> @denied
      end
    end

    defp recover_or_start(nil, credentials, request, right, source_scope) do
      with {:ok, active, at} <- start_admission(credentials, request, right, source_scope),
           :ok <- vacant(active, request.purchase_id, at, source_scope),
           true <- is_nil(right.claim_id) or (active != nil and active.claim_id == right.claim_id),
           {:ok, row} <- insert_attempt(right, request, at) do
        view(row, request.binding)
      else
        _ -> @denied
      end
    end

    defp start_admission(credentials, request, right, source_scope) do
      %{author_id: author, locale: locale, binding: binding} = request

      with {:ok, %{binding: ^binding}} <-
             eligible_publication(source_scope, author, locale, right),
           :ok <- authorize(credentials, right.recipient_id),
           {:ok, active} <-
             Attempt
             |> Ash.Query.filter(recipient_id == ^right.recipient_id and state == :active)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           {:ok, history} <- Temperament.latest_paid_assessment_delivery(right.recipient_id),
           :ok <- authorize(credentials, right.recipient_id),
           {:ok, %{binding: ^binding}} <-
             eligible_publication(source_scope, author, locale, right),
           at = now(),
           true <- eligible?(history, at) do
        {:ok, active, at}
      else
        _ -> @denied
      end
    end

    defp start_operation(:neutral, credentials), do: {:status, credentials}
    defp start_operation(:external, credentials), do: {:external, {:status, credentials}}

    defp eligible_publication(:neutral, author, locale, _right),
      do: Publications.eligible_version(author, locale)

    defp eligible_publication(:external, author, locale, right),
      do: Publications.eligible_external_for_attempt(author, locale, right)

    defp credentials?(%{session_id: id, token: token})
         when is_binary(token) and byte_size(token) <= 8192, do: uuid?(id)

    defp credentials?(_), do: false

    defp bounded?(credentials, %{
           id: candidate,
           digest: digest,
           version: version,
           reviews: reviews
         })
         when is_binary(digest) and
                byte_size(digest) == 64 and
                is_integer(version) and version > 0 and is_map(reviews) and map_size(reviews) == 5 do
      credentials?(credentials) and uuid?(candidate) and
        Enum.all?(~w(methodology content editorial en af), &uuid?(reviews[&1]))
    end

    defp bounded?(_, _), do: false

    defp current(id, operation) do
      if uuid?(id) and valid_access?(operation),
        do: transaction(fn -> current_locked(id, operation) end),
        else: @denied
    end

    # Current participant operations always carry credentials. The :post
    # worker is admitted only by its separate warning_access?/1 boundary.
    defp valid_access?({:external, {_, credentials}}), do: credentials?(credentials)
    defp valid_access?({_, credentials}), do: credentials?(credentials)

    defp current_locked(id, operation) do
      case locked_source(id, operation) do
        {:ok, row, binding, at, right} -> perform(operation, row, binding, at, right)
        _ -> @denied
      end
    end

    # Communications calls inside its own transaction. Only an explicit
    # terminal owner decision can close the pending reminder.
    def warning_source_locked(id, operation) do
      with true <-
             Ash.DataLayer.in_transaction?(Attempt) and uuid?(id) and warning_access?(operation),
           {:ok, %Attempt{} = source} <- Ash.get(Attempt, id, authorize?: false),
           true <- neutral_candidate?(source),
           {:ok, row, _, at, _} <- locked_source(id, operation),
           true <- open?(row, at) and not DateTime.before?(at, row.warning_at) do
        {:ok, Map.take(row, [:locale, :deadline])}
      else
        {:error, :obsolete} -> {:error, :obsolete}
        _ -> @denied
      end
    end

    # The external warning has no generic id-only worker entry. Its signed
    # bounded fixture authority is checked before source locks and again under
    # the actual current owner/receipt/claim and clock. It returns no answers.
    @doc false
    def external_warning_post_locked(evidence) do
      with true <- Ash.DataLayer.in_transaction?(Attempt),
           {:ok, fields} <- ExternalAssessmentParticipant.warning_authority(evidence),
           {:ok, row, binding, at, right} <- locked_source(fields.attempt_id, {:external, :post}),
           true <- external_warning_open?(row, at, right),
           true <- ExternalAssessmentParticipant.warning_matches?(fields, row, binding, right),
           {:ok, ^fields} <- ExternalAssessmentParticipant.warning_authority(evidence) do
        {:ok, Map.take(row, [:id, :locale, :deadline])}
      else
        _ -> @denied
      end
    end

    # Reading the same committed receipt remains currently eligible after a
    # first valid claim, but never reuses stale posting authority.
    @doc false
    def external_warning_read_locked(credentials, id) do
      with true <-
             Ash.DataLayer.in_transaction?(Attempt) and uuid?(id) and credentials?(credentials),
           {:ok, row, _, at, right} <- locked_source(id, {:external, {:inbox, credentials}}),
           true <- external_warning_open?(row, at, right) do
        {:ok, Map.take(row, [:id, :locale, :deadline])}
      else
        _ -> @denied
      end
    end

    defp external_warning_open?(row, at, right),
      do:
        open?(row, at) and right.claim_id == row.claim_id and
          not DateTime.before?(at, row.warning_at)

    defp warning_access?(:post), do: true
    defp warning_access?({:inbox, credentials}), do: credentials?(credentials)
    defp warning_access?(_), do: false

    defp locked_source(id, operation) do
      with {:ok, %Attempt{} = original} <- Ash.get(Attempt, id, authorize?: false) do
        case source_authority(original, operation) do
          {:error, :obsolete} when operation == :post -> obsolete_locked(original)
          result -> result
        end
      end
    end

    defp obsolete_locked(original) do
      with :allowed <- SyntheticSuppression.attempt_status_locked(original.recipient_id),
           {:ok, %Attempt{} = row} <-
             Ash.get(Attempt, original.id, lock: :for_update, authorize?: false),
           at = now(),
           true <- open?(row, at) and not DateTime.before?(at, row.warning_at) do
        {:error, :obsolete}
      else
        _ -> @denied
      end
    end

    defp source_authority(original, operation) do
      with {:ok, %{id: credit, recipient_id: recipient} = right} <-
             Entitlements.locked_attempt_source(original.purchase_id),
           true <- credit == original.right_id and recipient == original.recipient_id,
           {:ok, row, binding, at} <- authorized_row(original, operation, right) do
        {:ok, row, binding, at, right}
      end
    end

    defp authorized_row(original, operation, right) do
      recipient = original.recipient_id
      # Acquire publication locks before participant and Privacy locks. Recheck
      # natural expiry after the last potentially blocking row lock.
      with {:ok, binding} <- operation_pin(original, operation, right),
           :ok <- access(operation, recipient),
           {:ok, %Attempt{} = row} <-
             Ash.get(Attempt, original.id, lock: :for_update, authorize?: false),
           {:ok, history} <- Temperament.latest_paid_assessment_delivery(recipient),
           :ok <- access(operation, recipient),
           {:ok, ^binding} <- operation_pin(row, operation, right),
           at = now(),
           true <- eligible?(history, at) do
        {:ok, row, binding, at}
      end
    end

    defp operation_pin(row, {:external_disputed_custody, :post}, right),
      do: Publications.pinned_external_disputed_custody(row, right)

    defp operation_pin(row, {:external, _}, right),
      do: Publications.pinned_external_attempt(row, right)

    defp operation_pin(row, _, _right), do: Publications.pinned(row)

    defp access({:external_disputed_custody, :post}, id), do: access(:post, id)

    defp access({:external, operation}, id), do: access(operation, id)

    defp access(:post, id) do
      with {:ok, :allowed} <- Identity.locked_fixture_recipient(id),
           :allowed <- SyntheticSuppression.attempt_status_locked(id),
           do: :ok
    end

    defp access({_, credentials}, id), do: authorize(credentials, id)

    defp perform({:external, {:screen, _}}, row, binding, at, right) do
      with true <- open?(row, at) and right.claim_id == row.claim_id,
           {:ok, questions} <- Progress.external_presentation(row, binding, right) do
        row |> Progress.view(binding) |> Map.merge(%{state: :editing, questions: questions})
      else
        _ -> @denied
      end
    end

    # External status stays read-only. Acceptance, raw result recovery and
    # ordinary unfinished expiry are separate explicit owner operations.
    defp perform({:external, {:status, _}}, row, binding, at, right) do
      if open?(row, at) and right.claim_id == row.claim_id, do: view(row, binding), else: @denied
    end

    defp perform(
           {:external, {{:journey_review, locale, revision}, credentials}},
           row,
           binding,
           at,
           right
         ) do
      if row.locale == locale and open?(row, at),
        do:
          Submissions.review_external(row, binding, right, revision, fn ->
            external_submission_authority(credentials, row, binding)
          end),
        else: @denied
    end

    defp perform(
           {:external, {{:journey_pending, locale}, credentials}},
           %{locale: locale} = row,
           binding,
           _,
           right
         ),
         do:
           Submissions.pending_external(row, binding, right, fn ->
             external_submission_authority(credentials, row, binding)
           end)

    defp perform({:external, {{:journey_pending, _}, _}}, _, _, _, _), do: @denied

    defp perform({:external, {{:submit, input}, credentials}}, row, binding, _, right),
      do:
        Submissions.accept_external(row, binding, right, input, &now/0, fn ->
          external_submission_authority(credentials, row, binding)
        end)

    defp perform({:external, {:recover_submission, credentials}}, row, binding, _, right),
      do:
        Submissions.recover_external(row, binding, right, fn ->
          external_submission_authority(credentials, row, binding)
        end)

    defp perform({:external, {:recover_report, credentials}}, row, binding, _, right),
      do:
        Submissions.prepare_external_report(row, binding, right, fn ->
          external_submission_authority(credentials, row, binding)
        end)

    defp perform({:external, {:expire, credentials}}, row, binding, at, right),
      do: expire_external_locked(row, binding, at, right, credentials)

    defp perform({:external, operation}, row, binding, at, right),
      do: perform(operation, row, binding, at, right)

    defp perform({{:participant_review, locale, revision}, credentials}, row, binding, at, right) do
      if row.locale == locale and open?(row, at),
        do:
          Submissions.review(row, binding, right, revision, fn ->
            submission_authority(credentials, row, binding)
          end),
        else: @denied
    end

    defp perform(
           {{:participant_pending, locale, view}, credentials},
           %{locale: locale} = row,
           binding,
           _,
           right
         ) do
      case Submissions.pending(row, binding, right, fn ->
             submission_authority(credentials, row, binding)
           end) do
        %{state: :accepted_pending} = pending when view == :home -> Map.drop(pending, [:id])
        pending -> pending
      end
    end

    defp perform({{:participant_pending, _, _}, _}, _, _, _, _), do: @denied

    defp perform({{:participant, locale, _}, _}, %{locale: original}, _, _, _)
         when locale != original,
         do: @denied

    # Expiry kept the historical cycle on the attempt but released its
    # exact original right. The locked source has already rechecked owner,
    # publication, Privacy, and Commercial authority before this projection.
    defp perform(
           {{:participant, _, :screen}, _},
           %{state: :expired, recovery_required: false} = row,
           _,
           at,
           %{claim_id: nil}
         ) do
      with false <- DateTime.before?(at, row.deadline),
           {:ok, nil} <- active_id(row.recipient_id) do
        expiry_projection(:screen, row)
      else
        _ -> @denied
      end
    end

    defp perform({{:participant, _, view}, _}, row, binding, at, right) do
      cond do
        right.claim_id != row.claim_id ->
          @denied

        open?(row, at) ->
          participant_projection(row, binding, view)

        row.state == :active and not row.recovery_required and
            not DateTime.before?(at, row.deadline) ->
          with :ok <- settle(row), do: expiry_projection(view, row)

        true ->
          @denied
      end
    end

    defp perform({{:submit, input}, credentials}, row, binding, _, right),
      do:
        Submissions.accept(row, binding, right, input, &now/0, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp perform({:recover_submission, credentials}, row, binding, _, right),
      do:
        Submissions.recover(row, binding, right, fn ->
          submission_authority(credentials, row, binding)
        end)

    defp perform({:recover_report, credentials}, row, binding, _, right),
      do:
        Submissions.prepare_report(row, binding, right, fn ->
          submission_authority(credentials, row, binding)
        end)

    # The substrate deliberately has no participant-facing pending status yet.
    # A future native fulfilment boundary will supply it under current authority.
    defp perform({operation, _}, row, binding, at, right) when operation != :status do
      if open?(row, at) and right.claim_id == row.claim_id do
        case operation do
          :resume -> Progress.view(row, binding)
          {:save, input} -> Progress.save(row, right, binding, input, at)
        end
      else
        @denied
      end
    end

    defp perform({:status, _}, %{accepted_at: accepted}, _, _, _) when not is_nil(accepted),
      do: @denied

    defp perform({:status, _}, %{recovery_required: true}, _, _, _), do: @denied

    defp perform({:status, _}, row, binding, now, _) do
      if row.state == :active and not DateTime.before?(now, row.deadline) do
        with :ok <- settle(row), do: view(%{row | state: :expired}, binding)
      else
        view(row, binding)
      end
    end

    # The original purchase/right and publication/account/Privacy/attempt locks
    # are acquired by current/2. Expiry has its own explicit owner operation;
    # neither the generic sweep nor a read may invoke this transition.
    defp expire_external_locked(
           %{state: :active, accepted_at: nil, recovery_required: false} = row,
           binding,
           at,
           right,
           credentials
         ) do
      with false <- DateTime.before?(at, row.deadline),
           true <- right.claim_id == row.claim_id,
           :ok <- settle(row),
           :ok <- expired_external_authority(row, binding, right, credentials) do
        :expired
      else
        _ -> @denied
      end
    end

    # A retry of A can acknowledge its exact historical terminal state only
    # while that original right is unclaimed and no other attempt is active.
    # If B is active, reject A even before B claims. Once both are terminal,
    # either exact historical acknowledgement is read-only, never a release.
    defp expire_external_locked(
           %{state: :expired, accepted_at: nil, recovery_required: false} = row,
           binding,
           at,
           %{claim_id: nil} = right,
           credentials
         ) do
      with false <- DateTime.before?(at, row.deadline),
           {:ok, false} <- other_active_attempt_exists?(row),
           :ok <- expired_external_authority(row, binding, right, credentials) do
        :expired
      else
        _ -> @denied
      end
    end

    defp expire_external_locked(_, _, _, _, _), do: @denied

    defp other_active_attempt_exists?(row) do
      Attempt
      |> Ash.Query.filter(
        right_id == ^row.right_id and recipient_id == ^row.recipient_id and
          purchase_id == ^row.purchase_id and id != ^row.id and state == :active
      )
      |> Ash.exists(authorize?: false)
    end

    # Re-read actual owner effects rather than relying on the pre-release
    # right or a projected row. Any failed reauthorization rolls both back.
    defp expired_external_authority(row, binding, original_right, credentials) do
      with {:ok, %{claim_id: nil} = right} <-
             Entitlements.locked_attempt_source(row.purchase_id),
           true <- right_identity(right) == right_identity(original_right),
           {:ok, %Attempt{state: :expired, accepted_at: nil, recovery_required: false} = expired} <-
             Ash.get(Attempt, row.id, lock: :for_update, authorize?: false),
           true <- expiry_identity(expired) == expiry_identity(row),
           :ok <- authorize(credentials, expired.recipient_id),
           {:ok, ^binding} <- Publications.pinned_external_attempt(expired, right) do
        :ok
      else
        _ -> @denied
      end
    end

    defp right_identity(right),
      do: Map.take(right, [:id, :purchase_id, :payment_id, :recipient_id, :component, :state])

    defp expiry_identity(row) do
      Map.take(row, [
        :id,
        :recipient_id,
        :purchase_id,
        :right_id,
        :claim_id,
        :operation_id,
        :author_id,
        :candidate_id,
        :locale,
        :started_at,
        :deadline,
        :warning_at,
        :revision,
        :answers,
        :feedback,
        :last_edit,
        :started_scoring_at
      ])
    end

    # Same original publication/account/Privacy/attempt locks were already
    # acquired by authorized_row/2. Recheck the exact scope after calculation
    # and source writes, since natural grant/session expiry can cross a lock.
    defp submission_authority(credentials, row, binding) do
      with :ok <- authorize(credentials, row.recipient_id),
           {:ok, ^binding} <- Publications.pinned(row),
           do: :ok
    end

    # Existing original purchase/right, publication, Account/Privacy and
    # Attempt locks are held. Revalidate the live exact external owner receipt
    # and original claim, never fall back to generic neutral authority.
    defp external_submission_authority(credentials, row, binding) do
      with {:ok, %{id: right_id, recipient_id: recipient, claim_id: claim} = right} <-
             Entitlements.locked_attempt_source(row.purchase_id),
           true <-
             right_id == row.right_id and recipient == row.recipient_id and
               not is_nil(claim) and claim == row.claim_id,
           {:ok, ^binding} <- Publications.pinned_external_attempt(row, right),
           :ok <- authorize(credentials, row.recipient_id) do
        :ok
      else
        _ -> @denied
      end
    end

    defp expiry_projection(:screen, row), do: %{state: :expired, id: row.id}
    defp expiry_projection(:home, _), do: %{state: :expired}

    defp participant_projection(_, _, :home), do: %{state: :continue}

    defp participant_projection(row, binding, :screen) do
      with {:ok, questions} <- Progress.presentation(row, binding) do
        row
        |> Progress.view(binding)
        |> Map.merge(%{state: :editing, questions: questions})
      end
    end

    defp view(row, binding),
      do:
        Map.put(Map.take(row, [:id, :state, :started_at, :deadline, :locale]), :binding, binding)

    defp uuid?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) == {:ok, id}

    def open?(row, now),
      do:
        row.state == :active and not Map.get(row, :recovery_required, false) and
          is_nil(Map.get(row, :accepted_at)) and DateTime.before?(now, row.deadline)

    def eligible?(:none, _), do: true
    def eligible?(%{anniversary: date}, now), do: DateTime.compare(now, date) != :lt

    defp authorize(credentials, id) do
      with {:ok, %{account_id: ^id}} <- Identity.authorize_canonical_session(credentials),
           :allowed <- SyntheticSuppression.attempt_status_locked(id) do
        :ok
      else
        _ -> @denied
      end
    end

    defp transaction(fun) do
      case Repo.without_query_telemetry(fn -> Ash.transact(Attempt, fun) end) do
        {:ok, status} when status in [:expired, :closed] -> {:ok, status}
        {:ok, %{} = result} -> {:ok, result}
        _ -> @denied
      end
    end

    defp insert_attempt(right, request, at) do
      attrs =
        Map.take(request, [:purchase_id, :author_id, :operation_id, :locale])
        |> Map.merge(%{
          recipient_id: right.recipient_id,
          right_id: right.id,
          candidate_id: request.binding.id,
          started_at: at,
          deadline: DateTime.add(at, 720, :hour),
          warning_at: DateTime.add(at, 672, :hour)
        })

      Ash.create(Attempt, attrs, action: :start, authorize?: false)
    end

    defp vacant(nil, _, _, _), do: :ok

    # Only the locked purchase may settle its own due attempt here. Another
    # purchase's attempt settles through expire/1 under its original purchase
    # lock; settling it here would invert the purchase, right and attempt order.
    defp vacant(%{purchase_id: purchase} = row, purchase, now, :neutral) do
      with true <- neutral_candidate?(row),
           false <- DateTime.before?(now, row.deadline),
           do: settle(row)
    end

    defp vacant(_, _, _, _), do: @denied
  end
end
