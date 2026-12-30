defmodule NewYou.Proof.P805Browser do
  @moduledoc false
  alias NewYou.Proof.{P805, SelfTest}
  alias NewYou.Identity
  require Ash.Query

  @failure_codes ~w(
    browser.unavailable browser.protocol browser.protocol_timeout browser.context_lost
    browser.evaluation browser.navigation_timeout browser.stopped browser.sandbox_unavailable browser.unclassified
    browser.protocol_timeout.Browser.getVersion
    browser.protocol_timeout.Target.createBrowserContext browser.protocol_timeout.Target.createTarget
    browser.protocol_timeout.Target.attachToTarget browser.protocol_timeout.Page.enable
    browser.protocol_timeout.Runtime.enable browser.protocol_timeout.Runtime.evaluate
    browser.protocol_timeout.Page.navigate browser.protocol_timeout.Target.disposeBrowserContext
    browser.protocol_timeout.Browser.close
  )

  # Fixed TEST progress labels, never expression text, page state or input.
  @failure_checkpoints ~w(
    operator_reconciliation.sign_in operator_reconciliation.detect operator_reconciliation.candidate
    operator_reconciliation.review operator_reconciliation.conflict operator_reconciliation.control
    operator_reconciliation.approved operator_reconciliation.progress-case operator_reconciliation.cancel
    operator_reconciliation.resume operator_reconciliation.apply-case operator_reconciliation.history
    session_management.other_login session_management.initiator_login session_management.list session_management.cancel session_management.confirm
    session_management.initiator_reload
    trusted_devices.consent trusted_devices.granted trusted_devices.rename trusted_devices.remove trusted_devices.removed

    support_lookup.browser_get_version support_lookup.create_context support_lookup.create_target
    support_lookup.attach_target support_lookup.page_enable support_lookup.runtime_enable
    support_lookup.evaluate support_lookup.navigate support_lookup.key_event support_lookup.set_metrics
    support_lookup.clear_metrics support_lookup.get_history support_lookup.navigate_history
    support_lookup.get_frame_tree support_lookup.dispose_context

    reset.public_entry reset.prior_login reset.request_entry reset.request_layout
    reset.request_csrf reset.request_submit reset.delivery reset.confirm_entry
    reset.confirm_submit reset.session_revocation reset.replay_submit
    reset.retry_navigation reset.old_login reset.fresh_login reset.new_request
    reset.expired_link reset.withdrawal
    recovery.request recovery.delivery recovery.confirm recovery.confirm_denied recovery.credential_missing recovery.complete recovery.replay recovery.sign_in
  )

  def run_login(request, locale, pmr \\ nil) do
    reference = make_ref()

    {:ok, server} =
      Bandit.start_link(
        plug: {NewYou.Proof.P805Browser.Endpoint, {self(), reference}},
        ip: {127, 0, 0, 1},
        port: 0
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    try do
      payload =
        Jason.encode!(%{
          mode: "login",
          pmr: pmr,
          port: port,
          locale: locale,
          email: request.email,
          password: request.password
        })

      result =
        run_port(
          System.find_executable("node"),
          Path.expand("../../proof/p8_05_browser.mjs", __DIR__),
          payload
        )

      true = result["cleanup"]

      result["checks"]
    after
      Supervisor.stop(server)
    end
  end

  @doc "Run a Chromium session that retains its protected page after owner-authorized logout."
  @spec run_stale_session(map(), String.t()) :: map()
  def run_stale_session(request, locale) do
    reference = make_ref()

    {:ok, server} =
      Bandit.start_link(
        plug: {NewYou.Proof.P805Browser.Endpoint, {self(), reference}},
        ip: {127, 0, 0, 1},
        port: 0
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    try do
      payload =
        Jason.encode!(%{
          mode: "stale_session",
          port: port,
          locale: locale,
          email: request.email,
          password: request.password
        })

      result =
        run_port(
          System.find_executable("node"),
          Path.expand("../../proof/p8_05_browser.mjs", __DIR__),
          payload
        )

      true = result["cleanup"]
      result["checks"]
    after
      Supervisor.stop(server)
    end
  end

  def run_password_reset(proof, password, locale) do
    reference = make_ref()

    {:ok, server} =
      Bandit.start_link(
        plug: {NewYou.Proof.P805Browser.Endpoint, {self(), reference}},
        ip: {127, 0, 0, 1},
        port: 0
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    try do
      payload =
        Jason.encode!(%{
          mode: "password_reset",
          port: port,
          locale: locale,
          proof: proof,
          password: password,
          complete_title: NewYouWeb.PasswordResetCopy.text!("confirm.complete.title", locale),
          unavailable_title:
            NewYouWeb.PasswordResetCopy.text!("confirm.unavailable.title", locale)
        })

      result =
        run_port(
          System.find_executable("node"),
          Path.expand("../../proof/p8_05_browser.mjs", __DIR__),
          payload
        )

      true = result["cleanup"]
      Enum.each(result["operations"], &P805.track_operation/1)
      Map.put(result["checks"], "no_session", collect_sessions(reference, []) == [true, true])
    after
      Supervisor.stop(server)
    end
  end

  def run_verification(registration, locale) do
    reference = make_ref()

    {:ok, server} =
      Bandit.start_link(
        plug: {NewYou.Proof.P805Browser.Endpoint, {self(), reference}},
        ip: {127, 0, 0, 1},
        port: 0
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    try do
      payload =
        Jason.encode!(%{
          mode: "verification",
          port: port,
          locale: locale,
          proof: registration.verification_proof
        })

      executable = System.find_executable("node") || raise "proof browser requires Node"

      result =
        run_port(executable, Path.expand("../../proof/p8_05_browser.mjs", __DIR__), payload)

      true = result["cleanup"]
      Map.put(result["checks"], "no_session", collect_sessions(reference, []) == [true, true])
    after
      Supervisor.stop(server)
    end
  end

  def run(id, locale) do
    SelfTest.cleanup_manifest!(workers_stopped: false)
    input = P805.request(%{preferred_language: String.to_existing_atom(locale)})

    reference = make_ref()

    {:ok, server} =
      Bandit.start_link(
        plug: {NewYou.Proof.P805Browser.Endpoint, {self(), reference}},
        ip: {127, 0, 0, 1},
        port: 0
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    try do
      payload =
        Jason.encode!(%{
          port: port,
          locale: locale,
          input: input,
          platform_name: NewYou.platform_name()
        })

      # Stdin keeps synthetic credentials out of argv and command diagnostics.
      executable = System.find_executable("node") || raise "proof browser requires Node"
      script = Path.expand("../../proof/p8_05_browser.mjs", __DIR__)
      result = run_port(executable, script, payload)
      true = result["cleanup"]
      Process.put({__MODULE__, :browser_stopped}, true)
      Enum.each(result["operations"] || [], fn operation -> P805.track_operation(operation) end)

      result = bind_durable_result(result, input)
      sessions = collect_sessions(reference, [])

      result =
        update_in(result, ["checks", "no_session"], &(&1 == true and sessions == [true, true]))

      for assertion <-
            ~w(approved_copy required_form legal_artifacts submitted_acceptances pending_copy explicit_resend locale_no_fallback no_session) do
        P805.check(id, assertion, get_in(result, ["checks", assertion]), true)
      end
    after
      Supervisor.stop(server)

      SelfTest.cleanup_manifest!(
        workers_stopped: Process.delete({__MODULE__, :browser_stopped}) == true
      )
    end
  end

  defp bind_durable_result(%{"operations" => [registration_id, resend_id]} = result, input) do
    operation =
      Identity.RegistrationOperation
      |> Ash.Query.filter(operation_id == ^registration_id)
      |> Ash.read_one!(domain: Identity, authorize?: false)

    account = P805.account!(operation.created_account_id)

    fields = [
      :first_name,
      :surname,
      :email,
      :preferred_language,
      :confirmed_age_18?,
      :terms_version_id,
      :privacy_version_id
    ]

    accepted =
      Map.take(account, fields) == Map.take(input, fields) and
        account.acceptance_locale == input.preferred_language and not account.email_verified? and
        match?(%DateTime{}, account.legal_accepted_at)

    resend =
      Identity.ResendOperation
      |> Ash.Query.filter(operation_id == ^resend_id)
      |> Ash.read_one!(domain: Identity, authorize?: false)

    resent =
      resend.outcome == :accepted and resend.account_id == account.id and
        length(P805.intents(resend_id)) == 1 and length(P805.challenges(account.id)) == 1

    result
    |> update_in(["checks", "submitted_acceptances"], &(&1 == true and accepted))
    |> update_in(["checks", "explicit_resend"], &(&1 == true and resent))
  end

  defp bind_durable_result(result, _input),
    do: put_in(result, ["checks", "submitted_acceptances"], false)

  @doc false
  def run_port(executable, script, payload) do
    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :exit_status,
        :use_stdio,
        args: [script],
        env: browser_temp_environment()
      ])

    Port.command(port, payload <> "\n")
    result = collect(port, "")

    for key <-
          ~w(spine.registration spine.delivery spine.verification_form spine.verification_submitted spine.login_submitted),
        get_in(result, ["checks", key]) == true do
      SelfTest.observe_manifest!(key, true)
    end

    case result["failure"] do
      nil ->
        :ok

      code when code in @failure_codes ->
        SelfTest.observe_manifest!(code, false)
        checkpoint = result["checkpoint"]

        suffix =
          if checkpoint in @failure_checkpoints, do: "; checkpoint: #{checkpoint}", else: ""

        raise "proof browser failed with bounded diagnostic: #{code}#{suffix}"

      _ ->
        raise "proof browser returned an unrecognized diagnostic"
    end

    result
  end

  @doc false
  @spec failure_detail(String.t()) :: String.t() | nil
  def failure_detail("proof browser failed with bounded diagnostic: " <> detail) do
    case String.split(detail, "; checkpoint: ", parts: 2) do
      [code] when code in @failure_codes ->
        code

      [code, checkpoint] when code in @failure_codes and checkpoint in @failure_checkpoints ->
        detail

      _ ->
        nil
    end
  end

  def failure_detail(_message), do: nil

  defp browser_temp_environment do
    case System.get_env("NEWYOU_BROWSER_TMPDIR") do
      nil -> []
      directory -> [{~c"TMPDIR", String.to_charlist(directory)}]
    end
  end

  defp collect_sessions(reference, sessions) do
    receive do
      {^reference, :session_safe, safe} -> collect_sessions(reference, [safe | sessions])
    after
      0 -> sessions
    end
  end

  defp collect(port, output) do
    receive do
      {^port, {:data, data}} when byte_size(output) + byte_size(data) <= 16_384 ->
        collect(port, output <> data)

      {^port, {:exit_status, 0}} ->
        Jason.decode!(output)

      {^port, {:exit_status, _}} ->
        raise "proof browser failed with bounded diagnostic"
    after
      45_000 ->
        Port.close(port)
        raise "proof browser deadline"
    end
  end
end

defmodule NewYou.Proof.P805Browser.Endpoint do
  @moduledoc false
  @behaviour Plug
  def init(opts), do: opts

  def call(conn, {parent, reference}) do
    conn =
      Plug.Conn.register_before_send(conn, fn response ->
        if response.method == "POST" do
          session = Plug.Conn.get_session(response)

          send(
            parent,
            {reference, :session_safe, Enum.all?(Map.keys(session), &(&1 == "_csrf_token"))}
          )
        end

        response
      end)
      |> Plug.Conn.put_private(:p8_08_browser_development_fixtures, true)

    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    try do
      NewYouWeb.Endpoint.call(conn, NewYouWeb.Endpoint.init([]))
    after
      :ok = Ecto.Adapters.SQL.Sandbox.checkin(NewYou.Repo)
    end
  end
end
