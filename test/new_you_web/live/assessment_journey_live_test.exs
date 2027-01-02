defmodule NewYouWeb.AssessmentJourneyLiveTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import NewYou.CandidateFixtures
  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0]

  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{DeclarationFixtures, P805}
  alias NewYou.Temperament

  require Ash.Query

  @endpoint NewYouWeb.Endpoint

  test "reload display hints use the same signed-in login and language only" do
    alias NewYouWeb.AssessmentJourneyTransport, as: Transport
    first = %{session_id: "fictional-login-one"}
    second = %{session_id: "fictional-login-two"}

    context = Transport.notice_context(first, "en")
    assert context == Transport.notice_context(first, "en")
    refute context == Transport.notice_context(first, "af")
    refute context == Transport.notice_context(second, "en")
    refute context =~ first.session_id
  end

  test "signed-in Home discovers only the owner's saved draft without rendering answers" do
    fixture(fn paid, author, binding ->
      participant = paid.recipient

      assert {:ok, attempt} =
               Temperament.start_attempt(participant.credentials, %{
                 purchase_id: paid.accepted.purchase_id,
                 author_id: author,
                 operation_id: Ecto.UUID.generate(),
                 locale: "af",
                 binding: binding
               })

      assert {:ok, saved} =
               Temperament.save_progress(participant.credentials, attempt.id, %{
                 binding: binding,
                 locale: "af",
                 revision: 0,
                 change: %{"q1" => "o2"}
               })

      fresh = new_session(participant)
      owner_conn = get(signed_in(fresh, "af"), "/participant/af")
      owner_html = html_response(owner_conn, 200)
      assert owner_html =~ ~r/<html[^>]+lang="af"/
      {:ok, owner_home, html} = live(owner_conn)
      assert has_element?(owner_home, "#assessment-continue")
      refute html =~ "Twee"
      refute html =~ attempt.id

      before = assessment_snapshot(paid)
      unrelated = verified_party()

      for outsider <- [unrelated, paid.payer] do
        assert_unavailable(outsider, "af", private_markers(paid, attempt))
        assert [] = DeclarationFixtures.rows(Temperament.Attempt, outsider)
      end

      assert assessment_snapshot(paid) == before

      {:ok, resumed, _} = live(signed_in(fresh, "af"), "/participant/af/assessment")
      assert has_element?(resumed, "#assessment-question input[type=radio]:checked")

      assert has_element?(
               resumed,
               "#assessment-deadline[datetime='#{DateTime.to_iso8601(saved.deadline)}']"
             )
    end)
  end

  test "T03-07 revoked, expired and closed owner sessions cannot discover a saved draft" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      attempt = start_attempt!(paid, author, binding, "en")
      save_fixture_answer!(paid, attempt)
      before = assessment_snapshot(paid)
      revoked = new_session(owner)
      expired = new_session(owner)
      assert :ok = NewYou.Identity.PasswordSession.logout(revoked.credentials)

      assert %{num_rows: 1} =
               NewYou.Repo.query!(
                 "UPDATE sessions SET expires_at = now() - interval '1 second' WHERE id = $1",
                 [Ecto.UUID.dump!(expired.credentials.session_id)]
               )

      for participant <- [revoked, expired] do
        assert_login_required(participant, private_markers(paid, attempt))
      end

      assert_continuation(owner, attempt)

      assert %{num_rows: 1} =
               NewYou.Repo.query!(
                 "UPDATE accounts SET account_status = 'closed_terminal' WHERE id = $1",
                 [Ecto.UUID.dump!(owner.account_id)]
               )

      assert_login_required(owner, private_markers(paid, attempt))
      assert assessment_snapshot(paid) == before
    end)
  end

  test "AC036 synthetic completed-deletion suppression removes access to a saved draft" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      attempt = start_attempt!(paid, author, binding, "af")
      save_fixture_answer!(paid, attempt)
      assert_continuation(owner, attempt)
      credit = assessment_credit(paid)
      assert :ok = DeclarationFixtures.restrict(owner, :deletion)
      assert_unavailable(owner, "af", private_markers(paid, attempt))
      assert assessment_snapshot(paid) == {[], credit}
    end)
  end

  test "AC006 retirement denies a previously offered Start and direct entry" do
    with_publication(package(), fn f, binding ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        allow_attempts(paid)
        owner = paid.recipient
        {:ok, home, _} = live(signed_in(owner, "en"), "/participant/en")
        assert has_element?(home, "#assessment-start")
        before = assessment_snapshot(paid)
        assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)
        {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch("en")
        assert home |> element("#assessment-start") |> render_click() =~ copy.unavailable
        assert_unavailable(owner, "en", [paid.accepted.purchase_id])
        assert assessment_snapshot(paid) == before
      end)
    end)
  end

  test "AC006 retirement keeps the saved draft on its original binding" do
    with_publication(package(), fn f, binding ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        allow_attempts(paid)
        attempt = start_attempt!(paid, f.author.id, binding, "af")
        save_fixture_answer!(paid, attempt)
        before = assessment_snapshot(paid)
        assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)
        assert_continuation(paid.recipient, attempt)
        assert assessment_snapshot(paid) == before
      end)
    end)
  end

  test "AC007 a selected declaration on a plan alone cannot open a digital assessment" do
    with_publication(package(), fn _, _ ->
      owner = verified_party()
      assert {:ok, _} = NewYou.Commerce.OfferFixtures.set_credit(owner, :none)
      plan = PaidFixtureBundle.grant_unrelated_plan!(owner)
      DeclarationFixtures.allow(owner)
      input = %{operation_id: Ecto.UUID.generate(), origin: :self_reported, primary: :blue}
      assert {:ok, id} = Temperament.declare(owner.credentials, plan.purchase_id, input)

      operation = Ecto.UUID.generate()

      assert {:ok, ^id} =
               Temperament.select_profile(owner.credentials, plan.purchase_id, id, operation)

      rights = DeclarationFixtures.rights(owner)
      assert_unavailable(owner, "en", [id, plan.purchase_id])
      assert [] = DeclarationFixtures.rows(Temperament.Attempt, owner)
      assert DeclarationFixtures.rights(owner) == rights
      assert {:ok, %{id: ^id}} = Temperament.selected_profile(owner.credentials, plan.purchase_id)
    end)
  end

  test "AC061 a verified technical hold is unavailable, never shown as ordinary expiry" do
    fixture(fn paid, author, binding ->
      attempt = start_attempt!(paid, author, binding, "en")
      save_fixture_answer!(paid, attempt)

      evidence =
        proof(%{
          scope: :assessment_technical_failure,
          attempt_id: attempt.id,
          claim_id: assessment_credit(paid).claim_id
        })

      assert {:ok, %{state: :recovery_required}} = Temperament.preserve_attempt(evidence)
      before = assessment_snapshot(paid)
      assert_unavailable(paid.recipient, "en", private_markers(paid, attempt))
      assert assessment_snapshot(paid) == before
    end)
  end

  defp assessment_snapshot(paid) do
    {DeclarationFixtures.rows(Temperament.Attempt, paid.recipient), assessment_credit(paid)}
  end

  defp private_markers(paid, attempt) do
    [
      attempt.id,
      paid.recipient.account_id,
      paid.accepted.purchase_id,
      DateTime.to_iso8601(attempt.deadline),
      ~s("q1"),
      ~s("o1"),
      ~s("o2")
    ]
  end

  defp assert_continuation(owner, attempt) do
    locale = attempt.locale
    {:ok, home, _} = live(signed_in(owner, locale), "/participant/#{locale}")
    assert has_element?(home, "#assessment-continue")
    {:ok, view, _} = live(signed_in(owner, locale), "/participant/#{locale}/assessment")
    assert has_element?(view, "#assessment-question input:checked")
    deadline = DateTime.to_iso8601(attempt.deadline)
    assert has_element?(view, "#assessment-deadline[datetime='#{deadline}']")
  end

  defp assert_login_required(participant, markers) do
    for path <- ["/participant/en", "/participant/en/assessment"] do
      conn = get(signed_in(participant, "en"), path)
      assert redirected_to(conn) == "/login/magic"
      refute String.contains?(conn.resp_body, markers)
    end
  end

  defp assert_unavailable(participant, locale, markers) do
    {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)

    for path <- ["/participant/#{locale}", "/participant/#{locale}/assessment"] do
      conn = get(signed_in(participant, locale), path)
      initial = html_response(conn, 200)
      {:ok, _view, connected} = live(conn)

      for html <- [initial, connected] do
        assert html =~ copy.unavailable

        refute String.contains?(html, [
                 copy.start,
                 copy.continue,
                 copy.expired,
                 copy.hold | markers
               ])

        refute html =~ ~r/id="assessment-(start|continue|question|deadline)"|data-save-status=/
        refute html =~ ~r/>\s*(One|Two|Een|Twee)\s*</
      end
    end
  end

  test "can start and confirm an English save through the actual LiveView" do
    fixture(fn paid, _, _ ->
      participant = paid.recipient
      conn = get(signed_in(participant, "en"), "/participant/en")
      assert html_response(conn, 200)
      {:ok, home, _} = live(conn)

      {:ok, form_conn} =
        home
        |> element("#assessment-start")
        |> render_click()
        |> follow_redirect(signed_in(participant, "en"))

      {:ok, form_view, _} = live(form_conn)
      assert has_element?(form_view, "#assessment-question-heading", "Question 1 of 1")
      refute has_element?(form_view, "#assessment-save-status", "Your progress is saved.")

      form_view |> form("#assessment-question", choice: choice(form_view, 0)) |> render_submit()
      assert has_element?(form_view, "#assessment-save-status", "Your progress is saved.")
    end)
  end

  test "a save requires the current page reference; a fresh mount resumes the same attempt" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      attempt = start_attempt!(paid, author, binding, "en")
      path = "/participant/en/assessment"
      {:ok, view, _} = live(signed_in(owner, "en"), path)
      submit = form(view, "#assessment-question", choice: choice(view, 0))

      # Discard only the ephemeral page reference. This exercises the unavailable
      # reference result without changing either the session or the attempt clock.
      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns, &Map.put(&1, :anchor, nil))
      end)

      render_submit(submit)
      assert has_element?(view, ~s(a[href="#{path}"]), "Check saved progress")
      assert has_element?(view, "#assessment-save-status", "We couldn’t save your changes.")
      assert_push_event(view, "assessment-save-response", %{known: true})
      refute has_element?(view, "#assessment-question")
      refute has_element?(view, "#assessment-save-status", "Your progress is saved.")

      assert {:ok, %{revision: 0, answers: %{}}} =
               Temperament.participant_assessment(owner.credentials, "en", {:screen, attempt.id})

      {:ok, fresh, _} = live(signed_in(owner, "en"), path)
      fresh |> form("#assessment-question", choice: choice(fresh, 0)) |> render_submit()
      assert has_element?(fresh, "#assessment-save-status", "Your progress is saved.")

      assert {:ok, current} =
               Temperament.participant_assessment(owner.credentials, "en", {:screen, attempt.id})

      assert {current.id, current.revision, current.answers, current.deadline} ==
               {attempt.id, 1, %{"q1" => "o1"}, attempt.deadline}
    end)
  end

  test "a separate signed-in tab with an older revision cannot replace a confirmed save" do
    fixture(fn paid, _, _ ->
      participant = paid.recipient
      {:ok, home, _} = live(signed_in(participant, "en"), "/participant/en")

      assert {:error, {:redirect, %{to: "/participant/en/assessment"}}} =
               home |> element("#assessment-start") |> render_click()

      {:ok, original, _} = live(signed_in(participant, "en"), "/participant/en/assessment")
      {:ok, stale, _} = live(signed_in(participant, "en"), "/participant/en/assessment")
      {:ok, empty_stale, _} = live(signed_in(participant, "en"), "/participant/en/assessment")

      original |> form("#assessment-question", choice: choice(original, 0)) |> render_submit()
      assert has_element?(original, "#assessment-save-status", "Your progress is saved.")

      empty_stale |> form("#assessment-question") |> render_submit()

      assert has_element?(
               empty_stale,
               ~s(#assessment-save-status[data-save-status="stale"]),
               "There’s a newer saved version."
             )

      assert has_element?(empty_stale, ~s(button[phx-click="check"]), "Check saved progress")
      refute has_element?(empty_stale, "#assessment-answer-error")
      refute has_element?(empty_stale, "#assessment-save-status", "Your progress is saved.")

      stale |> form("#assessment-question", choice: choice(stale, 1)) |> render_submit()
      assert has_element?(stale, "#assessment-save-status", "There’s a newer saved version.")
      refute has_element?(stale, "#assessment-save-status", "Your progress is saved.")

      assert {:ok, %{revision: 1, answers: %{"q1" => "o1"}}} =
               Temperament.participant_assessment(participant.credentials, "en", :screen)
    end)
  end

  test "checking progress keeps a compatible unsaved selection and its Home warning" do
    fixture(fn paid, author, binding ->
      start_attempt!(paid, author, binding, "en")
      {:ok, view, _} = live(signed_in(paid.recipient, "en"), "/participant/en/assessment")
      view |> form("#assessment-question", choice: choice(view, 1)) |> render_change()
      assert has_element?(view, "#assessment-save-status[data-save-status=unsaved]")

      render_hook(view, "check", %{})
      assert_push_event(view, "assessment-progress-checked", %{resolved: true})
      assert has_element?(view, "#assessment-save-status[data-save-status=unsaved]")
      assert has_element?(view, "label:nth-of-type(2) input[checked]")
      view |> element(~s(button[phx-click="home"])) |> render_click()
      assert has_element?(view, "#assessment-leave")
      assert is_nil(assessment_credit(paid).claim_id)
    end)
  end

  test "malformed and replayed saves alongside a valid edit cannot duplicate its effect" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      attempt = start_attempt!(paid, author, binding, "en")
      path = "/participant/en/assessment"
      {:ok, noisy, _} = live(signed_in(owner, "en"), path)
      replay = choice(noisy, 0)
      noisy |> form("#assessment-question", choice: replay) |> render_submit()
      assert %{claim_id: claim} = assessment_credit(paid)
      assert is_binary(claim)

      other = new_session(owner)
      {:ok, valid, _} = live(signed_in(other, "en"), path)
      edit = form(valid, "#assessment-question", choice: choice(valid, 1))
      tokens = [replay | Enum.map(1023..1025, &String.duplicate("x", &1))]
      parent = self()

      burst =
        Task.async(fn ->
          for round <- 1..3, token <- tokens do
            html = render_hook(noisy, "save", %{"choice" => token})
            refute html =~ "Your progress is saved."
            refute html =~ attempt.id
            if round == 1 and token == replay, do: send(parent, :rejected)
          end
        end)

      assert_receive :rejected, 5_000
      render_submit(edit)
      assert has_element?(valid, "#assessment-save-status", "Your progress is saved.")
      Task.await(burst, 10_000)
      current_token = choice(noisy, 0)
      assert :ok = NewYou.Identity.PasswordSession.logout(owner.credentials)
      render_hook(noisy, "save", %{"choice" => current_token})
      refute has_element?(noisy, "#assessment-question")
      refute has_element?(noisy, "#assessment-save-status", "Your progress is saved.")

      assert {:ok, %{revision: 2, answers: %{"q1" => "o2"}}} =
               Temperament.participant_assessment(other.credentials, "en", :screen)

      assert %{claim_id: ^claim, state: :held_unconsumed} = assessment_credit(paid)
    end)
  end

  for locale <- ~w(en af) do
    @retry_locale locale
    test "R3-450-1 rejected valid save retains the selection for one successful retry (#{locale})" do
      locale = @retry_locale
      {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)

      fixture(fn paid, author, binding ->
        owner = paid.recipient
        %{id: id, deadline: deadline} = start_attempt!(paid, author, binding, locale)
        %{id: credit, claim_id: nil} = assessment_credit(paid)
        path = "/participant/#{locale}/assessment"
        {:ok, view, _} = live(signed_in(owner, locale), path)
        {:ok, stale, _} = live(signed_in(owner, locale), path)
        submit = "#assessment-question button[type=submit]"
        selected = "#assessment-question label:nth-of-type(2) input:checked"
        assert has_element?(view, submit, copy.save)

        view |> form("#assessment-question", choice: choice(view, 1)) |> render_change()
        assert has_element?(view, selected)
        assert has_element?(view, "#assessment-save-status", copy.unsaved)

        Temperament.AssessmentBrowserProof.with_rejected_save(assessment_credit(paid), fn ->
          view |> form("#assessment-question") |> render_submit()
        end)

        assert_push_event(view, "assessment-save-response", %{known: true})
        assert has_element?(view, "#assessment-save-status[role=status]", copy.failed)
        refute has_element?(view, "#assessment-save-status", copy.saved)
        assert has_element?(view, selected)
        assert has_element?(view, submit <> ":not([disabled])", copy.retry)

        assert {:ok, %{id: ^id, revision: 0, answers: answers}} =
                 Temperament.resume_attempt(owner.credentials, id)

        assert answers == %{}
        assert %{id: ^credit, state: :held_unconsumed, claim_id: nil} = assessment_credit(paid)

        view |> form("#assessment-question") |> render_submit()
        assert has_element?(view, "#assessment-save-status", copy.saved)
        assert has_element?(view, submit, copy.save)
        assert %{id: ^credit, state: :held_unconsumed, claim_id: claim} = assessment_credit(paid)
        assert is_binary(claim)

        stale |> form("#assessment-question", choice: choice(stale, 0)) |> render_submit()
        assert has_element?(stale, "#assessment-save-status", copy.stale)
        assert has_element?(stale, submit, copy.save)
        refute has_element?(stale, submit, copy.retry)

        fresh = new_session(owner)
        {:ok, resumed, _} = live(signed_in(fresh, locale), path)
        assert has_element?(resumed, selected)

        assert {:ok, %{id: ^id, deadline: ^deadline, revision: 1, answers: saved}} =
                 Temperament.participant_assessment(fresh.credentials, locale, :screen)

        assert saved == %{"q1" => "o2"}

        assert %{claim_id: ^claim, right_id: ^credit} =
                 Ash.get!(Temperament.Attempt, id, authorize?: false)

        assert %{id: ^credit, state: :held_unconsumed, claim_id: ^claim} = assessment_credit(paid)
      end)
    end
  end

  test "LiveView waits for the independent committed owner edit before reporting a stale save" do
    fixture(fn paid, _, _ ->
      participant = paid.recipient
      {:ok, home, _} = live(signed_in(participant, "en"), "/participant/en")
      assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()

      {:ok, browser, _} =
        live(signed_in(new_session(participant), "en"), "/participant/en/assessment")

      assert {:ok, attempt} =
               Temperament.participant_assessment(participant.credentials, "en", :screen)

      parent = self()

      holder =
        P805.independent_fixture_task(fn ->
          Ash.transact(NewYou.Temperament.Attempt, fn ->
            assert {:ok, saved} =
                     Temperament.save_progress(participant.credentials, attempt.id, %{
                       binding: attempt.binding,
                       locale: "en",
                       revision: 0,
                       change: %{"q1" => "o1"}
                     })

            send(parent, {:holding_assessment, P805.scalar("SELECT pg_backend_pid()")})

            receive do
              :commit_assessment -> saved
            after
              8_000 -> flunk("assessment commit barrier timed out")
            end
          end)
        end)

      assert_receive {:holding_assessment, backend}, 5_000
      submit = form(browser, "#assessment-question", choice: choice(browser, 1))
      waiter = Task.async(fn -> render_submit(submit) end)

      try do
        observer = P805.independent_fixture_task(fn -> await_browser_block(backend, 150) end)
        Task.await(observer, 5_000)
      after
        send(holder.pid, :commit_assessment)
      end

      assert {:ok, %{revision: 1}} = Task.await(holder, 8_000)
      assert Task.await(waiter, 8_000) =~ "There’s a newer saved version."
      refute has_element?(browser, "#assessment-save-status", "Your progress is saved.")

      assert {:ok, %{revision: 1, answers: %{"q1" => "o1"}}} =
               Temperament.participant_assessment(participant.credentials, "en", :screen)
    end)
  end

  test "anonymous browser access is redirected and no final-submission route exists" do
    assert get(build_conn(), "/participant/en").status == 302
    assert get(build_conn(), "/participant/en/assessment/submit").status == 404
  end

  test "participant HTTP outcomes expose only the redacted request and necessary LiveView context" do
    fixture(fn paid, _, _ ->
      owner = paid.recipient

      request = fn path ->
        :get
        |> Plug.Test.conn(path)
        |> Plug.Test.init_test_session(%{
          identity_session_id: owner.credentials.session_id,
          identity_token: owner.credentials.token,
          identity_locale: "en"
        })
        |> @endpoint.call(@endpoint.init([]))
      end

      mount = request.("/participant/en")
      redirect = Plug.Test.conn(:get, "/participant/en") |> @endpoint.call(@endpoint.init([]))
      missing = request.("/participant/en/assessment/submit")
      assert [mount.status, redirect.status, missing.status] == [200, 302, 404]

      for response <- [mount, redirect, missing] do
        assert Enum.all?(
                 [:params, :body_params, :query_params, :cookies, :req_cookies, :resp_cookies],
                 &(Map.fetch!(response, &1) == %{})
               )

        assert response.req_headers == [] and response.query_string == ""
        assert is_nil(response.secret_key_base)
        assert Plug.Conn.get_resp_header(response, "set-cookie") == []
      end

      assert mount.assigns == %{live_module: NewYouWeb.AssessmentJourneyLive}

      assert Map.keys(mount.private) |> Enum.sort() == [
               :phoenix_endpoint,
               :plug_session,
               :plug_session_fetch
             ]

      assert Map.keys(mount.private.plug_session) --
               ~w(_csrf_token identity_locale pricing_credentials) == []

      for response <- [redirect, missing],
          do: assert(response.private == %{} and response.assigns == %{})

      assert missing.request_path == "/participant" and missing.path_info == ["participant"]
    end)
  end

  for locale <- ~w(en af) do
    @diagnostic_locale locale
    test "valid, missing and foreign choices return redacted LiveView diagnostics (#{locale})" do
      locale = @diagnostic_locale
      {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)

      fixture(fn paid, _, _ ->
        participant = paid.recipient
        {:ok, home, _} = live(signed_in(participant, locale), "/participant/#{locale}")
        assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()

        {:ok, form_view, _} =
          live(signed_in(participant, locale), "/participant/#{locale}/assessment")

        {:ok, other, _} =
          live(signed_in(new_session(participant), locale), "/participant/#{locale}/assessment")

        foreign = choice(other, 0)
        listener = make_ref()

        :ok =
          :telemetry.attach_many(
            listener,
            [
              [:phoenix, :live_view, :handle_event, :start],
              [:phoenix, :live_view, :handle_event, :stop]
            ],
            &__MODULE__.collect_save_diagnostics/4,
            {self(), participant.credentials}
          )

        try do
          validation_log =
            ExUnit.CaptureLog.capture_log([level: :debug], fn ->
              form_view |> form("#assessment-question") |> render_submit()
              assert has_element?(form_view, "#assessment-answer-error", copy.validation)
              render_hook(form_view, "save", %{"choice" => foreign})
            end)

          assert has_element?(form_view, "#assessment-answer-error")
          token = choice(form_view, 0)

          save_log =
            ExUnit.CaptureLog.capture_log([level: :debug], fn ->
              form_view |> form("#assessment-question", choice: token) |> render_submit()
            end)

          assert has_element?(form_view, "#assessment-save-status", copy.saved)

          for submission <- [nil, :crypto.hash(:sha256, foreign), :crypto.hash(:sha256, token)],
              phase <- [:start, :stop] do
            assert_receive {:assessment_save_diagnostic, ^phase, ^submission, true}
          end

          leaked? =
            String.contains?(validation_log <> save_log, [
              token,
              foreign,
              participant.credentials.token,
              ~s("q1" => "o1")
            ])

          refute leaked?
        after
          :telemetry.detach(listener)
        end
      end)
    end
  end

  for locale <- ["en", "af"] do
    @locale locale
    test "MG450-02/03 Home needs attempt permission and reconciles withdrawal (#{locale})" do
      locale = @locale

      before_permission(package(), fn paid, _, _ ->
        owner = paid.recipient
        assert_start_denied(paid, locale)
        allow_attempts(paid)
        {:ok, home, _} = live(signed_in(owner, locale), "/participant/#{locale}")
        assert has_element?(home, "#assessment-start")

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: owner.account_id})
                 )

        {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)
        html = home |> element("#assessment-start") |> render_click()
        refute html =~ copy.failed
        assert html =~ copy.unavailable
        assert_start_denied(paid, locale)
      end)
    end

    test "MG450-03 Start racing a committed draft offers Continue (#{locale})" do
      locale = @locale

      fixture(fn paid, author, binding ->
        {:ok, home, _} = live(signed_in(paid.recipient, locale), "/participant/#{locale}")
        attempt = start_attempt!(paid, author, binding, locale)
        {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)
        html = home |> element("#assessment-start") |> render_click()
        assert has_element?(home, "#assessment-continue")
        refute html =~ copy.failed

        assert {:ok, %{id: id, revision: 0, answers: answers}} =
                 Temperament.participant_assessment(paid.recipient.credentials, locale, :screen)

        assert id == attempt.id and answers == %{}
        assert is_nil(assessment_credit(paid).claim_id)
      end)
    end

    test "MG450-04 overdue Home settles once before projecting Start (#{locale})" do
      locale = @locale

      fixture(fn paid, author, binding ->
        owner = paid.recipient
        attempt = due_attempt!(paid, author, binding, -721, locale)
        %{id: credit, claim_id: claim} = assessment_credit(paid)
        assert is_binary(claim)
        path = "/participant/#{locale}"
        conn = get(signed_in(owner, locale), path)
        html = html_response(conn, 200)
        assert html =~ "assessment-start"

        assert %{id: ^credit, claim_id: nil, state: :held_unconsumed} =
                 released = assessment_credit(paid)

        {:ok, view, connected} = live(conn)
        assert has_element?(view, "#assessment-start")

        for body <- [html, connected, html_response(get(signed_in(owner, locale), path), 200)] do
          assert body =~ "assessment-start"
          refute body =~ "assessment-question"
          refute body =~ attempt.id
          refute body =~ if(locale == "af", do: "Een", else: "One")
        end

        assert {:ok, %{state: :expired, deadline: deadline}} =
                 Temperament.attempt_status(owner.credentials, attempt.id)

        assert deadline == attempt.deadline
        assert assessment_credit(paid) == released
      end)
    end

    test "confirmed expiry and original credit release survive both mounts and repeated reads (#{locale})" do
      locale = @locale

      fixture(fn paid, author, binding ->
        owner = paid.recipient
        credit = assessment_credit(paid)
        assert is_nil(credit.claim_id)
        attempt = due_attempt!(paid, author, binding, -721, locale)

        assert %{id: original_credit, claim_id: claim} = assessment_credit(paid)
        assert original_credit == credit.id
        assert is_binary(claim)
        assert DateTime.diff(attempt.deadline, attempt.started_at, :hour) == 720
        path = "/participant/#{locale}/assessment"
        conn = get(signed_in(owner, locale), path)
        copy = NewYouWeb.AssessmentJourneyCopy.fetch(locale) |> elem(1)
        assert html_response(conn, 200) =~ copy.expired
        assert %{id: ^original_credit, claim_id: nil} = released = assessment_credit(paid)
        assert released.state == credit.state

        assert {:ok, connected, html} = live(conn)
        assert html =~ copy.expired
        refute has_element?(connected, "#assessment-question")

        assert {:ok, %{state: :expired, deadline: deadline}} =
                 Temperament.attempt_status(owner.credentials, attempt.id)

        assert deadline == attempt.deadline

        for _ <- 1..2 do
          assert {:ok, %{state: :expired}} =
                   Temperament.participant_assessment(owner.credentials, locale, :screen)

          assert html_response(get(signed_in(owner, locale), path), 200) =~ copy.expired
          assert assessment_credit(paid) == released
        end

        refute html_response(get(signed_in(owner, locale), "/participant/#{locale}"), 200) =~
                 copy.expired

        other_locale = if locale == "en", do: "af", else: "en"

        assert {:error, :unavailable} =
                 Temperament.participant_assessment(owner.credentials, other_locale, :screen)

        suspended = Ash.update!(released, %{}, action: :suspend_component, authorize?: false)

        assert {:error, :unavailable} =
                 Temperament.participant_assessment(owner.credentials, locale, :screen)

        Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)

        newer = start_attempt!(paid, author, binding, locale)
        refute newer.id == attempt.id

        assert {:ok, %{state: :editing, id: current}} =
                 Temperament.participant_assessment(owner.credentials, locale, :screen)

        assert current == newer.id
        assert %{id: ^original_credit, claim_id: nil} = assessment_credit(paid)
      end)
    end
  end

  test "an unavailable owner recheck does not resolve uncertain progress; a later authoritative recheck can" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      attempt = start_attempt!(paid, author, binding, "en")
      save_fixture_answer!(paid, attempt)
      assert {:ok, view, _} = live(signed_in(owner, "en"), "/participant/en/assessment")
      assert has_element?(view, "#assessment-question input[type=radio]:checked")
      held = assessment_credit(paid)
      suspended = Ash.update!(held, %{}, action: :suspend_component, authorize?: false)

      view |> element("#assessment-reconnected-check") |> render_click()
      assert_push_event(view, "assessment-progress-checked", %{resolved: false})
      refute has_element?(view, "#assessment-question")
      assert has_element?(view, "#assessment-reconnected-check")
      assert render(view) =~ "We can’t open this assessment right now."
      refute render(view) =~ "Your progress is saved."

      Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
      view |> element("#assessment-reconnected-check") |> render_click()
      assert_push_event(view, "assessment-progress-checked", %{resolved: true})
      assert has_element?(view, "#assessment-question input[type=radio]:checked")
      refute render(view) =~ "Your progress is saved."
      assert assessment_credit(paid).claim_id == held.claim_id
    end)
  end

  test "a confirmed second-cycle expiry survives its connected mount without guessing from prior history" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      first = due_attempt!(paid, author, binding, -1500)
      assert {:ok, :expired} = NewYou.Temperament.Attempts.expire(first.id)
      second = due_attempt!(paid, author, binding, -721)
      refute first.id == second.id
      assert %{id: original_credit, claim_id: claim} = assessment_credit(paid)
      assert is_binary(claim)
      copy = NewYouWeb.AssessmentJourneyCopy.fetch("en") |> elem(1)
      conn = get(signed_in(owner, "en"), "/participant/en/assessment")
      assert html_response(conn, 200) =~ copy.expired
      assert {:ok, _, connected} = live(conn)
      assert connected =~ copy.expired
      refute connected =~ second.id
      assert %{id: ^original_credit, claim_id: nil} = assessment_credit(paid)

      fresh = get(signed_in(owner, "en"), "/participant/en/assessment")
      assert html_response(fresh, 200) =~ copy.unavailable
      refute html_response(fresh, 200) =~ copy.expired
    end)
  end

  test "a replacement attempt cannot resolve the previous attempt’s pending read in the same login" do
    fixture(fn paid, author, binding ->
      owner = paid.recipient
      old = start_attempt!(paid, author, binding, "en")
      save_fixture_answer!(paid, old)

      assert {:ok, old_view, html} = live(signed_in(owner, "en"), "/participant/en/assessment")
      assert [old_scope] = notice_scope(html)
      clock = {NewYou.Temperament.Attempts, :clock}
      Process.put(clock, DateTime.add(old.deadline, 1, :minute))

      try do
        assert {:ok, :expired} = NewYou.Temperament.Attempts.expire(old.id)
      after
        Process.delete(clock)
      end

      replacement = start_attempt!(paid, author, binding, "en")
      refute replacement.id == old.id

      for _ <- 1..2 do
        old_view |> element("#assessment-reconnected-check") |> render_click()
        assert_push_event(old_view, "assessment-progress-checked", %{resolved: false})
        refute has_element?(old_view, "#assessment-question")

        assert [^old_scope] =
                 notice_scope(render(old_view))
      end

      assert {:ok, fresh, new_html} = live(signed_in(owner, "en"), "/participant/en/assessment")

      assert [new_scope] =
               notice_scope(new_html)

      refute new_scope == old_scope

      for id <- [old.id, replacement.id], page <- [html, new_html] do
        refute page =~ id
      end

      fresh |> element("#assessment-reconnected-check") |> render_click()
      assert_push_event(fresh, "assessment-progress-checked", %{resolved: true})
      refute render(fresh) =~ "Your progress is saved."
    end)
  end

  for locale <- ["en", "af"] do
    @invalid_locale locale
    test "MG-450-04 AC-050/067 rejected transport input leaves committed progress and claim unchanged (#{locale})" do
      locale = @invalid_locale

      fixture(fn paid, author, binding ->
        owner = paid.recipient
        attempt = start_attempt!(paid, author, binding, locale)
        claim = assessment_credit(paid).claim_id
        copy = NewYouWeb.AssessmentJourneyCopy.fetch(locale) |> elem(1)
        {:ok, view, _} = live(signed_in(owner, locale), "/participant/#{locale}/assessment")

        {:ok, other, _} =
          live(signed_in(new_session(owner), locale), "/participant/#{locale}/assessment")

        foreign = choice(other, 0)

        committed = fn ->
          {:ok, current} = Temperament.participant_assessment(owner.credentials, locale, :screen)
          {current.revision, current.answers, assessment_credit(paid).claim_id}
        end

        rejected = [nil, "", "not-a-token", String.duplicate("x", 2048), foreign]

        for {before, phase} <- [{{0, %{}, claim}, :before_first_save}, {nil, :after_save}] do
          expected =
            if phase == :after_save do
              view |> form("#assessment-question", choice: choice(view, 0)) |> render_submit()
              assert has_element?(view, "#assessment-save-status", copy.saved)
              committed.()
            else
              before
            end

          for token <- rejected do
            html = render_hook(view, "save", if(token, do: %{"choice" => token}, else: %{}))
            assert has_element?(view, "#assessment-answer-error[role=alert]", copy.validation)
            assert has_element?(view, "fieldset[aria-describedby=assessment-answer-error]")
            refute has_element?(view, "#assessment-save-status", copy.saved)
            assert_push_event(view, "assessment-save-response", %{known: true})
            refute html =~ attempt.id
            assert committed.() == expected
          end
        end

        # The first accepted save claims the original right; rejected input claims nothing.
        assert is_nil(claim)
        assert {1, %{"q1" => "o1"}, saved_claim} = committed.()
        assert is_binary(saved_claim)
      end)
    end
  end

  defp notice_scope(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#assessment-connection")
    |> LazyHTML.attribute("data-notice-scope")
  end

  defp due_attempt!(paid, author, binding, hours, locale \\ "en") do
    clock = {NewYou.Temperament.Attempts, :clock}
    Process.put(clock, DateTime.add(DateTime.utc_now(), hours, :hour))

    try do
      attempt = start_attempt!(paid, author, binding, locale)
      save_fixture_answer!(paid, attempt)
      attempt
    after
      Process.delete(clock)
    end
  end

  defp assert_start_denied(paid, locale) do
    owner = paid.recipient
    {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)
    {:ok, home, html} = live(signed_in(owner, locale), "/participant/#{locale}")
    refute has_element?(home, "#assessment-start")
    assert html =~ copy.unavailable

    assert {:error, :unavailable} =
             Temperament.start_participant_assessment(
               owner.credentials,
               locale,
               Ecto.UUID.generate()
             )

    assert is_nil(assessment_credit(paid).claim_id)

    refute Ash.exists?(Ash.Query.filter(Temperament.Attempt, recipient_id == ^owner.account_id),
             authorize?: false
           )
  end

  test "MG450-02 a recent paid delivery prevents another Start" do
    fixture(fn paid, _, _ ->
      owner = paid.recipient

      prior =
        Ash.get!(Temperament.AssessmentDeliveryEvidence, owner.account_id, authorize?: false)

      assert {:ok, _} =
               NewYou.Commerce.OfferFixtures.set_delivery(owner, :successful, %{
                 prior_evidence_id: prior.evidence_id,
                 successful_at: DateTime.add(DateTime.utc_now(), -1, :day)
               })

      assert_start_denied(paid, "en")
    end)
  end

  defp start_attempt!(paid, author, binding, locale) do
    assert {:ok, attempt} =
             Temperament.start_attempt(paid.recipient.credentials, %{
               purchase_id: paid.accepted.purchase_id,
               author_id: author,
               operation_id: Ecto.UUID.generate(),
               locale: locale,
               binding: binding
             })

    attempt
  end

  defp save_fixture_answer!(paid, attempt) do
    assert {:ok, %{revision: 1}} =
             Temperament.save_progress(paid.recipient.credentials, attempt.id, %{
               binding: attempt.binding,
               locale: attempt.locale,
               revision: 0,
               change: %{"q1" => "o1"}
             })
  end

  defp assessment_credit(paid) do
    purchase = paid.accepted.purchase_id

    NewYou.Entitlements.PlanRight
    |> Ash.Query.filter(purchase_id == ^purchase and component == :assessment)
    |> Ash.read_one!(authorize?: false)
  end

  @doc false
  def collect_save_diagnostics(
        event,
        _,
        %{event: "save", params: params, socket: socket},
        {target, credentials}
      ) do
    choice = params["choice"]
    fingerprint = if choice, do: :crypto.hash(:sha256, choice)
    opaque? = is_nil(choice) or byte_size(choice) > 32
    fields = inspect({params, socket.assigns}, limit: :infinity, printable_limit: :infinity)

    redacted? =
      opaque? and not Map.has_key?(socket.assigns, :answers) and
        not String.contains?(fields, [~s("q1" => "o1"), credentials.token, credentials.session_id])

    send(target, {:assessment_save_diagnostic, List.last(event), fingerprint, redacted?})
  end

  def collect_save_diagnostics(_, _, _, _), do: :ok

  test "returning to a partially saved assessment starts at the first unanswered question" do
    subject = package()

    subject =
      Enum.reduce(~w(questions en af), subject, fn key, acc ->
        put_in(acc, [key, "q2"], subject[key]["q1"])
      end)
      |> Map.put("scored", ["q1", "q2"])

    fixture(
      fn paid, _, _ ->
        participant = paid.recipient
        {:ok, home, _} = live(signed_in(participant, "en"), "/participant/en")
        assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()
        {:ok, page, _} = live(signed_in(participant, "en"), "/participant/en/assessment")
        page |> form("#assessment-question", choice: choice(page, 0)) |> render_submit()
        assert has_element?(page, "#assessment-save-status", "Your progress is saved.")

        {:ok, resume, _} =
          live(signed_in(new_session(participant), "en"), "/participant/en/assessment")

        assert has_element?(resume, "#assessment-question-heading", "Question 2 of 2")
      end,
      subject
    )
  end

  for locale <- ~w(en af) do
    @version_locale locale
    test "AC006 a fictional 25-question draft survives a 37-question successor (#{locale})" do
      locale = @version_locale
      {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)
      old_subject = variable_question_bank(1, 25)
      new_subject = variable_question_bank(2, 37)
      path = "/participant/#{locale}"

      with_publication(old_subject, fn f, old_binding ->
        {old_paid, original, original_credit} =
          PaidFixtureBundle.with_paid_bundle(fn paid ->
            allow_attempts(paid)
            owner = paid.recipient
            page = start_variable_journey(owner, locale)
            assert_variable_question(page, locale, 1, 25, old_subject)
            page |> form("#assessment-question", choice: choice(page, 1)) |> render_submit()
            assert has_element?(page, "#assessment-save-status", copy.saved)

            assert {:ok,
                    %{binding: ^old_binding, revision: 1, answers: %{"q1" => "o2"}} = original} =
                     Temperament.participant_assessment(owner.credentials, locale, :screen)

            assert original.answers == %{"q1" => "o2"}
            assert Enum.map(original.questions, & &1.id) == old_subject["scored"]
            credit = assessment_credit(paid)
            assert credit.state == :held_unconsumed and is_binary(credit.claim_id)

            assert {:error, {:redirect, %{to: ^path}}} =
                     page |> element(~s(button[phx-click="home"])) |> render_click()

            {paid, original, credit}
          end)

        assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, old_binding)
        next_binding = approved(f, new_subject)
        refute next_binding.digest == old_binding.digest

        PaidFixtureBundle.with_paid_bundle(fn paid ->
          allow_attempts(paid)
          refute paid.recipient.account_id == old_paid.recipient.account_id
          refute paid.accepted.purchase_id == old_paid.accepted.purchase_id
          assert_start_denied(paid, locale)

          assert {:ok, ^next_binding} = Temperament.publish_candidate(f.publisher, next_binding)

          assert {:error, :unavailable} =
                   Temperament.start_attempt(paid.recipient.credentials, %{
                     purchase_id: paid.accepted.purchase_id,
                     author_id: f.author.id,
                     operation_id: Ecto.UUID.generate(),
                     locale: locale,
                     binding: old_binding
                   })

          assert {[], %{claim_id: nil}} = assessment_snapshot(paid)
          new_page = start_variable_journey(paid.recipient, locale)
          assert_variable_question(new_page, locale, 1, 37, new_subject)

          assert {:ok, %{binding: ^next_binding, revision: 0, answers: %{}} = new_screen} =
                   Temperament.participant_assessment(paid.recipient.credentials, locale, :screen)

          assert new_screen.answers == %{}
          assert length(new_screen.questions) == 37
          assert Enum.map(new_screen.questions, & &1.id) == new_subject["scored"]
          assert hd(new_screen.questions).id == "q26"
          refute new_screen.id == original.id

          fresh = new_session(old_paid.recipient)
          {:ok, home, _} = live(signed_in(fresh, locale), path)
          assert has_element?(home, "#assessment-continue")
          refute has_element?(home, "#assessment-start")

          {:ok, resumed, _} = live(signed_in(fresh, locale), path <> "/assessment")
          assert_variable_question(resumed, locale, 2, 25, old_subject)

          assert has_element?(
                   resumed,
                   "#assessment-deadline[datetime='#{DateTime.to_iso8601(original.deadline)}']"
                 )

          resumed |> element(~s(button[phx-click="back"])) |> render_click()
          assert_variable_question(resumed, locale, 1, 25, old_subject)
          assert has_element?(resumed, "#assessment-question label:nth-of-type(2) input:checked")

          assert {:ok, ^original} =
                   Temperament.participant_assessment(fresh.credentials, locale, :screen)

          assert %{right_id: right, claim_id: claim} =
                   Ash.get!(Temperament.Attempt, original.id, authorize?: false)

          assert {right, claim} == {original_credit.id, original_credit.claim_id}
          assert assessment_credit(old_paid) == original_credit
        end)
      end)
    end
  end

  for locale <- ~w(en af) do
    @checkout_locale locale
    test "WELL-599 same verified purchaser continues from checkout into assessment (#{locale})" do
      locale = @checkout_locale
      {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)
      subject = variable_question_bank(1, 25)
      path = "/participant/#{locale}"
      previous_entry = Application.fetch_env(:new_you, :fp001_development_entry)
      previous_listener = Application.fetch_env(:new_you, :s2_checkout_fixture_listener)

      with_publication(subject, fn _, binding ->
        Application.put_env(:new_you, :fp001_development_entry, true)

        PaidFixtureBundle.with_checkout_bundle(locale, fn paid ->
          owner = paid.recipient
          owner_id = owner.account_id
          purchase_id = paid.accepted.purchase_id
          assert paid.payer == owner
          assert paid.locale == locale

          purchase = Ash.get!(NewYou.Commerce.Purchase, purchase_id, authorize?: false)
          assert purchase.payer_id == owner_id and purchase.recipient_id == owner_id
          assert purchase.attempt_id == paid.accepted.attempt_id

          baseline = checkout_assessment_effects(purchase_id)
          assert [purchase_id] == checkout_assessment_purchase_ids(owner_id)
          assert [payment] = baseline.payments
          assert payment.id == paid.payment.id
          assert [] = baseline.refunds
          assert [consequence] = baseline.consequences
          assert consequence.id == paid.consequence
          assert consequence.payment_id == payment.id
          assert %DateTime{} = consequence.fulfilled_at
          assert [:assessment, :plan] == Enum.sort(Enum.map(baseline.rights, & &1.component))

          assert Enum.all?(baseline.rights, fn right ->
                   right.recipient_id == owner_id and right.payment_id == payment.id and
                     right.state == :held_unconsumed and is_nil(right.claim_id)
                 end)

          credit = assessment_credit(paid)

          admission =
            Ash.get!(NewYou.Commerce.AssessmentAdmission, purchase_id, authorize?: false)

          assert admission.state == :reconciled
          assert admission.recipient_id == owner_id and admission.resolution_id == credit.id

          assert_start_denied(paid, locale)
          assert_unavailable(owner, locale, [purchase_id])
          foreign = verified_party()
          refute foreign.account_id == owner_id
          assert_unavailable(foreign, locale, [purchase_id, owner_id])

          assert {:error, :unavailable} =
                   Temperament.start_participant_assessment(
                     foreign.credentials,
                     locale,
                     Ecto.UUID.generate()
                   )

          assert [] = DeclarationFixtures.rows(Temperament.Attempt, foreign)
          assert checkout_assessment_effects(purchase_id) == baseline

          allow_attempts(paid)
          page = start_variable_journey(owner, locale)
          assert_variable_question(page, locale, 1, 25, subject)

          assert {:ok, %{binding: ^binding, revision: 0, answers: %{}} = started} =
                   Temperament.participant_assessment(owner.credentials, locale, :screen)

          assert [initial] = DeclarationFixtures.rows(Temperament.Attempt, owner)
          assert initial.id == started.id and initial.revision == 0
          assert initial.purchase_id == purchase_id and initial.right_id == credit.id
          assert initial.answers == %{} and is_nil(initial.claim_id)
          assert assessment_credit(paid) == credit

          page |> form("#assessment-question", choice: choice(page, 1)) |> render_submit()
          assert has_element?(page, "#assessment-save-status", copy.saved)

          assert {:ok, %{binding: ^binding, revision: 1, answers: %{"q1" => "o2"}} = saved} =
                   Temperament.participant_assessment(owner.credentials, locale, :screen)

          assert saved.id == started.id and saved.deadline == started.deadline
          assert saved.answers == %{"q1" => "o2"}
          assert [row] = DeclarationFixtures.rows(Temperament.Attempt, owner)
          assert row.id == saved.id and row.recipient_id == owner_id
          assert row.purchase_id == purchase_id and row.right_id == credit.id
          assert row.candidate_id == binding.id and row.locale == locale
          assert row.state == :active and not row.recovery_required
          assert is_binary(row.claim_id)
          assert row.answers == saved.answers and row.revision == 1
          assert row.deadline == saved.deadline
          claimed = %{credit | claim_id: row.claim_id}
          assert assessment_credit(paid) == claimed

          assert {:error, {:redirect, %{to: ^path}}} =
                   page |> element(~s(button[phx-click="home"])) |> render_click()

          markers = private_markers(paid, row)
          assert_unavailable(foreign, locale, markers)
          assert [] = DeclarationFixtures.rows(Temperament.Attempt, foreign)

          fresh = new_session(owner)
          {:ok, home, _} = live(signed_in(fresh, locale), path)
          assert has_element?(home, "#assessment-continue")
          refute has_element?(home, "#assessment-start")
          {:ok, resumed, _} = live(signed_in(fresh, locale), path <> "/assessment")
          assert_variable_question(resumed, locale, 2, 25, subject)

          assert has_element?(
                   resumed,
                   "#assessment-deadline[datetime='#{DateTime.to_iso8601(saved.deadline)}']"
                 )

          resumed |> element(~s(button[phx-click="back"])) |> render_click()
          assert_variable_question(resumed, locale, 1, 25, subject)
          assert has_element?(resumed, "#assessment-question label:nth-of-type(2) input:checked")
          refute has_element?(resumed, ~s([phx-click="submit"], [phx-submit="submit"]))
          assert get(signed_in(fresh, locale), path <> "/assessment/submit").status == 404

          assert {:ok, ^saved} =
                   Temperament.participant_assessment(fresh.credentials, locale, :screen)

          assert [^row] = DeclarationFixtures.rows(Temperament.Attempt, owner)
          assert Ash.get!(NewYou.Commerce.Purchase, purchase_id, authorize?: false) == purchase

          assert Ash.get!(NewYou.Commerce.AssessmentAdmission, purchase_id, authorize?: false) ==
                   admission

          expected_rights =
            Enum.map(baseline.rights, fn right ->
              if right.id == credit.id, do: claimed, else: right
            end)

          assert checkout_assessment_effects(purchase_id) == %{baseline | rights: expected_rights}
          assert [purchase_id] == checkout_assessment_purchase_ids(owner_id)
          assert [] == checkout_assessment_purchase_ids(foreign.account_id)
        end)
      end)

      assert Application.fetch_env(:new_you, :fp001_development_entry) == previous_entry
      assert Application.fetch_env(:new_you, :s2_checkout_fixture_listener) == previous_listener
    end
  end

  defp checkout_assessment_purchase_ids(owner_id) do
    NewYou.Commerce.Purchase
    |> Ash.Query.filter(payer_id == ^owner_id or recipient_id == ^owner_id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  for locale <- ~w(en af) do
    test "WELL-622 actual checkout neutral deliberate final review and committed pending reconnect (#{locale})" do
      locale = unquote(locale)
      previous = Application.fetch_env(:new_you, :fp001_development_entry)
      Application.put_env(:new_you, :fp001_development_entry, true)

      try do
        with_publication(package(), fn f, binding ->
          PaidFixtureBundle.with_checkout_bundle(locale, fn paid ->
            owner = paid.recipient
            assert owner == paid.payer
            allow_attempts(paid)
            page = start_variable_journey(owner, locale)
            refute has_element?(page, "#assessment-review-final")
            render_click(page, "review_final", %{})
            refute has_element?(page, "#assessment-final-submit")
            assert is_nil(final_cutoff(paid))
            page |> form("#assessment-question", choice: choice(page, 0)) |> render_submit()
            assert has_element?(page, "#assessment-review-final")

            assert {:ok, first} =
                     Temperament.participant_assessment(owner.credentials, locale, :screen)

            assert first.revision == 1
            page |> element("#assessment-review-final") |> render_click()
            assert has_element?(page, "#assessment-final-submit")
            old = final_token(page)

            assert {:ok, id, old_request} =
                     NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                       owner.credentials,
                       locale,
                       old
                     )

            assert id == first.id and old_request.revision == first.revision and
                     old_request.binding == binding

            refute render(page) =~ first.id
            other_session = new_session(owner)

            assert :error =
                     NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                       other_session.credentials,
                       locale,
                       old
                     )

            assert :error =
                     NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                       owner.credentials,
                       if(locale == "en", do: "af", else: "en"),
                       old
                     )

            {:ok, editor, _} =
              live(signed_in(other_session, locale), "/participant/#{locale}/assessment")

            editor |> form("#assessment-question", choice: choice(editor, 1)) |> render_submit()
            render_submit(page, "confirm_final", %{"intent" => old})
            assert has_element?(page, "#assessment-review-final") and is_nil(final_cutoff(paid))
            page |> element("#assessment-review-final") |> render_click()
            fresh = final_token(page)
            refute fresh == old

            assert {:ok, ^id, request} =
                     NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                       owner.credentials,
                       locale,
                       fresh
                     )

            assert request.revision == 2
            revoked = new_session(owner)

            {:ok, stale_socket, _} =
              live(signed_in(revoked, locale), "/participant/#{locale}/assessment")

            stale_socket |> element("#assessment-review-final") |> render_click()
            revoked_intent = final_token(stale_socket)
            assert :ok = NewYou.Identity.PasswordSession.logout(revoked.credentials)
            render_submit(stale_socket, "confirm_final", %{"intent" => revoked_intent})
            refute has_element?(stale_socket, "#assessment-final-submit")
            refute has_element?(stale_socket, "#assessment-accepted-pending")
            assert is_nil(final_cutoff(paid))
            held = assessment_credit(paid)
            before = checkout_assessment_effects(paid.accepted.purchase_id)

            assert {:error, _} =
                     Ash.transact(Temperament.Attempt, fn ->
                       assert {:ok, %{state: :accepted_pending}} =
                                Temperament.submit_attempt(owner.credentials, id, request)

                       assert {:error, :unavailable} =
                                Temperament.participant_pending(owner.credentials, locale, :home)

                       Ash.DataLayer.rollback(Temperament.Attempt, :uncommitted_final)
                     end)

            assert is_nil(final_cutoff(paid))
            render_submit(page, "confirm_final", %{"intent" => "invalid"})
            assert is_nil(final_cutoff(paid))
            page |> element("#assessment-review-final") |> render_click()
            exact = final_token(page)

            Temperament.AssessmentBrowserProof.with_rejected_final(held, fn ->
              page |> form("#assessment-final-submit", intent: exact) |> render_submit()
            end)

            assert has_element?(page, "#assessment-final-check")

            assert has_element?(
                     page,
                     "#assessment-save-status[data-save-status=submit_uncertain]"
                   )

            refute has_element?(page, "#assessment-final-submit")
            refute has_element?(page, "button[phx-click=review_back]")
            assert is_nil(final_cutoff(paid))
            render_submit(page, "confirm_final", %{"intent" => exact})
            assert is_nil(final_cutoff(paid))
            page |> element("#assessment-final-check") |> render_click()
            assert final_token(page) == exact
            page |> form("#assessment-final-submit", intent: exact) |> render_submit()
            assert has_element?(page, "#assessment-accepted-pending")
            refute has_element?(page, "#assessment-question")
            refute has_element?(page, "#assessment-final-submit")
            assert [accepted] = DeclarationFixtures.rows(Temperament.Attempt, owner)
            assert accepted.id == id and accepted.frozen_revision == 2 and accepted.revision == 2

            assert accepted.claim_id == held.claim_id and
                     final_cutoff(paid) == accepted.accepted_at

            assert checkout_assessment_effects(paid.accepted.purchase_id) == before

            assert [] =
                     Temperament.AssessmentResult
                     |> Ash.Query.filter(attempt_id == ^id)
                     |> Ash.read!(authorize?: false)

            render_submit(page, "confirm_final", %{"intent" => exact})
            assert [^accepted] = DeclarationFixtures.rows(Temperament.Attempt, owner)

            assert {:ok, home, _} =
                     live(signed_in(other_session, locale), "/participant/#{locale}")

            assert has_element?(home, "#assessment-accepted-pending")
            refute has_element?(home, "#assessment-continue")

            assert {:ok, reconnect, html} =
                     live(signed_in(other_session, locale), "/participant/#{locale}/assessment")

            assert has_element?(reconnect, "#assessment-accepted-pending")
            refute html =~ id or html =~ held.claim_id
            assert_unavailable(verified_party(), locale, [id])
            assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)

            assert {:error, :unavailable} =
                     Temperament.participant_pending(owner.credentials, locale, :home)

            assert {:ok, denied, _} =
                     live(signed_in(other_session, locale), "/participant/#{locale}")

            refute has_element?(denied, "#assessment-accepted-pending")
            assert final_cutoff(paid) == accepted.accepted_at
          end)
        end)
      after
        case previous do
          {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
          :error -> Application.delete_env(:new_you, :fp001_development_entry)
        end
      end
    end
  end

  defp final_token(page) do
    [_, token] = Regex.run(~r/name="intent" value="([^"]+)"/, render(page))
    token
  end

  defp final_cutoff(paid),
    do:
      Ash.get!(NewYou.Commerce.AssessmentAdmission, paid.accepted.purchase_id, authorize?: false).ordinary_refund_cutoff_at

  defp checkout_assessment_effects(purchase_id) do
    for {key, resource} <- [
          payments: NewYou.Commerce.VerifiedPayment,
          refunds: NewYou.Commerce.FixtureRefund,
          rights: NewYou.Entitlements.PlanRight,
          consequences: NewYou.Commerce.PaymentConsequence
        ],
        into: %{} do
      rows =
        resource
        |> Ash.Query.filter(purchase_id == ^purchase_id)
        |> Ash.read!(authorize?: false)
        |> Enum.sort_by(& &1.id)

      {key, rows}
    end
  end

  defp variable_question_bank(version, count) do
    seed = package(version)
    ids = Enum.map(1..count, &"q#{&1}")
    order = if version == 1, do: ids, else: Enum.drop(ids, 25) ++ Enum.take(ids, 25)

    # Actual TEST publication deliberately accepts only the existing closed
    # neutral vocabulary. Distinguish versions by the trusted pin, IDs and order.
    Enum.reduce(~w(questions en af), %{seed | "scored" => order}, fn key, acc ->
      Map.put(acc, key, Map.new(ids, &{&1, seed[key]["q1"]}))
    end)
  end

  defp start_variable_journey(owner, locale) do
    path = "/participant/#{locale}"
    {:ok, home, _} = live(signed_in(owner, locale), path)
    assert has_element?(home, "#assessment-start")
    assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()
    {:ok, page, _} = live(signed_in(owner, locale), path <> "/assessment")
    page
  end

  defp assert_variable_question(page, locale, n, count, subject) do
    heading = if locale == "en", do: "Question #{n} of #{count}", else: "Vraag #{n} van #{count}"
    qid = Enum.at(subject["scored"], n - 1)
    question = subject[locale][qid]
    other = if locale == "en", do: "af", else: "en"
    assert has_element?(page, "#assessment-question-heading", heading)
    assert has_element?(page, "#assessment-question legend", question["text"])
    refute has_element?(page, "#assessment-question legend", subject[other][qid]["text"])
    assert length(Regex.scan(~r/name="choice" value=/, render(page))) == 4

    for {oid, option} <- question["options"] do
      assert has_element?(page, "#assessment-question label", option["text"])

      refute has_element?(
               page,
               "#assessment-question label",
               subject[other][qid]["options"][oid]["text"]
             )
    end
  end

  test "a signed-out browser does not retain protected questions through page controls" do
    fixture(fn paid, _, _ ->
      participant = paid.recipient
      {:ok, home, _} = live(signed_in(participant, "en"), "/participant/en")
      assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()

      first_session = new_session(participant)
      {:ok, first, _} = live(signed_in(first_session, "en"), "/participant/en/assessment")
      first |> form("#assessment-question", choice: choice(first, 0)) |> render_change()
      assert :ok = NewYou.Identity.PasswordSession.logout(first_session.credentials)
      first |> element(~s(button[phx-click="home"])) |> render_click()
      refute has_element?(first, "#assessment-question")

      second_session = new_session(participant)
      {:ok, second, _} = live(signed_in(second_session, "en"), "/participant/en/assessment")
      second |> form("#assessment-question", choice: choice(second, 0)) |> render_change()
      second |> element(~s(button[phx-click="home"])) |> render_click()
      assert :ok = NewYou.Identity.PasswordSession.logout(second_session.credentials)
      second |> element(~s(button[phx-click="edit"])) |> render_click()
      refute has_element?(second, "#assessment-question")
    end)
  end

  defp await_browser_block(_, 0), do: flunk("expected PostgreSQL browser contention")

  defp await_browser_block(backend, remaining) do
    unless P805.scalar(
             "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1::integer = ANY(pg_blocking_pids(pid)))",
             [backend]
           ) do
      Process.sleep(10)
      await_browser_block(backend, remaining - 1)
    end
  end

  defp choice(view, index) do
    matches = Regex.scan(~r/name="choice" value="([^"]+)"/, render(view))
    [_, token] = Enum.fetch!(matches, index)
    token
  end

  defp new_session(participant) do
    account = Ash.get!(NewYou.Identity.Account, participant.account_id, authorize?: false)
    assert {:ok, credentials} = NewYou.Identity.PasswordSession.issue_current(account)
    assert credentials.session_id != participant.credentials.session_id
    %{participant | credentials: credentials}
  end

  defp signed_in(p, locale) do
    Plug.Test.init_test_session(build_conn(), %{
      identity_session_id: p.credentials.session_id,
      identity_token: p.credentials.token,
      identity_locale: locale
    })
  end

  defp fixture(fun), do: fixture(fun, package())

  defp fixture(fun, subject) do
    before_permission(subject, fn paid, author, binding ->
      allow_attempts(paid)
      fun.(paid, author, binding)
    end)
  end

  defp before_permission(subject, fun) do
    with_publication(subject, fn f, binding ->
      PaidFixtureBundle.with_paid_bundle(&fun.(&1, f.author.id, binding))
    end)
  end

  defp with_publication(subject, fun) do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      binding = approved(f, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)

      with_publisher_selection(f.author.id, fn ->
        fun.(f, binding)
      end)
    end)
  end

  defp allow_attempts(paid) do
    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: paid.recipient.account_id})
             )
  end

  defp with_publisher_selection(author, fun) do
    key = :synthetic_participant_assessment_publisher
    previous = Application.fetch_env(:new_you, key)
    Application.put_env(:new_you, key, author)

    try do
      fun.()
    after
      case previous do
        {:ok, value} -> Application.put_env(:new_you, key, value)
        :error -> Application.delete_env(:new_you, key)
      end
    end
  end
end
