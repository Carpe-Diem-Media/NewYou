defmodule NewYou.Temperament.AssessmentBrowserProof do
  @moduledoc false

  import ExUnit.Assertions
  import NewYou.CandidateFixtures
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
  def observe(_, _, %{conn: %{request_path: "/participant/" <> _} = conn}, {pid, ref}) do
    clean =
      conn.req_headers == [] and conn.cookies == %{} and conn.params == %{} and
        conn.resp_body in [nil, ""] and clean?(inspect(conn.private, limit: :infinity))

    send(pid, {ref, :request, clean})
  end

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
    send(pid, {ref, kind, not Map.has_key?(assigns, :answers) and clean?(fields)})
  end

  def observe(_, _, _, _), do: :ok

  defp clean?(text) do
    not Regex.match?(~r/(?<![A-Za-z0-9_-])[qo][12](?![A-Za-z0-9_-])/, text)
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
