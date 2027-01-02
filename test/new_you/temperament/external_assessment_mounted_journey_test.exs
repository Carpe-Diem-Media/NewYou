defmodule NewYou.Temperament.ExternalAssessmentMountedJourneyTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  @endpoint NewYouWeb.Endpoint
  alias NewYou.{Commerce, Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYou.Temperament.Attempt
  alias NewYou.Content.AssessmentInterpretations

  import NewYou.ExternalInterpretationFixtures

  import NewYou.Proof.DeclarationFixtures,
    only: [rows: 2, contend: 2, contend: 3, contend_at_commit: 2, contend_at_commit: 3]

  import NewYou.Commerce.OfferFixtures, only: [proof: 1, verified_party: 0]
  import NewYou.ExternalParticipantProofFixtures

  require Ash.Query

  @source :external_assessment_source_receipts
  @registry :external_assessment_participant_receipts
  @denied {:error, :unavailable}

  setup do
    keys = [
      @source,
      @registry,
      :fp001_development_entry,
      :synthetic_participant_assessment_publisher
    ]

    previous = Enum.map(keys, &{&1, Application.fetch_env(:new_you, &1)})
    Enum.each([@source, @registry], &Application.delete_env(:new_you, &1))
    Application.put_env(:new_you, :fp001_development_entry, true)

    on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end)

    :ok
  end

  for {locale, count, distribution} <- [{"en", 25, [10, 10, 4, 1]}, {"af", 37, [12, 12, 8, 5]}] do
    @journey_locale locale
    @journey_count count
    @journey_distribution distribution

    @tag timeout: 240_000
    test "WELL-627 external exact #{@journey_count}-question #{@journey_locale} owner-backed deliberate browser review and committed report" do
      locale = @journey_locale
      count = @journey_count
      distribution = @journey_distribution

      fixture(locale, count, fn f, paid, _, binding, entry, original_right ->
        p = paid.recipient
        register_recipient(p, entry)

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: p.account_id})
                 )

        path = "/participant-external/#{locale}"
        {:ok, home, _} = live(journey_conn(p, locale), path)
        assert has_element?(home, "#assessment-start")

        assert has_element?(
                 home,
                 ~s(main[phx-hook="NewYouWeb.AssessmentJourneyLive.ExternalAssessmentGuard"])
               )

        assert {:error, {:redirect, _}} = home |> element("#assessment-start") |> render_click()
        {:ok, page, _} = live(journey_conn(p, locale), path <> "/assessment")
        [attempt] = rows(Attempt, p)
        assert attempt.right_id == original_right.id and attempt.locale == locale

        choices =
          distribution
          |> Enum.with_index()
          |> Enum.flat_map(fn {n, i} -> List.duplicate(i, n) end)

        Enum.with_index(choices, 1)
        |> Enum.each(fn {choice, index} ->
          assert has_element?(page, "#assessment-question-heading")
          token = journey_choice(page, choice)
          page |> form("#assessment-question", choice: token) |> render_submit()
          if index < count, do: page |> element("button[phx-click=next]") |> render_click()
        end)

        assert [%{revision: ^count, accepted_at: nil}] = rows(Attempt, p)
        assert has_element?(page, "#assessment-review-final")
        page |> element("#assessment-review-final") |> render_click()
        assert has_element?(page, "#assessment-final-submit")

        [intent] =
          render(page)
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#assessment-final-submit input[name=intent]")
          |> LazyHTML.attribute("value")

        assert :error =
                 NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                   p.credentials,
                   locale,
                   intent
                 )

        assert {:ok, _, _} =
                 NewYouWeb.AssessmentJourneyTransport.read_final_intent(
                   p.credentials,
                   locale,
                   intent,
                   :external
                 )

        assert @denied = Temperament.participant_review(p.credentials, locale, attempt.id, count)
        assert is_nil(cutoff(paid))
        # Multiple malformed/oversized/foreign-scope events cannot freeze or
        # create a cutoff. Each new review refreshes the exact current intent.
        for forged <- [
              "wrong",
              String.duplicate("x", 4097),
              NewYouWeb.AssessmentJourneyTransport.choice({:other, 1}, "o1")
            ] do
          render_submit(page, "confirm_final", %{"intent" => forged})
          assert is_nil(cutoff(paid))
          assert reload(original_right).state == :held_unconsumed
          assert is_nil(result(attempt))
          page |> element("#assessment-review-final") |> render_click()
        end

        page |> form("#assessment-final-submit") |> render_submit()
        assert has_element?(page, "#assessment-accepted-pending")
        assert cutoff(paid)
        assert reload(original_right).state == :held_unconsumed
        assert is_nil(result(attempt)) and delivery_history(p.account_id) == []
        {:ok, recovered, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(recovered, "#assessment-accepted-pending")
        refute has_element?(recovered, "#assessment-final-submit")
        {:ok, neutral, _} = live(journey_conn(p, locale), "/participant/#{locale}/assessment")
        refute has_element?(neutral, "#assessment-accepted-pending")

        refute has_element?(
                 neutral,
                 ~s(main[phx-hook="NewYouWeb.AssessmentJourneyLive.ExternalAssessmentGuard"])
               )

        refute has_element?(neutral, "#assessment-committed-report")

        # Only the separately authorized owners may generate and commit delivery.
        assert {:ok, _} = Temperament.recover_external_submission(p.credentials, attempt.id)
        raw = result(attempt)
        {item, reviews} = external_interpretation_review(f, binding)
        approve_external_interpretation(f, item, reviews)
        assert {:ok, _} = Temperament.recover_external_report(p.credentials, attempt.id)
        report = stored_external_report(raw.id)
        recovered |> element("#assessment-pending-check") |> render_click()
        assert has_element?(recovered, "#assessment-accepted-pending")
        assert reload(original_right).state == :held_unconsumed
        assert delivery_history(p.account_id) == []
        held = reload(original_right)
        operation = uuid()

        authority =
          proof(external_delivery_fields(p, attempt, binding, raw, report, held, operation))

        assert {:ok, receipt} =
                 Temperament.deliver_external_report(
                   p.credentials,
                   attempt.id,
                   operation,
                   authority
                 )

        consumed = reload(original_right)
        assert consumed.consumed_delivery_id == receipt.delivery_ref
        recovered |> element("#assessment-pending-check") |> render_click()
        assert has_element?(recovered, "#assessment-committed-report")
        html = render(recovered)

        assert Enum.count(LazyHTML.query(LazyHTML.from_fragment(html), "[data-report-section]")) ==
                 12

        assert Enum.count(
                 LazyHTML.query(
                   LazyHTML.from_fragment(html),
                   "[data-report-section=exact_score_breakdown] dd"
                 )
               ) == 4

        Enum.each(distribution, &assert(html =~ "#{&1} / #{count}"))

        assert has_element?(
                 recovered,
                 "[data-report-section=primary_temperament] p",
                 NewYouWeb.AssessmentReportPreview.wording(locale, :ambiguous)
               )

        refute html =~ attempt.id
        refute html =~ report.id
        refute html =~ receipt.delivery_ref
        assert has_element?(recovered, "[data-report-test-structural-labels]", "TEST")

        expected_labels =
          if locale == "af",
            do: ~w(W X Y Z) |> Enum.map(&("TEST-groep " <> &1)),
            else: ~w(W X Y Z) |> Enum.map(&("TEST group " <> &1))

        Enum.each(expected_labels, fn label ->
          assert has_element?(recovered, "[data-report-section=exact_score_breakdown] dt", label)
        end)

        assert reload(original_right) == consumed
        assert [%{id: history}] = delivery_history(p.account_id)
        assert history == receipt.delivery_ref

        {:ok, other, _} = live(journey_conn(verified_party(), locale), path <> "/assessment")
        refute has_element?(other, "#assessment-committed-report")

        {:ok, wrong_language, _} =
          live(
            journey_conn(p, opposite(locale)),
            "/participant-external/#{opposite(locale)}/assessment"
          )

        refute has_element?(wrong_language, "#assessment-committed-report")
        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, revoked_credentials} = Identity.PasswordSession.issue_current(account)
        revoked = %{p | credentials: revoked_credentials}
        {:ok, revoked_page, _} = live(journey_conn(revoked, locale), path <> "/assessment")
        assert has_element?(revoked_page, "#assessment-committed-report")
        assert :ok = Identity.PasswordSession.logout(revoked_credentials)
        render_click(revoked_page, "check", %{})
        refute has_element?(revoked_page, "#assessment-committed-report")

        registered_source = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        render_click(recovered, "check", %{})
        refute has_element?(recovered, "#assessment-committed-report")
        Application.put_env(:new_you, @source, registered_source)
        {:ok, recovered, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(recovered, "#assessment-committed-report")
        Application.delete_env(:new_you, @registry)
        render_click(recovered, "check", %{})
        refute has_element?(recovered, "#assessment-committed-report")
        register_recipient(p, entry)
        {:ok, current, _} = live(journey_conn(p, locale), path <> "/assessment")
        assert has_element?(current, "#assessment-committed-report")

        assert {:ok, :withdrawn} =
                 AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

        render_click(current, "check", %{})
        refute has_element?(current, "#assessment-committed-report")

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                 )

        assert [] == rows(Attempt, p)
        assert is_nil(result(attempt)) and is_nil(stored_external_report(raw.id))
        assert reload(original_right) == consumed
        assert [%{id: ^history}] = delivery_history(p.account_id)
      end)
    end
  end

  test "WELL-627 fixed external transport rejects malformed path/query/body, payer and scope-token replay" do
    expiry_distinct_payer_fixture(fn _, paid, _, binding, entry, _ ->
      p = paid.recipient
      register_recipient(p, entry)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      path = "/participant-external/en"
      assert 404 == get(journey_conn(p, "en"), path <> "?source=external").status
      assert 404 == get(journey_conn(p, "en"), path <> "/bad").status
      assert 404 == post(journey_conn(p, "en"), path, %{"candidate" => binding.id}).status
      {:ok, outsider, _} = live(journey_conn(paid.payer, "en"), path)
      refute has_element?(outsider, "#assessment-start")
      assert [] == rows(Attempt, p)
      alias NewYouWeb.AssessmentJourneyTransport, as: Transport
      token = Transport.choice({:fictional, 1}, "o1", :external)
      assert :error == Transport.read_choice({:fictional, 1}, token)
      assert {:ok, "o1"} == Transport.read_choice({:fictional, 1}, token, :external)

      assert :error ==
               Transport.read_choice({:fictional, 1}, String.duplicate("x", 1025), :external)
    end)
  end

  defp accepted_attention_attempt(p, binding, entry, locale) do
    grant_external(p, entry)
    assert {:ok, attempt} = Temperament.start_external_attempt(p.credentials, locale, uuid())
    assert {:ok, %{revision: 1}} = save_external(p, attempt, 0, "o1")

    assert {:ok, %{state: :accepted_pending}} =
             Temperament.submit_external_attempt(p.credentials, attempt.id, %{
               binding: binding,
               locale: locale,
               revision: 1,
               operation_id: uuid()
             })

    attempt
  end

  defp assert_attention_pending(view, locale) do
    assert has_element?(
             view,
             "#assessment-accepted-pending",
             NewYouWeb.AssessmentReportPreview.wording(locale, :pending)
           )

    refute has_element?(view, "#assessment-report-unavailable")

    refute has_element?(
             view,
             "#assessment-final-submit,#assessment-committed-report,#assessment-question"
           )
  end

  defp assert_report_attention(view, locale) do
    assert has_element?(
             view,
             "#assessment-report-unavailable",
             NewYouWeb.AssessmentReportPreview.wording(locale, :unavailable)
           )

    assert has_element?(view, "#assessment-report-unavailable-check")

    refute has_element?(
             view,
             "#assessment-accepted-pending,#assessment-final-submit,#assessment-committed-report,#assessment-question,#assessment-start,#assessment-continue"
           )
  end

  defp assert_attention_denied(view) do
    refute has_element?(
             view,
             "#assessment-report-unavailable,#assessment-accepted-pending,#assessment-final-submit,#assessment-committed-report,#assessment-question"
           )
  end

  defp attention_facts(p, right, attempt, raw, paid) do
    %{
      attempt: Ash.get!(Attempt, attempt.id, authorize?: false),
      result: result(attempt),
      report: stored_external_report(raw.id),
      right: reload(right),
      cutoff: cutoff(paid),
      history: delivery_history(p.account_id)
    }
  end

  defp attention_distinct_fixture(locale, run) do
    w625_source_fixture(locale, 1, run, fn next ->
      PaidFixtureBundle.with_paid_bundle(fn paid ->
        refute paid.recipient.account_id == paid.payer.account_id
        next.(paid)
      end)
    end)
  end

  for {locale, suppression} <- [{"en", :purpose}, {"af", :deletion}] do
    @attention_locale locale
    @attention_suppression suppression
    test "WELL-632 mounted #{@attention_locale} accepted pending changes only after exact Content withdrawal and currently denied scope" do
      locale = @attention_locale

      attention_distinct_fixture(locale, fn f, paid, _, binding, entry, right ->
        p = paid.recipient
        attempt = accepted_attention_attempt(p, binding, entry, locale)
        id = attempt.id
        path = "/participant-external/#{locale}/assessment"

        read = fn ->
          Temperament.external_participant_pending(p.credentials, locale, {:screen, id})
        end

        assert {:ok, %{state: :accepted_pending, id: ^id}} = read.()
        assert is_nil(result(attempt))
        {:ok, page, _} = live(journey_conn(p, locale), path)
        assert_attention_pending(page, locale)
        page |> element("#assessment-pending-check") |> render_click()
        assert is_nil(result(attempt)) and [] == delivery_history(p.account_id)

        assert {:ok, %{state: :result_prepared}} =
                 Temperament.recover_external_submission(p.credentials, id)

        raw = result(attempt)
        assert is_nil(stored_external_report(raw.id))
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        {item, reviews} = external_interpretation_review(f, binding)
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        assert is_nil(stored_external_report(raw.id))
        approve_external_interpretation(f, item, reviews)
        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        assert is_nil(stored_external_report(raw.id))

        assert {:ok, %{state: :report_prepared}} =
                 Temperament.recover_external_report(p.credentials, id)

        page |> element("#assessment-pending-check") |> render_click()
        assert_attention_pending(page, locale)
        before = attention_facts(p, right, attempt, raw, paid)

        assert not is_nil(before.cutoff) and before.right.state == :held_unconsumed and
                 before.history == []

        assert before.report
        assert is_nil(before.right.consumed_delivery_id)

        assert {:ok, :withdrawn} =
                 P805.independent_fixture_task(fn ->
                   AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)
                 end)
                 |> Task.await(15_000)

        page |> element("#assessment-pending-check") |> render_click()
        assert_report_attention(page, locale)
        assert {:ok, %{state: :report_unavailable, id: ^id}} = read.()

        assert has_element?(
                 page,
                 "#assessment-report-unavailable",
                 NewYouWeb.AssessmentReportPreview.wording(locale, :unavailable)
               )

        page |> element("#assessment-report-unavailable-check") |> render_click()
        assert_report_attention(page, locale)
        render_submit(page, "confirm_final", %{"intent" => "wrong"})
        assert_report_attention(page, locale)
        assert attention_facts(p, right, attempt, raw, paid) == before

        assert @denied =
                 Temperament.external_participant_pending(
                   paid.payer.credentials,
                   locale,
                   {:screen, id}
                 )

        assert @denied =
                 Temperament.external_participant_pending(
                   verified_party().credentials,
                   locale,
                   {:screen, id}
                 )

        assert @denied = Temperament.participant_pending(p.credentials, locale, {:screen, id})

        assert {:ok, :nested_checked} =
                 Ash.transact(Attempt, fn ->
                   assert @denied = read.()
                   :nested_checked
                 end)

        {:ok, payer, _} = live(journey_conn(paid.payer, locale), path)
        assert_attention_denied(payer)

        registered_source = Application.fetch_env!(:new_you, @source)
        Application.delete_env(:new_you, @source)
        render_click(page, "check", %{})
        assert_attention_denied(page)
        assert @denied = read.()
        Application.put_env(:new_you, @source, registered_source)
        {:ok, page, _} = live(journey_conn(p, locale), path)
        assert_report_attention(page, locale)

        account = Ash.get!(Identity.Account, p.account_id, authorize?: false)
        assert {:ok, revoked_credentials} = Identity.PasswordSession.issue_current(account)
        revoked = %{p | credentials: revoked_credentials}
        {:ok, revoked_page, _} = live(journey_conn(revoked, locale), path)
        assert_report_attention(revoked_page, locale)
        assert :ok = Identity.PasswordSession.logout(revoked_credentials)
        render_click(revoked_page, "check", %{})
        assert_attention_denied(revoked_page)
        assert attention_facts(p, right, attempt, raw, paid) == before

        assert :ok = suppress_attention(@attention_suppression, p)
        render_click(page, "check", %{})
        assert_attention_denied(page)
        assert @denied = read.()
        assert [] == rows(Attempt, p)
        assert is_nil(result(attempt)) and is_nil(stored_external_report(raw.id))
        assert cutoff(paid) == before.cutoff
        assert is_nil(reload(right).consumed_delivery_id) and [] == delivery_history(p.account_id)
      end)
    end
  end

  test "WELL-632 actual mounted provider correction cannot become report attention or consume" do
    external_dispute_fixture(fn f, p, binding, entry, right ->
      locale = "en"
      attempt = accepted_attention_attempt(p, binding, entry, locale)
      id = attempt.id
      assert {:ok, _} = Temperament.recover_external_submission(p.credentials, id)
      raw = result(attempt)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      assert {:ok, _} = Temperament.recover_external_report(p.credentials, id)
      report = stored_external_report(raw.id)

      assert {:ok, :withdrawn} =
               AssessmentInterpretations.withdraw_external(f.publisher, item.id, item.digest)

      {:ok, page, _} = live(journey_conn(p, locale), "/participant-external/en/assessment")
      assert_report_attention(page, locale)
      original = reload(right)
      payment = Ash.get!(Commerce.VerifiedPayment, right.payment_id, authorize?: false)
      provider_id = NewYou.Commerce.OfferFixtures.large_provider_id()

      assert {:ok, _} =
               Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

      render_click(page, "check", %{})
      assert_attention_denied(page)

      assert @denied =
               Temperament.external_participant_pending(p.credentials, locale, {:screen, id})

      assert result(attempt) == raw and stored_external_report(raw.id) == report
      assert reload(right).claim_id == original.claim_id
      assert is_nil(reload(right).consumed_delivery_id) and [] == delivery_history(p.account_id)
    end)
  end

  test "WELL-632 inconsistent persisted Content withdrawal evidence denies instead of classifying attention" do
    attention_distinct_fixture("en", fn f, paid, _, binding, entry, right ->
      p = paid.recipient
      attempt = accepted_attention_attempt(p, binding, entry, "en")
      id = attempt.id
      assert {:ok, _} = Temperament.recover_external_submission(p.credentials, id)
      raw = result(attempt)
      {item, reviews} = external_interpretation_review(f, binding)
      approve_external_interpretation(f, item, reviews)
      {:ok, page, _} = live(journey_conn(p, "en"), "/participant-external/en/assessment")
      assert_attention_pending(page, "en")
      before = attention_facts(p, right, attempt, raw, paid)

      # Isolated corruption control: a direct low-level TEST write is not
      # owner approval. The exact positive history check must deny even a
      # persisted withdrawal stage whose decision map differs from publication.
      published =
        NewYou.Content.AssessmentInterpretationPublication
        |> Ash.Query.filter(interpretation_id == ^item.id and stage == :published)
        |> Ash.read_one!(authorize?: false)

      attrs =
        Map.take(published, [
          :author_id,
          :actor_id,
          :grant_id,
          :grant_version,
          :digest,
          :reviews,
          :interpretation_id
        ])

      malformed =
        attrs |> Map.put(:stage, :withdrawn) |> put_in([:reviews, "methodology"], uuid())

      assert {:ok, _} =
               Ash.create(NewYou.Content.AssessmentInterpretationPublication, malformed,
                 action: :record,
                 authorize?: false
               )

      assert @denied =
               Temperament.external_participant_pending(p.credentials, "en", {:screen, id})

      render_click(page, "check", %{})
      assert_attention_denied(page)
      assert attention_facts(p, right, attempt, raw, paid) == before
    end)
  end

  defp journey_conn(p, locale) do
    Plug.Test.init_test_session(build_conn(), %{
      identity_session_id: p.credentials.session_id,
      identity_token: p.credentials.token,
      identity_locale: locale
    })
  end

  defp journey_choice(view, index) do
    matches = Regex.scan(~r/name="choice" value="([^"]+)"/, render(view))
    [_, token] = Enum.fetch!(matches, index)
    token
  end
end
