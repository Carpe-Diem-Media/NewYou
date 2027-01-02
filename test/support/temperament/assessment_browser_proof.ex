defmodule NewYou.Temperament.AssessmentBrowserProof do
  @moduledoc false

  import ExUnit.Assertions
  import NewYou.CandidateFixtures
  import NewYou.ExternalAssessmentFixtures, only: [external_fixture: 1, register: 2]
  import NewYou.ExternalInterpretationFixtures
  import NewYou.Commerce.OfferFixtures, only: [proof: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Identity, Repo, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYouWeb.Endpoint

  require Ash.Query

  @browser_fixture_keys ~w(
    fp001_development_entry
    identity_registration_binding_keys
    identity_token_signing_secret
    identity_mfa_keyring
    communications_keyring
    p8_08_browser_development_fixtures
  )a
  @initial_port 4234
  @recovery_port 4235
  @final_port 4236
  @external_port 4237
  @external_registries [
    :external_assessment_source_receipts,
    :external_assessment_participant_receipts
  ]

  @doc """
  Runs two real, loopback-only Chrome sessions using disposable TEST.
  Invoke with `bash tools/disposable_test.sh PORT -- mix do ecto.migrate --quiet + run --no-start -e
  'NewYou.Temperament.AssessmentBrowserProof.run()'` after `mix assets.build`.
  BROWSER_TOOLS_ROOT points to the existing local Puppeteer tools.
  """
  def run do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@initial_port)
    :ok = Sandbox.mode(Repo, :manual)

    for locale <- ["en", "af"] do
      P805.with_credential_fixture(fn -> exercise(locale, @initial_port) end)
    end
  end

  @doc "Actual isolated bilingual Chrome final-submit/reconnect proof; existing disposable setup only."
  def run_final do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@final_port)
    :ok = Sandbox.mode(Repo, :manual)

    for locale <- ["en", "af"] do
      P805.with_credential_fixture(fn -> exercise(locale, @final_port, &visit_final/5) end)
    end
  end

  @doc "Actual stock Chrome dedicated external synthetic submit and separately committed report read."
  def run_external, do: run_external_cases([{"en", 25}, {"af", 37}])

  @doc "Single EN25 public report diagnostic, with real fresh browser submission and owner delivery prerequisites."
  def run_external_en_report, do: run_external_cases([{"en", 25}])

  defp run_external_cases(cases) do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@external_port)
    :ok = Sandbox.mode(Repo, :manual)

    for {locale, count} <- cases do
      previous = Enum.map(@external_registries, &{&1, Application.fetch_env(:new_you, &1)})

      try do
        P805.with_credential_fixture(fn -> exercise_external(locale, count) end)
      after
        Enum.each(previous, fn
          {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
          {key, :error} -> Application.delete_env(:new_you, key)
        end)
      end
    end
  end

  @doc "Bounded first public Chrome phase only; does not generate or deliver a report."
  def run_external_submit_only do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@external_port)
    :ok = Sandbox.mode(Repo, :manual)
    previous = Enum.map(@external_registries, &{&1, Application.fetch_env(:new_you, &1)})

    try do
      P805.with_credential_fixture(fn -> exercise_external("en", 25, :submit_only) end)
    after
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)
    end
  end

  @doc "Local-only actual browser witness from an already independently authorized opaque private source."
  def run_external_prepared(prepared) do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@external_port)
    :ok = Sandbox.mode(Repo, :manual)

    for locale <- ["en", "af"] do
      previous = Enum.map(@external_registries, &{&1, Application.fetch_env(:new_you, &1)})

      try do
        P805.with_credential_fixture(fn ->
          publisher = with_publisher(parties())

          NewYou.PrivateAssessmentSourceFixture.with_registration(
            prepared,
            publisher.author.id,
            fn subject ->
              assert {:ok, %{method: method}} =
                       Temperament.CandidatePackage.scoring_method(subject, publisher.author.id)

              assert method.axes == ~w(yellow red green blue) and map_size(method.questions) == 25
              exercise_external_subject(locale, 25, publisher, subject, method)
            end
          )
        end)
      after
        Enum.each(previous, fn
          {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
          {key, :error} -> Application.delete_env(:new_you, key)
        end)
      end
    end
  end

  @doc false
  def serve_recovery do
    assert_disposable()
    publisher = System.fetch_env!("ASSESSMENT_PROOF_PUBLISHER")
    assert Ecto.UUID.cast(publisher) == {:ok, publisher}

    fixture =
      "ASSESSMENT_PROOF_RUNTIME"
      |> System.fetch_env!()
      |> Base.url_decode64!()
      |> :erlang.binary_to_term([:safe])

    for key <- @browser_fixture_keys, Map.has_key?(fixture, key) do
      Application.put_env(:new_you, key, Map.fetch!(fixture, key))
    end

    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
    {:ok, _} = Application.ensure_all_started(:ex_unit)

    verify_diagnostics([:request, :back], fn ->
      start_endpoint(@recovery_port)
      :ok = Sandbox.mode(Repo, :auto)
      assert IO.read(:stdio, :line) == "verify\n"
    end)
  end

  defp assert_disposable do
    true = Mix.env() == :test and is_binary(System.get_env("NEWYOU_DISPOSABLE_TEST_ID"))
  end

  defp start_endpoint(port) do
    config = Application.fetch_env!(:new_you, Endpoint)

    Application.put_env(
      :new_you,
      Endpoint,
      Keyword.merge(config,
        server: true,
        http: [ip: {127, 0, 0, 1}, port: port],
        check_origin: ["http://localhost:#{port}"]
      )
    )

    {:ok, _} = Application.ensure_all_started(:new_you)
  end

  defp exercise(locale, port, visit_fun \\ &visit/5) do
    publisher = with_publisher(parties())
    subject = package()

    subject =
      Enum.reduce(~w(questions en af), subject, fn key, acc ->
        put_in(acc, [key, "q2"], subject[key]["q1"])
      end)
      |> Map.put("scored", ["q1", "q2"])

    binding = approved(publisher, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(publisher.publisher, binding)

    request = P805.request(%{preferred_language: if(locale == "af", do: :af, else: :en)})
    assert {:ok, registration} = Identity.register(request)
    assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
    assert :ok = SyntheticSuppression.register(credentials)

    recipient = %{account_id: registration.account_id, credentials: credentials}

    PaidFixtureBundle.with_paid_bundle(
      &visit_fun.(&1, request, publisher.author.id, locale, port),
      recipient
    )
  end

  defp exercise_external(locale, count, mode \\ :complete) do
    publisher = with_publisher(parties())
    {subject, method} = external_fixture(count)
    register(subject, publisher.author.id)
    exercise_external_subject(locale, count, publisher, subject, method, mode)
  end

  defp exercise_external_subject(locale, count, publisher, subject, method, mode \\ :complete) do
    binding = approved(publisher, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(publisher.publisher, binding)
    request = P805.request(%{preferred_language: if(locale == "af", do: :af, else: :en)})
    assert {:ok, registration} = Identity.register(request)
    assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
    assert :ok = SyntheticSuppression.register(credentials)
    recipient = %{account_id: registration.account_id, credentials: credentials}

    PaidFixtureBundle.with_paid_bundle(
      fn paid ->
        external_visit(
          paid,
          request,
          %{publisher: publisher, binding: binding, subject: subject, method: method, mode: mode},
          locale,
          count
        )
      end,
      recipient
    )
  end

  defp external_visit(paid, request, source, locale, count) do
    %{publisher: publisher, binding: binding, subject: subject, method: method, mode: mode} =
      source

    p = paid.recipient
    purchase = paid.accepted.purchase_id
    original = browser_right(purchase, p.account_id)

    assert {:ok, %{method_pin: pin}} =
             Temperament.CandidatePackage.scoring_method(subject, publisher.author.id)

    entry = %{
      recipient_id: p.account_id,
      purchase_id: purchase,
      payment_id: original.payment_id,
      right_id: original.id,
      author_id: publisher.author.id,
      binding: binding,
      method_pin: pin,
      locale: locale,
      source_digest: method.locale_digests[locale]
    }

    Application.put_env(:new_you, :external_assessment_participant_receipts, %{
      p.account_id => entry
    })

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: p.account_id})
             )

    :ok = Sandbox.mode(Repo, {:shared, self()})

    try do
      env = [
        {"ASSESSMENT_PROOF_URL", "http://localhost:#{@external_port}"},
        {"ASSESSMENT_PROOF_EMAIL", request.email},
        {"ASSESSMENT_PROOF_PASSWORD", request.password},
        {"ASSESSMENT_PROOF_LOCALE", locale},
        {"ASSESSMENT_PROOF_COUNT", Integer.to_string(count)},
        {"ASSESSMENT_PROOF_AXIS_FAMILY",
         if(method.axes == ~w(yellow red green blue), do: "colour", else: "fixture")}
      ]

      verify_diagnostics([:request], fn -> external_browser_phase(env, locale, "submit") end)

      row =
        Temperament.Attempt
        |> Ash.Query.filter(purchase_id == ^purchase and state == :active)
        |> Ash.read_one!(authorize?: false)

      assert row.revision == count and row.frozen_revision == count and
               map_size(row.answers) == count

      assert %DateTime{} = row.accepted_at
      cutoff = Ash.get!(NewYou.Commerce.AssessmentAdmission, purchase, authorize?: false)
      assert cutoff.ordinary_refund_cutoff_at == row.accepted_at
      held = browser_right(purchase, p.account_id)

      assert held.id == original.id and held.claim_id == row.claim_id and
               held.state == :held_unconsumed

      assert is_nil(external_raw(row.id))
      assert [] == external_history(p.account_id)

      if mode == :submit_only do
        IO.puts(
          "PASS en: actual external 25-question first phase only, committed accepted pending and original held credit"
        )
      else
        external_visit_report(%{
          p: p,
          row: row,
          purchase: purchase,
          publisher: publisher,
          binding: binding,
          method: method,
          held: held,
          count: count,
          locale: locale,
          env: env
        })
      end
    after
      :ok = Sandbox.mode(Repo, :manual)
      Application.delete_env(:new_you, :external_assessment_participant_receipts)
    end
  end

  defp external_visit_report(context) do
    %{
      p: p,
      row: row,
      purchase: purchase,
      publisher: publisher,
      binding: binding,
      method: method,
      held: held,
      count: count,
      locale: locale,
      env: env
    } = context

    assert {:ok, _} = Temperament.recover_external_submission(p.credentials, row.id)
    raw = external_raw(row.id)
    expected = if count == 25, do: [10, 10, 4, 1], else: [12, 12, 8, 5]
    assert Enum.map(method.axes, &raw.projection["raw"][&1]) == expected
    {item, reviews} = external_interpretation_review(publisher, binding)
    approve_external_interpretation(publisher, item, reviews)
    assert {:ok, _} = Temperament.recover_external_report(p.credentials, row.id)

    report =
      Temperament.AssessmentReport
      |> Ash.Query.filter(result_id == ^raw.id)
      |> Ash.read_one!(authorize?: false)

    assert browser_right(purchase, p.account_id) == held
    assert [] == external_history(p.account_id)

    operation = Ecto.UUID.generate()
    fields = external_delivery_fields(p, row, binding, raw, report, held, operation)

    assert {:ok, receipt} =
             Temperament.deliver_external_report(
               p.credentials,
               row.id,
               operation,
               proof(fields)
             )

    consumed = browser_right(purchase, p.account_id)
    assert consumed.state == :consumed and consumed.consumed_delivery_id == receipt.delivery_ref
    assert [%{id: history}] = external_history(p.account_id)
    assert history == receipt.delivery_ref

    verify_diagnostics([:request], fn ->
      external_browser_read_cut(env, locale, fn ->
        assert {:ok, :withdrawn} =
                 NewYou.Content.AssessmentInterpretations.withdraw_external(
                   publisher.publisher,
                   item.id,
                   item.digest
                 )
      end)
    end)

    assert browser_right(purchase, p.account_id) == consumed
    assert [%{id: ^history}] = external_history(p.account_id)
    assert external_raw(row.id) == raw
    assert Ash.get!(Temperament.AssessmentReport, report.id, authorize?: false) == report
    delivered = Ash.get!(Temperament.Attempt, row.id, authorize?: false)
    assert delivered.state == :delivered and delivered.delivery_id == receipt.delivery_ref
    assert delivered.submission_operation_id == row.submission_operation_id

    verify_diagnostics([:request], fn -> external_browser_phase(env, locale, "deny") end)

    assert :ok =
             SyntheticSuppression.withdraw_attempts(
               proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
             )

    assert is_nil(external_raw(row.id))
    assert browser_right(purchase, p.account_id) == consumed
    assert [%{id: ^history}] = external_history(p.account_id)

    IO.puts(
      "PASS #{locale}: actual external #{count} question browser, deliberate lost ACK, committed fictional report and denial"
    )
  end

  defp external_raw(id),
    do:
      Temperament.AssessmentResult
      |> Ash.Query.filter(attempt_id == ^id)
      |> Ash.read_one!(authorize?: false)

  defp external_history(id),
    do:
      Temperament.AssessmentDeliveryHistory
      |> Ash.Query.filter(recipient_id == ^id)
      |> Ash.read!(authorize?: false)

  # Independent fixture authority; the browser never sees or constructs this.
  defp external_delivery_fields(p, attempt, binding, raw, report, held, operation) do
    %{
      scope: :assessment_external_native_delivery_initial,
      retention_class: :synthetic_minimum_history,
      recipient_id: p.account_id,
      purchase_id: held.purchase_id,
      payment_id: held.payment_id,
      right_id: held.id,
      claim_id: held.claim_id,
      attempt_id: attempt.id,
      result_id: raw.id,
      report_id: report.id,
      operation_id: operation,
      source_digest: raw.source_digest,
      method_digest: raw.method_digest,
      interpretation_digest: report.interpretation_digest,
      language_digest: report.language_digest,
      candidate_id: raw.candidate_id,
      candidate_version: raw.candidate_version,
      candidate_digest: raw.candidate_digest,
      candidate_reviews: binding.reviews,
      method_id: raw.method_id,
      method_version: raw.method_version,
      locale: raw.locale,
      interpretation_id: report.interpretation_id,
      language_version: report.language_version
    }
  end

  # Marker-only bounded child protocol: the same real mounted browser must
  # hide while disconnected, before the independent current Content withdrawal.
  # Never print arbitrary child output or carry actual source in the marker.
  defp external_browser_read_cut(env, locale, cut) do
    executable = System.find_executable("node")
    child_env = [{"ASSESSMENT_PROOF_PHASE", "read"} | env]

    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        {:line, 1024},
        args: ["test/assets/external_assessment_final_browser.mjs"],
        env: Enum.map(child_env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)
      ])

    try do
      started = System.monotonic_time(:millisecond)
      timer = %{started: started, deadline: started + 120_000, history?: false}
      await_external_read(port, locale, cut, {false, false}, timer)
    after
      if Port.info(port), do: Port.close(port)
    end
  end

  defp await_external_read(port, locale, cut, {cut_done, passed}, timer) do
    remaining = timer.deadline - System.monotonic_time(:millisecond)
    assert remaining > 0, "external mounted read/cut absolute deadline exhausted"

    receive do
      {^port, {:data, {:eol, "W627_REAUTHORIZE"}}} when not cut_done ->
        cut.()
        assert Port.command(port, "CONTINUE\n")
        await_external_read(port, locale, cut, {true, passed}, timer)

      {^port, {:data, {:eol, line}}} ->
        timer = track_external_progress(line, locale, timer, cut_done)
        if failure = external_failure(line, locale), do: IO.puts(failure)
        marker = "PASS #{locale}: read external report boundary"
        if line == marker and not passed, do: IO.puts(marker)
        passed = passed or line == marker
        await_external_read(port, locale, cut, {cut_done, passed}, timer)

      {^port, {:data, {:noeol, _}}} ->
        await_external_read(port, locale, cut, {cut_done, passed}, timer)

      {^port, {:exit_status, status}} ->
        assert status == 0 and cut_done and passed, "external mounted read/cut proof failed"
    after
      remaining -> flunk("external mounted read/cut absolute deadline exhausted")
    end
  end

  defp external_browser_phase(env, locale, phase) do
    {output, status} =
      System.cmd("node", ["test/assets/external_assessment_final_browser.mjs"],
        env: [{"ASSESSMENT_PROOF_PHASE", phase} | env],
        stderr_to_stdout: true
      )

    summary =
      Enum.find(
        String.split(output, "\n"),
        &String.starts_with?(&1, ["PASS #{locale}:", "FAIL #{locale} at "])
      )

    if status != 0 do
      classification =
        external_failure(summary, locale) ||
          cond do
            String.contains?(output, "MODULE_NOT_FOUND") ->
              "external browser dependency unavailable"

            String.contains?(output, "No usable sandbox") ->
              "external browser sandbox unavailable"

            String.contains?(output, "Failed to launch") ->
              "external browser launch unavailable"

            String.contains?(output, "AssertionError") ->
              "external browser startup input assertion"

            true ->
              "external browser failed before sanitized stage"
          end

      IO.puts(classification)
    end

    assert status == 0, "external browser failed; fixed diagnostic classification above"
    assert is_binary(summary) and String.starts_with?(summary, "PASS #{locale}:")
  end

  @external_failure_stages [
    "initialization",
    "actual signed in start and full saved answers",
    "actual external home authorized Start visibility",
    "actual external authorized question visibility",
    "actual external acknowledged save",
    "actual external authorized Next visibility",
    "valid versus invalid CSRF raw LiveView join",
    "deliberate review and reflow",
    "committed submit with dropped acknowledgement",
    "new sign-in finds actual pending without repeat",
    "fresh exact committed report or denial",
    "external report fresh authenticated sign-in",
    "external report exact route connected",
    "external first committed report authorized visibility",
    "external report home connected and authorized link visible",
    "external authorized keyboard report navigation",
    "external second committed report authorized visibility",
    "deterministic persisted-handler and late-generation controls, not a BFCache claim",
    "simulated persisted pageshow schedules fresh navigation",
    "simulated obsolete generation callback then fresh current authorization",
    "actual current report back-forward and valid same-mounted reconnect",
    "actual current report valid disconnect hides protected view",
    "actual current report valid reconnect reauthorizes",
    "capture actual visited home and report history entries",
    "same mounted protected report disconnect and owner withdrawal",
    "actual owner withdrawal handshake",
    "actual withdrawn same mounted reconnect denies",
    "actual denied history home entry",
    "actual denied history report entry",
    "actual denied history both target entries verified",
    "actual report client error checks passed",
    "actual protected report browser context closed",
    "actual stock Chrome closed after protected report proof"
  ]
  @external_failure_types ~w(AssertionError TimeoutError Error ProtocolError TargetCloseError TypeError ReferenceError SyntaxError)

  defp track_external_progress(line, locale, timer, cut_done) do
    case external_progress(line, locale) do
      {:ok, stage, elapsed} ->
        IO.puts("W627_STAGE #{locale}: #{stage}; elapsed_ms=#{elapsed}")
        history_deadline(stage, timer, cut_done)

      :error ->
        timer
    end
  end

  # Actual first denied history entry is a separate bounded phase. Earlier
  # progress cannot extend the original 120s; the two final traversals get
  # at most 45s once, capped at 165s from child start. Fixed progress cannot
  # postpone either deadline repeatedly, and a PASS still requires the cut.
  defp history_deadline("actual denied history home entry", %{history?: false} = timer, true) do
    %{
      timer
      | history?: true,
        deadline: min(timer.started + 165_000, System.monotonic_time(:millisecond) + 45_000)
    }
  end

  defp history_deadline(_, timer, _), do: timer

  defp external_progress(line, locale) when is_binary(line) do
    with [_, ^locale, stage, elapsed] <-
           Regex.run(~r/\AW627_STAGE (en|af): (.+); elapsed_ms=([0-9]{1,6})\z/, line),
         true <- stage in @external_failure_stages do
      {:ok, stage, elapsed}
    else
      _ -> :error
    end
  end

  defp external_progress(_, _), do: :error

  defp external_failure(line, locale) when is_binary(line) do
    with [_, ^locale, stage, type, count, reason] <-
           Regex.run(
             ~r/\AFAIL (en|af) at (.+): ([A-Za-z]+), client errors=([0-9]+), reason=(not-clickable|missing-element|context-lost|selector-timeout|navigation-timeout|other)\z/,
             line
           ),
         true <-
           stage in @external_failure_stages and type in @external_failure_types and
             byte_size(count) <= 6 do
      "FAIL #{locale} at #{stage}: #{type}, client errors=#{count}, reason=#{reason}"
    else
      _ -> nil
    end
  end

  defp external_failure(_, _), do: nil

  defp visit(%{recipient: participant} = paid, request, publisher, locale, port) do
    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: participant.account_id})
             )

    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
    :ok = Sandbox.mode(Repo, {:shared, self()})

    try do
      env = [
        {"ASSESSMENT_PROOF_URL", "http://localhost:#{port}"},
        {"ASSESSMENT_PROOF_RECOVERY_URL", "http://localhost:#{@recovery_port}"},
        {"ASSESSMENT_PROOF_PUBLISHER", publisher},
        {"ASSESSMENT_PROOF_RUNTIME", runtime()},
        {"ASSESSMENT_PROOF_EMAIL", request.email},
        {"ASSESSMENT_PROOF_PASSWORD", request.password},
        {"ASSESSMENT_PROOF_LOCALE", locale}
      ]

      purchase = paid.accepted.purchase_id
      expired = overdue_attempt(participant.credentials, locale)
      %{id: credit, claim_id: claim} = browser_right(purchase, participant.account_id)
      assert is_binary(claim)

      verify_diagnostics([:request, :validation, :failed, :saved, :unavailable, :recovered], fn ->
        exercise_browser(env, purchase, participant.account_id)
      end)

      assert {:ok, %{state: :expired, deadline: deadline}} =
               Temperament.attempt_status(participant.credentials, expired.id)

      assert deadline == expired.deadline

      assert %{id: ^credit, claim_id: next_claim} =
               browser_right(purchase, participant.account_id)

      assert is_binary(next_claim) and next_claim != claim

      assert {:ok, %{answers: %{"q1" => "o2"}, revision: 2}} =
               Temperament.participant_assessment(participant.credentials, locale, :screen)
    after
      :ok = Sandbox.mode(Repo, :manual)
      Application.delete_env(:new_you, :synthetic_participant_assessment_publisher)
    end
  end

  defp visit_final(%{recipient: participant} = paid, request, publisher, locale, port) do
    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: participant.account_id})
             )

    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
    :ok = Sandbox.mode(Repo, {:shared, self()})

    try do
      purchase = paid.accepted.purchase_id
      original = browser_right(purchase, participant.account_id)

      env = [
        {"ASSESSMENT_PROOF_URL", "http://localhost:#{port}"},
        {"ASSESSMENT_PROOF_EMAIL", request.email},
        {"ASSESSMENT_PROOF_PASSWORD", request.password},
        {"ASSESSMENT_PROOF_LOCALE", locale}
      ]

      verify_diagnostics([:request], fn -> exercise_final_browser(env, locale) end)
      assert_final_committed(purchase, participant, original)
    after
      :ok = Sandbox.mode(Repo, :manual)
      Application.delete_env(:new_you, :synthetic_participant_assessment_publisher)
    end
  end

  defp exercise_final_browser(env, locale) do
    {output, status} =
      System.cmd("node", ["test/assets/assessment_final_browser.mjs"],
        env: env,
        stderr_to_stdout: true
      )

    summary =
      Enum.find(
        String.split(output, "\n"),
        &String.starts_with?(&1, ["PASS #{locale}:", "FAIL #{locale} at "])
      )

    if status != 0 do
      classification =
        cond do
          is_binary(summary) -> summary
          String.contains?(output, "MODULE_NOT_FOUND") -> "browser dependency unavailable"
          String.contains?(output, "No usable sandbox") -> "browser sandbox unavailable"
          String.contains?(output, "Failed to launch") -> "browser launch unavailable"
          true -> "browser failed before sanitized stage"
        end

      IO.puts(classification)
    end

    assert status == 0, summary || "final browser proof failed (no sanitized stage)"
    assert output =~ "PASS #{locale}"

    IO.puts(
      "PASS #{locale}: actual Chrome deliberate review/submit, dropped acknowledgement, fresh pending, keyboard and mobile reflow"
    )
  end

  defp assert_final_committed(purchase, participant, original) do
    row =
      Temperament.Attempt
      |> Ash.Query.filter(purchase_id == ^purchase and state == :active)
      |> Ash.read_one!(authorize?: false)

    assert row.revision == 2 and row.frozen_revision == 2 and map_size(row.answers) == 2
    assert %DateTime{} = row.accepted_at
    cutoff = Ash.get!(NewYou.Commerce.AssessmentAdmission, purchase, authorize?: false)
    assert cutoff.ordinary_refund_cutoff_at == row.accepted_at
    right = browser_right(purchase, participant.account_id)

    assert right.id == original.id and right.claim_id == row.claim_id and
             right.state == :held_unconsumed

    assert [] ==
             Temperament.AssessmentResult
             |> Ash.Query.filter(attempt_id == ^row.id)
             |> Ash.read!(authorize?: false)
  end

  # Observe the real adapter and channel during validation, lost replies,
  # unavailable reads and recovery. Only pass/fail flags leave each handler.
  defp verify_diagnostics(expected, run) do
    events = [[:bandit, :request, :stop], [:phoenix, :live_view, :handle_event, :stop]]
    ref = make_ref()
    :ok = :telemetry.attach_many(ref, events, &__MODULE__.observe/4, {self(), ref})

    try do
      log = ExUnit.CaptureLog.capture_log(run)
      clean_log? = clean?(log)
      assert clean_log?, "assessment identifiers in captured diagnostics"

      for kind <- expected do
        assert_received {^ref, ^kind, true}
      end

      refute_received {^ref, _, false}
      assert Enum.any?(:telemetry.list_handlers([:bandit, :request, :stop]), &(&1.id == ref))
    after
      :telemetry.detach(ref)
    end
  end

  @doc false
  def observe(_, _, %{conn: %{request_path: "/participant/" <> _} = conn}, {pid, ref}),
    do: observe_request(conn, pid, ref)

  def observe(_, _, %{conn: %{request_path: "/participant-external/" <> _} = conn}, {pid, ref}),
    do: observe_request(conn, pid, ref)

  def observe(
        _,
        _,
        %{
          socket: %{view: NewYouWeb.AssessmentJourneyLive, assigns: assigns},
          event: event,
          params: params
        },
        {pid, ref}
      ) do
    kind =
      case {event, assigns.state} do
        {"back", :editing} -> :back
        {"check", :editing} -> :recovered
        {"check", :unavailable} -> :unavailable
        _ -> assigns.status
      end

    fields = inspect({params, assigns}, limit: :infinity, printable_limit: :infinity)

    send(
      pid,
      {ref, kind,
       not Map.has_key?(assigns, :answers) and not Map.has_key?(assigns, :delivered_report) and
         clean?(fields)}
    )
  end

  def observe(_, _, _, _), do: :ok

  defp observe_request(conn, pid, ref) do
    clean =
      conn.req_headers == [] and conn.cookies == %{} and conn.params == %{} and
        conn.resp_body in [nil, ""] and clean?(inspect(conn.private, limit: :infinity))

    send(pid, {ref, :request, clean})
  end

  defp clean?(text) do
    not Regex.match?(~r/(?<![A-Za-z0-9_-])[qo][12](?![A-Za-z0-9_-])/, text) and
      not String.contains?(text, "Fictional external prompt")
  end

  defp overdue_attempt(credentials, locale) do
    clock = {Temperament.Attempts, :clock}
    Process.put(clock, DateTime.add(DateTime.utc_now(), -721, :hour))

    try do
      assert {:ok, attempt} =
               Temperament.start_participant_assessment(credentials, locale, Ecto.UUID.generate())

      assert {:ok, %{revision: 1}} =
               Temperament.save_progress(credentials, attempt.id, %{
                 binding: attempt.binding,
                 locale: locale,
                 revision: 0,
                 change: %{"q1" => "o1"}
               })

      attempt
    after
      Process.delete(clock)
    end
  end

  # The save locks and reads a suspended credit. Restore it only when the
  # same channel starts the subsequent owner read, after the denied transaction.
  def with_rejected_save(%PlanRight{claim_id: nil} = right, submit),
    do: with_rejected_component(right, "save", submit)

  def with_rejected_final(%PlanRight{claim_id: claim} = right, submit) when is_binary(claim),
    do: with_rejected_component(right, "confirm_final", submit)

  defp with_rejected_component(right, event, submit) do
    ref = make_ref()
    suspended = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)
    assert suspended.state == :suspended

    events = [
      [:phoenix, :live_view, :handle_event, :start],
      [:ash, :entitlements, :read, :stop],
      [:ash, :temperament, :read, :start]
    ]

    :ok =
      :telemetry.attach_many(
        ref,
        events,
        &__MODULE__.restore_on_recheck/4,
        {self(), ref, suspended, event, right.claim_id}
      )

    try do
      submit.()
      assert_receive {^ref, :restored}, 5_000
    after
      :telemetry.detach(ref)
    end
  end

  @doc false
  def restore_on_recheck(
        _,
        _,
        %{event: event, socket: %{view: NewYouWeb.AssessmentJourneyLive}},
        {_, ref, _, event, _}
      ) do
    Process.put(ref, :saving)
  end

  def restore_on_recheck(_, _, %{resource: PlanRight}, {_, ref, _, _, _}) do
    if Process.get(ref) == :saving, do: Process.put(ref, :credit_read)
  end

  def restore_on_recheck(
        _,
        _,
        %{resource: Temperament.Attempt},
        {parent, ref, suspended, _, claim}
      ) do
    if Process.get(ref) == :credit_read do
      Process.delete(ref)

      %{claim_id: ^claim, state: :held_unconsumed} =
        Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)

      send(parent, {ref, :restored})
    end
  end

  def restore_on_recheck(_, _, _, _), do: :ok

  # Private proof control, not a web endpoint. The canonical fixture owns the
  # selected right and exposes no identifier or payload to the browser process.
  defp exercise_browser(env, purchase, owner) do
    node = System.find_executable("node")
    assert is_binary(node)

    child =
      Port.open({:spawn_executable, to_charlist(node)}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        {:line, 1024},
        {:args, [~c"test/assets/assessment_journey_browser.mjs"]},
        {:env, Enum.map(env, fn {name, value} -> {to_charlist(name), to_charlist(value)} end)}
      ])

    try do
      await_browser(child, purchase, owner, :started)
    after
      if Port.info(child), do: Port.close(child)
    end
  end

  defp await_browser(child, purchase, owner, state) do
    receive do
      {^child, {:data, {:eol, "MG450:restrict"}}} when state == :started ->
        assert %{claim_id: nil} = right = browser_right(purchase, owner)
        suspended = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)
        assert Port.command(child, "OK\n")
        await_browser(child, purchase, owner, {:restricted, suspended})

      {^child, {:data, {:eol, "MG450:reopen"}}} ->
        assert {:restricted, suspended} = state

        assert %{claim_id: nil} =
                 Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)

        assert Port.command(child, "OK\n")
        await_browser(child, purchase, owner, :started)

      {^child, {:data, {:eol, "MG450:reject"}}} when state == :started ->
        with_rejected_save(browser_right(purchase, owner), fn ->
          assert Port.command(child, "OK\n")
        end)

        await_browser(child, purchase, owner, state)

      {^child, {:data, {:eol, "MG450:unchanged"}}} when state == :started ->
        attempt =
          Temperament.Attempt
          |> Ash.Query.filter(
            purchase_id == ^purchase and recipient_id == ^owner and state == :active
          )
          |> Ash.read_one!(authorize?: false)

        assert attempt.revision == 0 and attempt.answers == %{} and is_nil(attempt.claim_id)
        assert is_nil(browser_right(purchase, owner).claim_id)
        assert Port.command(child, "OK\n")
        await_browser(child, purchase, owner, state)

      {^child, {:data, {:eol, "MG450:suspend"}}} when state == :started ->
        right = browser_right(purchase, owner)
        assert %{state: :held_unconsumed, claim_id: claim} = right
        assert is_binary(claim)
        suspended = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)
        assert Port.command(child, "OK\n")
        await_browser(child, purchase, owner, {:suspended, suspended, claim})

      {^child, {:data, {:eol, "MG450:restore"}}} ->
        assert {:suspended, right, claim} = state

        assert %{state: :held_unconsumed, claim_id: ^claim} =
                 Ash.update!(right, %{}, action: :restore_component, authorize?: false)

        assert Port.command(child, "OK\n")
        await_browser(child, purchase, owner, :restored)

      {^child, {:data, {:eol, line}}} ->
        if String.starts_with?(line, ["PASS ", "FAIL "]), do: IO.puts(line)
        await_browser(child, purchase, owner, state)

      {^child, {:data, {:noeol, _}}} ->
        await_browser(child, purchase, owner, state)

      {^child, {:exit_status, status}} ->
        assert status == 0
        assert state == :restored
    after
      150_000 -> flunk("browser proof timed out")
    end
  end

  defp browser_right(purchase, owner) do
    PlanRight
    |> Ash.Query.filter(
      purchase_id == ^purchase and recipient_id == ^owner and component == :assessment
    )
    |> Ash.read_one!(authorize?: false)
  end

  defp runtime do
    :new_you
    |> Application.get_all_env()
    |> Keyword.take(@browser_fixture_keys)
    |> Map.new()
    |> :erlang.term_to_binary()
    |> Base.url_encode64()
  end
end
