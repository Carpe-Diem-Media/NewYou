if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentJourneyLive do
    @moduledoc false
    use Phoenix.LiveView, log: false
    import NewYouWeb.Components.Design.Button, only: [primary_button: 1]

    alias Phoenix.LiveView.JS
    alias NewYou.{Identity, Temperament}

    alias NewYouWeb.{
      AssessmentJourneyCopy,
      AssessmentJourneyTransport,
      AssessmentReportPreview,
      AssessmentDeliveredReport,
      PricingTransport
    }

    alias NewYouWeb.Components.SavedAnswerReview
    alias AssessmentJourneyTransport, as: Transport

    @impl true
    def mount(_, %{"assessment_locale" => locale, "assessment_view" => page} = session, socket)
        when page in ["home", "assessment"] do
      with {:ok, owner_scope} <- owner_scope(session),
           {:ok, copy} <- AssessmentJourneyCopy.fetch(locale),
           credentials when is_map(credentials) <- PricingTransport.credentials(session),
           {:ok, _} <- Identity.authorize_canonical_session(credentials) do
        socket =
          assign(socket,
            owner_scope: owner_scope,
            scope: Transport.seal_identity(credentials, owner_scope),
            anchor: session["assessment_anchor"],
            notice_context: Transport.notice_context(credentials, locale, owner_scope),
            notice_scope:
              Transport.notice_scope(
                credentials,
                locale,
                session["assessment_anchor"],
                owner_scope
              ),
            locale: locale,
            page: page,
            copy: copy,
            index: nil,
            moved: false,
            operation: Ecto.UUID.generate(),
            sealed: nil,
            state: :unavailable,
            status: nil,
            draft: nil,
            submit_intent: nil,
            leaving: false
          )

        {:ok, reload(socket)}
      else
        _ -> {:ok, redirect(socket, to: "/login/magic")}
      end
    end

    def mount(_, _, socket), do: {:ok, redirect(socket, to: "/login/magic")}

    # Issued exclusively by the fixed TEST transport in the signed LiveView
    # session. Legacy neutral sessions remain neutral; invalid scope never falls back.
    defp owner_scope(%{"assessment_owner_scope" => "external"}), do: {:ok, :external}
    defp owner_scope(%{"assessment_owner_scope" => "neutral"}), do: {:ok, :neutral}

    defp owner_scope(session) when not is_map_key(session, "assessment_owner_scope"),
      do: {:ok, :neutral}

    defp owner_scope(_), do: :error

    @impl true
    def handle_event("external_reauthorize", _, %{assigns: %{owner_scope: :external}} = socket) do
      {_, current} = external_gate(socket)

      authorized =
        current.assigns.state in [
          :start,
          :continue,
          :editing,
          :review,
          :accepted_pending,
          :report_unavailable,
          :available
        ]

      {:reply, %{authorized: authorized}, current}
    end

    def handle_event(event, params, %{assigns: %{owner_scope: :external}} = socket) do
      case external_gate(socket) do
        {:current, current} -> handle_journey_event(event, params, current)
        {:changed, current} -> {:noreply, current}
      end
    end

    def handle_event(event, params, socket), do: handle_journey_event(event, params, socket)

    # A denied or changed current owner projection resets actual socket state
    # before any event can use old encrypted view or operation data.
    defp external_gate(socket) do
      current = projection(socket)

      case {socket.assigns.state, current} do
        {state, %{state: state}}
        when state in [
               :start,
               :continue,
               :accepted_pending,
               :report_unavailable,
               :available,
               :unavailable,
               :reload_required
             ] ->
          {:current, socket}

        {state, %{state: :editing, id: id, binding: binding, revision: revision}}
        when state in [:editing, :review] ->
          case Transport.read_screen(socket.assigns.sealed, :external) do
            %{id: ^id, binding: ^binding, revision: ^revision} -> {:current, socket}
            _ -> {:changed, fresh(socket, current, :stale, nil)}
          end

        _ ->
          {:changed, fresh(socket, current, nil, nil)}
      end
    end

    defp handle_journey_event("start", _, %{assigns: %{page: "home", state: :start}} = socket) do
      %{locale: locale, operation: operation} = socket.assigns

      case owner_start(socket.assigns.owner_scope, credentials(socket), locale, operation) do
        {:ok, _} ->
          {:noreply,
           redirect(socket, to: path(locale, socket.assigns.owner_scope) <> "/assessment")}

        _ ->
          {:noreply, reconcile_start(socket)}
      end
    end

    defp handle_journey_event(
           "review_final",
           _,
           %{assigns: %{state: :editing, draft: nil}} = socket
         ),
         do: {:noreply, review_final(socket)}

    defp handle_journey_event(
           "confirm_final",
           %{"intent" => token},
           %{assigns: %{state: :review, status: status}} = socket
         )
         when status != :submit_uncertain,
         do: {:noreply, confirm_final(socket, token)}

    defp handle_journey_event(
           "confirm_final",
           _,
           %{assigns: %{state: :review, status: :submit_uncertain}} = socket
         ),
         do: {:noreply, socket}

    defp handle_journey_event(
           "review_back",
           _,
           %{assigns: %{state: :review, status: status}} = socket
         )
         when status != :submit_uncertain, do: {:noreply, reload(socket)}

    defp handle_journey_event(
           "check_final",
           _,
           %{assigns: %{state: :review, status: :submit_uncertain}} = socket
         ),
         do: {:noreply, check_final(socket)}

    defp handle_journey_event(
           event,
           _,
           %{assigns: %{state: :review, status: :submit_uncertain}} = socket
         )
         when event in ["select", "save", "edit", "back", "next", "review_back", "review_final"],
         do: {:noreply, socket}

    defp handle_journey_event("select", %{"choice" => token}, socket),
      do: {:noreply, select(socket, token)}

    defp handle_journey_event("save", params, socket) do
      updated = save(socket, params["choice"])
      known? = updated.assigns.status in [:saved, :stale, :failed, :validation]
      {:noreply, push_event(updated, "assessment-save-response", %{known: known?})}
    end

    defp handle_journey_event(
           "check",
           _,
           %{assigns: %{state: :reload_required, locale: locale}} = socket
         ),
         do:
           {:noreply,
            redirect(socket, to: path(locale, socket.assigns.owner_scope) <> "/assessment")}

    defp handle_journey_event(
           "check",
           _,
           %{assigns: %{state: :review, status: :submit_uncertain}} = socket
         ),
         do: {:noreply, check_final(socket)}

    defp handle_journey_event("check", _, %{assigns: %{state: state}} = socket)
         when state in [:review, :accepted_pending, :report_unavailable],
         do: {:noreply, reload(socket)}

    defp handle_journey_event("check", _, %{assigns: %{page: "assessment"}} = socket) do
      current =
        if socket.assigns.sealed,
          do: refresh_open(socket, preserve_draft: true),
          else: reload(socket)

      resolved? = current.assigns.state == :editing
      {:noreply, push_event(current, "assessment-progress-checked", %{resolved: resolved?})}
    end

    defp handle_journey_event(direction, _, socket) when direction in ["back", "next"],
      do: {:noreply, move(socket, direction)}

    defp handle_journey_event("home", %{"unconfirmed" => "true"}, socket),
      do: {:noreply, show_leave_confirmation(socket, true)}

    defp handle_journey_event("home", _, %{assigns: %{draft: draft}} = socket)
         when not is_nil(draft),
         do: {:noreply, show_leave_confirmation(socket, false)}

    defp handle_journey_event("home", _, socket),
      do:
        {:noreply, redirect(socket, to: path(socket.assigns.locale, socket.assigns.owner_scope))}

    defp handle_journey_event("edit", _, %{assigns: %{sealed: nil}} = socket),
      do: {:noreply, assign(socket, leaving: false)}

    defp handle_journey_event("edit", _, socket),
      do: {:noreply, refresh_open(socket, preserve_draft: true)}

    defp handle_journey_event(_, _, socket), do: {:noreply, socket}

    defp review_final(socket) do
      credentials = credentials(socket)

      with %{state: :editing, id: id} = screen <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope),
           {:ok, ^id} <-
             Transport.attempt(
               credentials,
               screen.locale,
               socket.assigns.anchor,
               socket.assigns.owner_scope
             ),
           {:ok, %{state: :review} = review} <-
             owner_review(
               socket.assigns.owner_scope,
               credentials,
               screen.locale,
               id,
               screen.revision
             ),
           true <- review.binding == screen.binding do
        assign(socket,
          state: :review,
          scope: Transport.seal_identity(credentials, socket.assigns.owner_scope),
          sealed: Transport.screen(review, socket.assigns.owner_scope),
          submit_intent:
            Transport.final_intent(
              credentials,
              review,
              Ecto.UUID.generate(),
              socket.assigns.owner_scope
            ),
          status: nil,
          draft: nil,
          leaving: false
        )
      else
        _ -> reload(socket)
      end
    end

    defp confirm_final(socket, token) do
      credentials = credentials(socket)
      locale = socket.assigns.locale

      with true <-
             is_binary(token) and byte_size(token) <= 4096 and
               token === socket.assigns.submit_intent,
           {:ok, id, request} <-
             Transport.read_final_intent(credentials, locale, token, socket.assigns.owner_scope),
           {:ok, ^id} <-
             Transport.attempt(
               credentials,
               locale,
               socket.assigns.anchor,
               socket.assigns.owner_scope
             ),
           %{state: :review, id: ^id, revision: revision, binding: binding} <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope),
           true <- request.revision == revision and request.binding == binding do
        # The acknowledgement alone is not a durable UI state. Independently
        # read the committed owner freeze and cutoff after the action returns.
        _ = owner_submit(socket.assigns.owner_scope, credentials, id, request)
        reconcile_final(socket, credentials, request, id)
      else
        _ -> reload(socket)
      end
    end

    defp check_final(socket) do
      credentials = credentials(socket)
      locale = socket.assigns.locale

      with {:ok, id} <-
             Transport.attempt(
               credentials,
               locale,
               socket.assigns.anchor,
               socket.assigns.owner_scope
             ),
           %{state: :review, id: ^id, revision: revision, binding: binding} <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope) do
        case owner_pending(socket.assigns.owner_scope, credentials, locale, {:screen, id}) do
          {:ok, %{state: state} = accepted}
          when state in [:accepted_pending, :report_unavailable] ->
            fresh(socket, accepted, nil, nil)

          _ ->
            check_unaccepted(socket, credentials, locale, id, revision, binding)
        end
      else
        _ -> reload(socket)
      end
    end

    defp check_unaccepted(socket, credentials, locale, id, revision, binding) do
      case owner_review(socket.assigns.owner_scope, credentials, locale, id, revision) do
        {:ok, %{state: :review, binding: ^binding} = review} ->
          case Transport.read_final_intent(
                 credentials,
                 locale,
                 socket.assigns.submit_intent,
                 socket.assigns.owner_scope
               ) do
            {:ok, ^id, %{revision: ^revision, binding: ^binding}} ->
              assign(socket,
                sealed: Transport.screen(review, socket.assigns.owner_scope),
                status: nil
              )

            _ ->
              reload(socket)
          end

        _ ->
          reload(socket)
      end
    end

    defp reconcile_final(socket, credentials, request, id) do
      case owner_pending(socket.assigns.owner_scope, credentials, request.locale, {:screen, id}) do
        {:ok, %{state: state} = accepted}
        when state in [:accepted_pending, :report_unavailable] ->
          fresh(socket, accepted, nil, nil)

        _ ->
          case owner_review(
                 socket.assigns.owner_scope,
                 credentials,
                 request.locale,
                 id,
                 request.revision
               ) do
            {:ok, %{state: :review, binding: binding}} when binding == request.binding ->
              assign(socket, status: :submit_uncertain)

            _ ->
              reload(socket)
          end
      end
    end

    defp reconcile_start(socket) do
      case projection(socket) do
        %{state: :continue} = current -> fresh(socket, current, nil, nil)
        _ -> fresh(socket, %{state: :unavailable}, nil, nil)
      end
    end

    defp select(socket, token) do
      with %{state: :editing} = screen <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope),
           {:ok, key} <- selection(socket, screen, token),
           %{state: :editing} = current <- current_screen(socket, screen) do
        %{id: id} = Enum.at(screen.questions, socket.assigns.index)
        draft = if screen.answers[id] == key, do: nil, else: token
        status = if draft, do: :unsaved
        fresh(socket, current, status, draft)
      else
        {:stale, changed} -> fresh(socket, changed, :stale, nil)
        %{state: _} = cleared -> fresh(socket, cleared, nil, nil)
        _ -> refresh_open(socket)
      end
    end

    defp move(%{assigns: %{draft: draft}} = socket, _) when not is_nil(draft),
      do: refresh_open(socket, preserve_draft: true)

    defp move(socket, direction) do
      with %{state: :editing} = old <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope),
           %{state: :editing} = current <- current_screen(socket, old) do
        index = socket.assigns.index + if(direction == "next", do: 1, else: -1)
        socket |> assign(index: index, moved: true) |> fresh(current, nil, nil)
      else
        {:stale, changed} -> fresh(socket, changed, :stale, nil)
        %{state: _} = cleared -> fresh(socket, cleared, nil, nil)
        _ -> refresh_open(socket)
      end
    end

    defp save(socket, token) do
      credentials = credentials(socket)

      with %{state: :editing, id: id} = screen <-
             Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope),
           true <-
             Transport.attempt(
               credentials,
               screen.locale,
               socket.assigns.anchor,
               socket.assigns.owner_scope
             ) == {:ok, id},
           {:ok, option} <- selection(socket, screen, token) do
        question = Enum.at(screen.questions, socket.assigns.index)
        confirm_save(socket, credentials, screen, question.id, option)
      else
        :error ->
          case refresh_open(socket) do
            %{assigns: %{state: :editing, status: :stale}} = current -> current
            %{assigns: %{state: :editing}} = current -> assign(current, status: :validation)
            other -> other
          end

        _ ->
          fresh(socket, %{state: :reload_required}, :failed, nil)
      end
    end

    defp confirm_save(socket, credentials, screen, question, option) do
      input = %{
        binding: screen.binding,
        locale: screen.locale,
        revision: screen.revision,
        change: %{question => option}
      }

      result = owner_save(socket.assigns.owner_scope, credentials, screen.id, input)
      # Both owner actions authorize the same login and attempt. A page reference
      # reaching its age limit between these actions cannot change the selection.
      current =
        assessment_projection(
          credentials,
          screen.locale,
          {:screen, screen.id},
          socket.assigns.owner_scope
        )

      case result do
        {:ok, receipt} -> acknowledge(socket, screen, current, receipt, question, option)
        _ -> failed_save(socket, screen, current)
      end
    end

    defp acknowledge(socket, screen, current, receipt, question, option) do
      exact =
        Map.take(receipt, [:id, :binding, :locale, :deadline]) ==
          Map.take(screen, [:id, :binding, :locale, :deadline]) and
          receipt.revision == screen.revision + 1 and receipt.answers[question] == option

      case compare_screen(current, screen.id, receipt.revision) do
        %{state: :editing} = current when exact -> fresh(socket, current, :saved, nil)
        {:stale, changed} -> fresh(socket, changed, :stale, nil)
        %{state: :editing} = current -> fresh(socket, current, :uncertain, nil)
        other -> fresh(socket, other, nil, nil)
      end
    end

    defp failed_save(socket, screen, current) do
      case compare_screen(current, screen.id, screen.revision) do
        {:stale, changed} -> fresh(socket, changed, :stale, nil)
        %{state: :editing} = current -> fresh(socket, current, :failed, socket.assigns.draft)
        other -> fresh(socket, other, nil, nil)
      end
    end

    defp selection(socket, screen, token) do
      %{id: id, options: options} = question = Enum.at(screen.questions, socket.assigns.index)

      with {:ok, key} <-
             Transport.read_choice(
               choice_binding(socket, screen, question),
               token,
               socket.assigns.owner_scope
             ),
           true <- List.keymember?(options, key, 0),
           true <- is_binary(id) do
        {:ok, key}
      else
        _ -> :error
      end
    end

    defp current_screen(socket, expected),
      do: compare_screen(projection(socket), expected.id, expected.revision)

    defp compare_screen(%{state: :editing, id: id} = screen, id, revision) do
      if screen.revision == revision, do: screen, else: {:stale, screen}
    end

    defp compare_screen(%{state: :editing}, _, _), do: %{state: :unavailable}
    defp compare_screen(other, _, _), do: other

    defp show_leave_confirmation(socket, unconfirmed?) do
      current =
        if socket.assigns.sealed, do: refresh_open(socket, preserve_draft: true), else: socket

      assign(current, leaving: unconfirmed? or not is_nil(current.assigns.draft))
    end

    defp refresh_open(socket, opts \\ []) do
      case Transport.read_screen(socket.assigns.sealed, socket.assigns.owner_scope) do
        %{state: :editing} = original ->
          apply_refresh(socket, current_screen(socket, original), opts)

        _ ->
          fresh(socket, %{state: :reload_required}, nil, nil)
      end
    end

    defp apply_refresh(socket, %{state: :editing} = current, opts) do
      draft = if opts[:preserve_draft], do: socket.assigns.draft
      status = if draft, do: :unsaved
      fresh(socket, current, status, draft)
    end

    defp apply_refresh(socket, {:stale, changed}, _), do: fresh(socket, changed, :stale, nil)
    defp apply_refresh(socket, denied, _), do: fresh(socket, denied, nil, nil)

    defp reload(socket), do: fresh(socket, projection(socket), nil, nil)

    defp projection(%{assigns: %{page: "home", locale: locale}} = socket),
      do: assessment_projection(credentials(socket), locale, :home, socket.assigns.owner_scope)

    defp projection(%{assigns: %{locale: locale, anchor: anchor}} = socket) do
      credentials = credentials(socket)

      case Transport.attempt(credentials, locale, anchor, socket.assigns.owner_scope) do
        {:ok, id} ->
          assessment_projection(credentials, locale, {:screen, id}, socket.assigns.owner_scope)

        :error ->
          %{state: :reload_required}
      end
    end

    defp assessment_projection(credentials, locale, view, scope) do
      case Transport.projection(credentials, locale, view, scope) do
        {:ok, result} -> result
        _ -> %{state: :unavailable}
      end
    end

    defp fresh(socket, %{state: :editing, questions: questions} = screen, status, draft) do
      last = length(questions) - 1
      preferred = socket.assigns.index || first_unanswered(screen, last)

      assign(socket,
        state: :editing,
        scope: Transport.seal_identity(credentials(socket), socket.assigns.owner_scope),
        index: min(last, max(0, preferred)),
        sealed: Transport.screen(screen, socket.assigns.owner_scope),
        status: status,
        draft: draft,
        submit_intent: nil,
        leaving: false
      )
    end

    defp fresh(socket, %{state: state}, status, _) do
      assign(socket,
        state: state,
        status: status,
        sealed: nil,
        draft: nil,
        submit_intent: nil,
        leaving: false
      )
    end

    defp first_unanswered(screen, last),
      do: Enum.find_index(screen.questions, &(not Map.has_key?(screen.answers, &1.id))) || last

    # Each rendered option is an opaque, short-lived reference tied to this
    # page instance and view of the attempt. It is not an authorization grant.
    defp choice_binding(%{assigns: assigns}, screen, question),
      do: {assigns.operation, screen.id, screen.revision, screen.binding.digest, question.id}

    defp credentials(socket),
      do: Transport.identity(socket.assigns.scope, socket.assigns.owner_scope)

    defp owner_start(:neutral, credentials, locale, operation),
      do: Temperament.start_participant_assessment(credentials, locale, operation)

    defp owner_start(:external, credentials, locale, operation),
      do: Temperament.start_external_attempt(credentials, locale, operation)

    defp owner_review(:neutral, credentials, locale, id, revision),
      do: Temperament.participant_review(credentials, locale, id, revision)

    defp owner_review(:external, credentials, locale, id, revision),
      do: Temperament.external_participant_review(credentials, locale, id, revision)

    defp owner_pending(:neutral, credentials, locale, view),
      do: Temperament.participant_pending(credentials, locale, view)

    defp owner_pending(:external, credentials, locale, view),
      do: Temperament.external_participant_pending(credentials, locale, view)

    defp owner_submit(:neutral, credentials, id, request),
      do: Temperament.submit_attempt(credentials, id, request)

    defp owner_submit(:external, credentials, id, request),
      do: Temperament.submit_external_attempt(credentials, id, request)

    defp owner_save(:neutral, credentials, id, input),
      do: Temperament.save_progress(credentials, id, input)

    defp owner_save(:external, credentials, id, input),
      do: Temperament.save_external_progress(credentials, id, input)

    defp path(locale, :neutral), do: "/participant/" <> locale
    defp path(locale, :external), do: "/participant-external/" <> locale

    defp display(assigns) do
      case Transport.read_screen(assigns.sealed, assigns.owner_scope) do
        %{state: :editing} = screen ->
          question = Enum.at(screen.questions, assigns.index)
          binding = choice_binding(%{assigns: assigns}, screen, question)

          selected =
            case Transport.read_choice(binding, assigns.draft, assigns.owner_scope) do
              {:ok, option} -> option
              _ -> screen.answers[question.id]
            end

          options =
            Enum.map(question.options, fn {key, text} ->
              {Transport.choice(binding, key, assigns.owner_scope), text, selected == key}
            end)

          %{
            options: options,
            question: question.label,
            count: length(screen.questions),
            complete: Enum.all?(screen.questions, &Map.has_key?(screen.answers, &1.id)),
            deadline: screen.deadline
          }

        _ ->
          nil
      end
    end

    defp deadline_text(deadline, "af") do
      months = ~w(Jan Feb Mrt Apr Mei Jun Jul Aug Sep Okt Nov Des)

      Calendar.strftime(deadline, "%d %b %Y, %H:%M UTC",
        abbreviated_month_names: &Enum.at(months, &1 - 1)
      )
    end

    defp deadline_text(deadline, "en"), do: Calendar.strftime(deadline, "%d %b %Y, %H:%M UTC")

    defp render_current(%{owner_scope: :neutral} = assigns), do: {assigns, nil}

    defp render_current(%{owner_scope: :external} = assigns) do
      credentials = Transport.identity(assigns.scope, :external)
      view = if assigns.page == "home", do: :home, else: anchored_view(credentials, assigns)
      current = assessment_projection(credentials, assigns.locale, view, :external)

      render_external_current(assigns, credentials, assigns.state, current)
    end

    defp render_external_current(
           assigns,
           _credentials,
           :editing,
           %{
             state: :editing,
             id: id,
             revision: revision,
             binding: binding
           } = screen
         ) do
      case Transport.read_screen(assigns.sealed, :external) do
        %{id: ^id, revision: ^revision, binding: ^binding} ->
          {assign(assigns, :sealed, Transport.screen(screen, :external)), nil}

        _ ->
          {denied_render(assigns), nil}
      end
    end

    defp render_external_current(assigns, credentials, :review, %{
           state: :editing,
           id: id,
           revision: revision,
           binding: binding
         }) do
      with %{state: :review, id: ^id, revision: ^revision, binding: ^binding} <-
             Transport.read_screen(assigns.sealed, :external),
           {:ok, %{state: :review, binding: ^binding} = review} <-
             owner_review(:external, credentials, assigns.locale, id, revision) do
        {assign(assigns, :sealed, Transport.screen(review, :external)), nil}
      else
        _ -> {denied_render(assigns), nil}
      end
    end

    defp render_external_current(assigns, _credentials, _state, %{state: :available} = report),
      do: {assign(denied_render(assigns), :state, :available), report}

    defp render_external_current(assigns, _credentials, _state, %{state: state})
         when state in [:accepted_pending, :report_unavailable],
         do: {assign(denied_render(assigns), :state, state), nil}

    defp render_external_current(assigns, _credentials, state, %{state: state})
         when state in [:start, :continue, :reload_required, :unavailable],
         do: {assigns, nil}

    defp render_external_current(assigns, _credentials, _state, _current),
      do: {denied_render(assigns), nil}

    defp anchored_view(credentials, assigns) do
      case Transport.attempt(credentials, assigns.locale, assigns.anchor, :external) do
        {:ok, id} -> {:screen, id}
        _ -> :unavailable
      end
    end

    defp denied_render(assigns),
      do:
        assign(assigns,
          state: :unavailable,
          sealed: nil,
          draft: nil,
          submit_intent: nil,
          status: nil,
          leaving: false
        )

    @impl true
    def render(assigns) do
      {assigns, report} = render_current(assigns)

      review =
        case Transport.read_screen(assigns.sealed, assigns.owner_scope) do
          %{state: :review, rows: rows} -> rows
          _ -> nil
        end

      assigns =
        assign(assigns, display: display(assigns), review_rows: review, delivered_report: report)

      ~H"""
      <section :if={@owner_scope == :external} id="assessment-external-offline" role="status" hidden>
        <p>{@copy.uncertain}</p>
        <a href={path(@locale, @owner_scope) <> if(@page == "assessment", do: "/assessment", else: "")}>{@copy.check}</a>
      </section>
      <main
        id="main-content"
        lang={@locale}
        class="mx-auto max-w-2xl px-design-base py-design-xl"
        phx-hook={
          if @owner_scope == :external, do: "NewYouWeb.AssessmentJourneyLive.ExternalAssessmentGuard"
        }
      >
        <section :if={@page == "home" and @state == :start} aria-labelledby="assessment-title">
          <h1 id="assessment-title">{@copy.start}</h1>
          <p>{@copy.start_details}</p>
          <.primary_button id="assessment-start" phx-click="start">{@copy.start_button}</.primary_button>
        </section>

        <section :if={@page == "home" and @state == :continue} aria-labelledby="assessment-title">
          <h1 id="assessment-title">{@copy.continue}</h1>
          <p>{@copy.continue_details}</p>
          <a id="assessment-continue" href={path(@locale, @owner_scope) <> "/assessment"}>{@copy.continue}</a>
        </section>

        <section :if={@display} aria-labelledby="assessment-question-heading">
          <h1 id="assessment-question-heading" tabindex="-1">
            {String.replace(@copy.question, ["{current}", "{total}"], fn
              "{current}" -> Integer.to_string(@index + 1)
              "{total}" -> Integer.to_string(@display.count)
            end)}
          </h1>
          <span
            :if={@moved}
            id={"assessment-question-focus-#{@index}"}
            hidden
            phx-mounted={JS.focus(to: "#assessment-question-heading")}
          ></span>
          <p>{@copy.choose}</p>

          <form
            id="assessment-question"
            novalidate
            phx-change="select"
            phx-submit="save"
            phx-auto-recover="ignore"
          >
            <fieldset aria-describedby={@status == :validation && "assessment-answer-error"}>
              <legend>{@display.question}</legend>
              <label :for={{token, answer, checked} <- @display.options} class="block py-design-sm">
                <input type="radio" name="choice" value={token} checked={checked} required />
                {answer}
              </label>
            </fieldset>
            <p
              :if={@status == :validation}
              id="assessment-answer-error"
              role="alert"
              tabindex="-1"
            >
              {@copy.validation}
            </p>
            <.primary_button type="submit" phx-disable-with={@copy.saving}>
              {if @status == :failed, do: @copy.retry, else: @copy.save}
            </.primary_button>
            <p class="hidden phx-submit-loading:block" role="status" aria-live="polite">
              {@copy.saving}
            </p>
          </form>
          <nav aria-labelledby="assessment-question-heading">
            <button :if={@index > 0} type="button" phx-click="back">{@copy.back}</button>
            <button :if={@index + 1 < @display.count} type="button" phx-click="next">{@copy.next}</button>
          </nav>
          <button
            :if={@display.complete && is_nil(@draft)}
            id="assessment-review-final"
            type="button"
            phx-click="review_final"
          >{@copy.review_final}</button>
          <p>
            <strong>{@copy.deadline}</strong>
            <time id="assessment-deadline" datetime={DateTime.to_iso8601(@display.deadline)}>
              {String.replace(
                @copy.deadline_details,
                "{deadline}",
                deadline_text(@display.deadline, @locale)
              )}
            </time>
          </p>
        </section>

        <section :if={@state == :review && @review_rows} aria-labelledby="assessment-review-heading">
          <h1 id="assessment-review-heading" tabindex="-1" phx-mounted={JS.focus()}>
            {@copy.review_final}
          </h1>
          <SavedAnswerReview.review_rows locale={@locale} rows={@review_rows} />
          <p>{@copy.final_details}</p>
          <form
            :if={@status != :submit_uncertain}
            id="assessment-final-submit"
            phx-submit="confirm_final"
            phx-auto-recover="ignore"
          >
            <input type="hidden" name="intent" value={@submit_intent} />
            <.primary_button type="submit" phx-disable-with={@copy.confirm_final}>{@copy.confirm_final}</.primary_button>
          </form>
          <button
            :if={@status == :submit_uncertain}
            id="assessment-final-check"
            type="button"
            phx-click="check_final"
            phx-mounted={JS.focus()}
          >{@copy.check}</button>
          <button :if={@status != :submit_uncertain} type="button" phx-click="review_back">{@copy.edit}</button>
        </section>

        <section :if={@state == :accepted_pending} id="assessment-accepted-pending" aria-live="polite">
          <AssessmentReportPreview.preview locale={@locale} state={:pending} />
          <button
            :if={@owner_scope == :external}
            id="assessment-pending-check"
            type="button"
            phx-click="check"
          >{@copy.check}</button>
        </section>

        <section
          :if={@state == :report_unavailable && @owner_scope == :external}
          id="assessment-report-unavailable"
          aria-live="polite"
        >
          <AssessmentReportPreview.preview locale={@locale} state={:unavailable} />
          <button id="assessment-report-unavailable-check" type="button" phx-click="check">
            {@copy.check}
          </button>
        </section>

        <section
          :if={@state == :available && @owner_scope == :external && @page == "home"}
          aria-live="polite"
        >
          <p role="status">{AssessmentReportPreview.wording(@locale, :ready)}</p>
          <a id="assessment-open-report" href={path(@locale, @owner_scope) <> "/assessment"}>
            {AssessmentReportPreview.wording(@locale, :next_step)}
          </a>
        </section>

        <AssessmentDeliveredReport.report
          :if={
            @state == :available && @owner_scope == :external && @page == "assessment" &&
              @delivered_report
          }
          locale={@locale}
          report={@delivered_report}
        />

        <section :if={@state in [:expired, :unavailable, :reload_required]} role="status">
          <p>{if @state == :expired, do: @copy.expired, else: @copy.unavailable}</p>
          <a
            :if={@page == "assessment" && @state == :reload_required && @notice_scope}
            href={path(@locale, @owner_scope) <> "/assessment"}
          >
            {@copy.check}
          </a>
        </section>

        <div :if={@page == "assessment" && !@leaving}>
          <button :if={@notice_scope && @state != :expired} type="button" phx-click="home">
            {@copy.home}
          </button>
          <a :if={@state == :expired} href={path(@locale, @owner_scope)}>{@copy.home}</a>
        </div>
        <div
          :if={@page == "assessment" && !@notice_scope && @state != :expired}
          id="assessment-entry-recovery"
          phx-update="ignore"
          data-notice-context={@notice_context}
        >
          <p id="assessment-connection-status" role="status" aria-live="polite" hidden>
            {@copy.uncertain}
          </p>
          <section id="assessment-local-warning" aria-labelledby="assessment-local-leave" hidden>
            <h2 id="assessment-local-leave" tabindex="-1">{@copy.leave}</h2>
            <p>{@copy.leave_details}</p>
            <button data-assessment-keep type="button">{@copy.edit}</button>
            <a data-assessment-leave href={path(@locale, @owner_scope)}>{@copy.leave_home}</a>
          </section>
          <%!-- Run before the native links are exposed, not after LiveView joins.
                A prior local notice can prompt, never select an attempt or confirm a save. --%>
          <script>
            (() => {
              const box = document.currentScript.parentElement
              let pending = false
              try {
                const prior = history.state?.assessmentNotice
                if (performance.getEntriesByType("navigation")[0]?.type === "reload" &&
                    Array.isArray(prior) && prior[0] === box.dataset.noticeContext &&
                    typeof prior[1] === "string" && /^[A-Za-z0-9_-]{43}$/.test(prior[1])) {
                  pending = sessionStorage.getItem("newyou-assessment-notice:" + prior[1]) === "1"
                }
              } catch { /* No evidence: keep the ordinary native navigation. */ }
              if (!pending) return
              box.querySelector("#assessment-connection-status").hidden = false
              const warning = box.querySelector("#assessment-local-warning")
              box.addEventListener("click", event => {
                if (event.target.closest("a[data-assessment-home]")) {
                  event.preventDefault()
                  warning.hidden = false
                  box.querySelector("#assessment-local-leave").focus()
                } else if (event.target.closest("button[data-assessment-keep]")) {
                  warning.hidden = true
                  box.querySelector("a[data-assessment-home]").focus()
                } else if (event.target.closest("a[data-assessment-reload]")) {
                  event.preventDefault()
                  location.reload()
                }
              })
            })()
          </script>
          <a
            id="assessment-reconnected-check"
            data-assessment-reload
            href={path(@locale, @owner_scope) <> "/assessment"}
          >
            {@copy.check}
          </a>
          <a data-assessment-home href={path(@locale, @owner_scope)}>{@copy.home}</a>
        </div>
        <section :if={@leaving} aria-labelledby="assessment-leave">
          <h2 id="assessment-leave" tabindex="-1" phx-mounted={JS.focus()}>{@copy.leave}</h2>
          <p>{@copy.leave_details}</p>
          <button type="button" phx-click="edit">{@copy.edit}</button>
          <a id="assessment-leave-home" href={path(@locale, @owner_scope)}>{@copy.leave_home}</a>
        </section>

        <p
          id="assessment-save-status"
          role="status"
          aria-live="polite"
          aria-atomic="true"
          data-save-status={@status}
        >
          {if @status && @status != :validation, do: Map.fetch!(@copy, @status)}
        </p>
        <div
          :if={@notice_scope && @state != :expired}
          id="assessment-connection"
          phx-hook=".AssessmentConnection"
          phx-update="ignore"
          data-notice-scope={@notice_scope}
          data-notice-context={@notice_context}
        >
          <p id="assessment-connection-status" role="status" aria-live="polite" hidden>
            {@copy.uncertain}
          </p>
          <button
            type="button"
            id="assessment-reconnected-check"
            phx-click="check"
            hidden
          >
            {@copy.check}
          </button>
          <p id="assessment-offline-edit" role="status" hidden>{@copy.unsaved}</p>
          <dialog id="assessment-offline-leave" aria-labelledby="assessment-offline-heading">
            <h2 id="assessment-offline-heading" tabindex="-1">{@copy.leave}</h2>
            <p>{@copy.leave_details}</p>
            <form method="dialog"><button type="submit">{@copy.edit}</button></form>
            <a href={path(@locale, @owner_scope)}>{@copy.leave_home}</a>
          </dialog>
        </div>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".ExternalAssessmentGuard">
          // No protected display is kept visible across disconnect or BFCache.
          // The server decides again; a client flag never authorizes a view.
          export default {
            mounted() {
              this.blocked = false
              this.generation = 0
              this.pagehide = () => { this.generation++; this.lock() }
              this.pageshow = event => { if (event.persisted) location.reload() }
              window.addEventListener("pagehide", this.pagehide)
              window.addEventListener("pageshow", this.pageshow)
              this.reauthorize()
            },
            lock() {
              this.blocked = true
              this.el.hidden = true
              this.el.inert = true
              const status = document.getElementById("assessment-external-offline")
              if (status) status.hidden = false
            },
            reauthorize() {
              const generation = ++this.generation
              this.lock()
              this.pushEvent("external_reauthorize", {}, ({authorized}) => {
                if (authorized !== true || generation !== this.generation || !this.el.isConnected ||
                    !this.el.closest("[data-phx-session]")?.classList.contains("phx-connected")) return
                this.blocked = false
                this.el.hidden = false
                this.el.inert = false
                const status = document.getElementById("assessment-external-offline")
                if (status) status.hidden = true
              })
            },
            disconnected() { this.generation++; this.lock() },
            reconnected() { this.reauthorize() },
            beforeUpdate() { if (this.blocked) this.lock() },
            updated() { if (this.blocked) this.lock() },
            destroyed() {
              this.generation++
              window.removeEventListener("pagehide", this.pagehide)
              window.removeEventListener("pageshow", this.pageshow)
            }
          }
        </script>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".AssessmentConnection">
          // A same-login, same-attempt, same-tab marker remembers only that confirmation
          // is pending. It carries no answer, attempt ID, or write authority.
          export default {
            mounted() {
              const {noticeContext, noticeScope} = this.el.dataset
              this.key = "newyou-assessment-notice:" + noticeScope
              // A new authoritative selection replaces only this entry's local pointer.
              try { history.replaceState({...history.state, assessmentNotice: [noticeContext, noticeScope]}, "") }
              catch { /* An optional hint; the owning read remains authoritative. */ }
              this.awaiting = false
              this.uncertain = this.readNotice()
              this.main = this.el.closest("main")
              this.offlineEdit = this.el.querySelector("#assessment-offline-edit")
              this.inputListener = event => {
                if (!event.target.matches("#assessment-question input[name=choice]")) return
                const status = this.main.querySelector("#assessment-save-status")
                if (status.dataset.saveStatus === "saved") status.hidden = true
                if (!this.connected()) this.offlineEdit.hidden = false
              }
              this.main.addEventListener("input", this.inputListener)
              this.submitListener = event => {
                if (event.target.id !== "assessment-question") return
                if (!this.connected()) {
                  event.preventDefault()
                  event.stopPropagation()
                  this.offlineEdit.hidden = false
                  return
                }
                this.awaiting = true
                this.main.querySelector("#assessment-save-status").hidden = true
                this.storeNotice(true)
              }
              document.addEventListener("submit", this.submitListener, true)
              this.homeListener = event => {
                const home = event.target.closest('button[phx-click="home"]')
                if (!home) return
                if (this.connected()) {
                  home.setAttribute("phx-value-unconfirmed", String(this.awaiting || this.uncertain))
                  return
                }
                event.preventDefault()
                event.stopPropagation()
                const dialog = this.el.querySelector("#assessment-offline-leave")
                const status = this.main.querySelector("#assessment-save-status").dataset.saveStatus
                if (this.awaiting || this.uncertain || !this.offlineEdit.hidden || ["unsaved", "failed"].includes(status)) {
                  dialog.showModal()
                  dialog.querySelector("h2").focus()
                } else {
                  location.assign(dialog.querySelector("a").href)
                }
              }
              this.main.addEventListener("click", this.homeListener)
              this.handleEvent("assessment-save-response", ({known}) => {
                this.awaiting = false
                this.uncertain ||= !known
                this.storeNotice(this.uncertain)
                this.renderUncertainty(true)
                const error = this.main.querySelector("#assessment-answer-error")
                // LiveView restores focus to the submitter when it finishes processing the reply.
                if (error) requestAnimationFrame(() => error.focus())
              })
              this.handleEvent("assessment-progress-checked", ({resolved}) => {
                if (resolved !== true) return
                this.awaiting = false
                this.uncertain = false
                this.storeNotice(false)
                this.renderUncertainty(true)
              })
              this.renderUncertainty(true)
            },
            connected() {
              return this.liveSocket.isConnected() && !!this.el.closest(".phx-connected")
            },
            disconnected() {
              if (this.awaiting) this.uncertain = true
              this.renderUncertainty(false)
            },
            reconnected() {
              this.uncertain ||= this.readNotice() || !this.offlineEdit.hidden
              this.offlineEdit.hidden = true
              this.renderUncertainty(true)
            },
            destroyed() {
              document.removeEventListener("submit", this.submitListener, true)
              this.main.removeEventListener("click", this.homeListener)
              this.main.removeEventListener("input", this.inputListener)
            },
            readNotice() {
              try { return sessionStorage.getItem(this.key) === "1" } catch { return this.awaiting }
            },
            storeNotice(pending) {
              try {
                if (pending) sessionStorage.setItem(this.key, "1")
                else sessionStorage.removeItem(this.key)
              } catch { /* Storage is optional. The owning read is still required. */ }
            },
            renderUncertainty(connected) {
              const message = this.el.querySelector("#assessment-connection-status")
              const action = this.el.querySelector("#assessment-reconnected-check")
              const status = this.main.querySelector("#assessment-save-status")
              const actionable = ["stale", "failed"].includes(status.dataset.saveStatus)
              status.hidden = this.awaiting || (this.uncertain && !actionable)
              message.hidden = !this.uncertain
              action.hidden = !this.uncertain
              action.disabled = !connected
            }
          }
        </script>
        <button
          :if={@display && @status in [:stale, :failed, :uncertain]}
          type="button"
          phx-click="check"
        >{@copy.check}</button>
      </main>
      """
    end
  end
end
