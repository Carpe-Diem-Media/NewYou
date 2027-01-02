defmodule NewYou.Temperament.SameCustomerBrowserProof do
  @moduledoc false
  import ExUnit.Assertions
  import NewYou.CandidateFixtures, only: [parties: 0, package: 0, approved: 2, with_publisher: 1]

  import NewYou.Commerce.OfferFixtures,
    only: [
      draft_offer: 1,
      approval: 2,
      establish_clear_eligibility: 1,
      large_provider_id: 0,
      proof: 1
    ]

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Commerce, Identity, Repo, Temperament}

  alias NewYou.Commerce.{
    HostedCheckoutReceiver,
    HostedPaymentEvidence,
    OfferAdmission,
    Purchase,
    PurchaseQuote,
    VerifiedPayment
  }

  alias NewYou.Entitlements.PlanRight
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, P815Port}
  alias NewYouWeb.Endpoint
  require Ash.Query

  @timeout 90_000
  @max_frame 160
  @phases ~w(handoff denied started saved resumed foreign done)

  @doc "Pure protocol transition; only canonical UUID is permitted as dynamic data."
  def transition(:operation, "operation:" <> uuid) do
    if Regex.match?(
         ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/,
         uuid
       ),
       do: {:ok, "handoff", uuid},
       else: :error
  end

  def transition(phase, frame) when phase in @phases and phase == frame do
    next = Enum.at(@phases, Enum.find_index(@phases, &(&1 == phase)) + 1, :complete)
    {:ok, next, nil}
  end

  def transition(_, _), do: :error

  def frame_allowed?(frame, count, now, deadline) do
    is_binary(frame) and byte_size(frame) <= @max_frame and is_integer(count) and
      count >= 0 and count < 8 and now < deadline
  end

  def terminal_allowed?(phase, count, code, now, deadline),
    do: phase == :complete and count == 8 and code == 0 and now < deadline

  def ack_allowed?(now, deadline, started), do: now < deadline and now < started + 15_000

  @failure_stages %{
    10 => :scope,
    11 => :environment,
    12 => :private_input,
    13 => :profile,
    14 => :spawn,
    15 => :child_scope,
    16 => :cdp_context,
    17 => :process_inventory,
    18 => :renderer_sandbox,
    19 => :login,
    20 => :checkout,
    21 => :paid_status,
    22 => :start,
    23 => :save,
    24 => :resume,
    25 => :foreign,
    26 => :browser_cleanup,
    27 => :phase_ack,
    28 => :async_protocol
  }

  @doc "Closed diagnostic classification; count and cleanup are independent of proof success."
  def failure_category(code, count) when is_integer(code) and count in 0..8 do
    cleanup_failed? = code >= 64
    stage_code = if cleanup_failed?, do: code - 64, else: code

    stage =
      if code == 0, do: :premature_exit, else: Map.get(@failure_stages, stage_code, :unknown_exit)

    {stage, count,
     if(cleanup_failed?, do: :child_cleanup_unconfirmed, else: :child_cleanup_not_flagged)}
  end

  def failure_category(_, _), do: {:invalid_terminal, 0, :child_cleanup_unconfirmed}

  @doc "Cleanup-only authority: a vanished group is never signalled."
  def cleanup_authority(current, _known, true) when map_size(current) == 0, do: :gone
  def cleanup_authority(current, _known, false) when map_size(current) == 0, do: :wait

  def cleanup_authority(current, known, false) when is_map(current) and is_map(known) do
    cond do
      rebound?(current, known) -> :unconfirmed
      Enum.any?(current, fn {pid, identity} -> known[pid] == identity end) -> :signal
      true -> :unconfirmed
    end
  end

  def cleanup_authority(_, _, _), do: :unconfirmed

  defp rebound?(current, known) do
    Enum.any?(current, fn {pid, identity} ->
      not is_binary(identity) or (Map.has_key?(known, pid) and known[pid] != identity)
    end)
  end

  @doc "Recognize only the stock adapter's short browser temporary directory shape."
  def short_temp_path?(path) when is_binary(path),
    do: Regex.match?(~r/\A\/proc\/[1-9][0-9]*\/fd\/[0-9]+\z/, path) and byte_size(path) <= 40

  def short_temp_path?(_), do: false

  @doc "Explicitly remove ambient authority from the browser Port environment."
  def child_environment(ambient) do
    allow = ~w(PATH HOME TMPDIR USER LOGNAME LANG LC_ALL XDG_RUNTIME_DIR)

    Enum.map(ambient, fn {name, value} ->
      {String.to_charlist(name), if(name in allow, do: String.to_charlist(value), else: false)}
    end)
  end

  def focus_candidate? do
    System.get_env("NEWYOU_EXECUTION_LANE") == "dot" and
      Regex.match?(~r/^focus-[0-9]+$/, Path.basename(File.cwd!()))
  end

  def assert_focus! do
    args = [
      "-m",
      "tools.dual_verification_lease",
      "verify-app",
      System.fetch_env!("NEWYOU_EXECUTION_LANE"),
      System.fetch_env!("NEWYOU_DUAL_LANE_LEASE"),
      System.fetch_env!("NEWYOU_DUAL_GENERATION"),
      System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID"),
      System.fetch_env!("TEST_DATABASE_PORT")
    ]

    assert Mix.env() == :test and focus_candidate?()
    assert {_, 0} = System.cmd("python3", args, stderr_to_stdout: true)
    assert scope!() |> String.contains?("newyou-dual-dot-")
  end

  def run(locale) do
    assert_focus!()

    P805.with_credential_fixture(fn ->
      publisher = with_publisher(parties())
      seed = package()
      ids = Enum.map(1..25, &"q#{&1}")

      subject =
        Enum.reduce(~w(questions en af), %{seed | "scored" => ids}, fn key, acc ->
          Map.put(acc, key, Map.new(ids, &{&1, seed[key]["q1"]}))
        end)

      binding = approved(publisher, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(publisher.publisher, binding)
      {payer, credentials} = customer(locale)
      {foreign, foreign_credentials} = customer(locale)
      establish_clear_eligibility(payer)
      {:ok, offer} = draft_offer(:bundle)

      {:ok, _} =
        Commerce.OfferCatalogue.approve(
          approval(offer, %{
            disclosure_en_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "en"),
            disclosure_af_id: NewYouWeb.CheckoutCopy.disclosure_id(:bundle, "af")
          })
        )

      {:ok, terms} = Commerce.OfferCatalogue.effective(:bundle)
      transaction = String.to_integer(large_provider_id())

      state = %{
        payer: payer,
        foreign: foreign,
        locale: locale,
        binding: binding,
        amount: terms.amount_minor,
        operation: nil
      }

      input = browser_input(locale, credentials, foreign_credentials, terms.amount_minor)
      fixture_receiver(terms.amount_minor, transaction, publisher.author.id, state, input)
    end)
  end

  defp fixture_receiver(amount, transaction, publisher, state, input) do
    receiver = fn
      %{method: "POST", path_info: ["transaction", "initialize"]} = conn, fields ->
        HostedCheckoutReceiver.success(conn, fields)

      %{method: "GET", path_info: ["transaction", "verify", reference]} = conn, _ ->
        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: %{
            reference: reference,
            id: transaction,
            amount: amount,
            currency: "ZAR",
            status: "success",
            provider: "paystack",
            integration: "local_fixture",
            environment: "test"
          }
        })

      conn, _ ->
        Plug.Conn.send_resp(conn, 409, "")
    end

    HostedCheckoutReceiver.with_bound_receiver(receiver, fn listener, tag ->
      with_endpoint(listener, publisher, fn origin ->
        interact(Map.put(input, :origin, origin), Map.put(state, :tag, tag))
      end)
    end)
  end

  defp browser_input(locale, credentials, foreign_credentials, amount) do
    {:ok, copy} = NewYouWeb.AssessmentJourneyCopy.fetch(locale)

    status_messages =
      for key <-
            ~w(commerce.payment.reason.verified commerce.entitlement.assessment.available commerce.entitlement.plan.held) do
        {:ok, message} = NewYouWeb.CheckoutCopy.fetch(key, locale)
        message
      end

    %{
      locale: locale,
      payer: credentials,
      foreign: foreign_credentials,
      unavailable: copy.unavailable,
      saved: copy.saved,
      status_messages: status_messages,
      amount: NewYouWeb.CheckoutCopy.amount(amount, locale)
    }
  end

  defp customer(locale) do
    request = P805.request(%{preferred_language: String.to_existing_atom(locale)})
    assert {:ok, registration} = Identity.register(request)
    assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
    assert :ok = SyntheticSuppression.register(credentials)

    {%{account_id: registration.account_id, credentials: credentials},
     Map.take(request, [:email, :password])}
  end

  defmodule StrictOriginEndpoint do
    @moduledoc false
    import Plug.Conn

    def init(owner), do: owner

    def allowed?(conn, port) do
      local?(conn, port) and not forwarded?(conn) and origin_allowed?(conn, port)
    end

    defp local?(conn, port),
      do:
        is_integer(port) and conn.scheme == :http and
          conn.host == "localhost" and conn.remote_ip == {127, 0, 0, 1} and conn.port == port

    defp forwarded?(conn),
      do:
        Enum.any?(conn.req_headers, fn {name, _} ->
          name == "forwarded" or String.starts_with?(name, "x-forwarded-")
        end)

    defp origin_allowed?(conn, port) do
      expected = "http://localhost:#{port}"
      origins = get_req_header(conn, "origin")

      websocket? =
        conn.request_path == "/live/websocket" or
          Enum.any?(
            get_req_header(conn, "upgrade"),
            &String.contains?(String.downcase(&1), "websocket")
          )

      origins == [expected] or (origins == [] and not websocket?)
    end

    def call(conn, owner) do
      port =
        try do
          Agent.get(owner, & &1, 1_000)
        catch
          :exit, _ -> nil
        end

      if allowed?(conn, port) and get_peer_data(conn).address == {127, 0, 0, 1} do
        NewYouWeb.Endpoint.call(conn, NewYouWeb.Endpoint.init([]))
      else
        conn |> send_resp(403, "") |> halt()
      end
    end
  end

  defp with_endpoint(listener, publisher, run) do
    keys = [
      :fp001_development_entry,
      :s2_checkout_fixture_listener,
      :synthetic_participant_assessment_publisher
    ]

    previous = Map.new(keys, &{&1, Application.fetch_env(:new_you, &1)})
    endpoint_config = Application.fetch_env!(:new_you, Endpoint)
    initial_origin = Endpoint.config(:check_origin)
    assert initial_origin != false
    {:ok, origin_owner} = Agent.start_link(fn -> nil end)

    try do
      :ok = Sandbox.mode(Repo, {:shared, self()})

      {:ok, server} =
        Bandit.start_link(
          plug: {StrictOriginEndpoint, origin_owner},
          ip: {127, 0, 0, 1},
          port: 0,
          startup_log: false
        )

      try do
        {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(server)
        origin = "http://localhost:#{port}"
        :ok = Agent.update(origin_owner, fn nil -> port end)
        Application.put_env(:new_you, :fp001_development_entry, true)
        Application.put_env(:new_you, :s2_checkout_fixture_listener, listener)
        Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
        run.(origin)
      after
        Supervisor.stop(server)
        assert not Process.alive?(server)
      end
    after
      Agent.stop(origin_owner)
      :ok = Sandbox.mode(Repo, :manual)

      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:new_you, key, value)
        {key, :error} -> Application.delete_env(:new_you, key)
      end)

      assert Application.fetch_env!(:new_you, Endpoint) == endpoint_config
      assert Endpoint.config(:check_origin) == initial_origin
    end
  end

  defp rows(resource, :purchase_id, id),
    do: resource |> Ash.Query.filter(purchase_id == ^id) |> Ash.read!(authorize?: false)

  defp rows(resource, :recipient_id, id),
    do: resource |> Ash.Query.filter(recipient_id == ^id) |> Ash.read!(authorize?: false)

  defp rows(resource, :operation_id, id),
    do: resource |> Ash.Query.filter(operation_id == ^id) |> Ash.read!(authorize?: false)

  defp step(:operation, uuid, s) do
    assert Process.get({P805, :fixture_checked_out}) == true
    guardian = Process.get({P805, :guardian})
    assert is_pid(guardian) and Process.alive?(guardian)
    assert rows(Purchase, :operation_id, uuid) == []
    assert rows(PurchaseQuote, :operation_id, uuid) == []
    refute uuid in P805.fixture_status().operations
    P805.track_operation(uuid)
    assert uuid in P805.fixture_status().operations
    Map.put(s, :operation, uuid)
  end

  defp step("handoff", nil, s) do
    {purchase, accepted, quote} = checkout_snapshot(s)
    {payment, consequence, qualified, reference} = verify_and_deliver(s, purchase, accepted)
    delivered_rights(s, purchase, quote, payment, consequence, qualified, reference)
  end

  defp step("denied", nil, s) do
    assert {:error, :unavailable} =
             Temperament.start_participant_assessment(
               s.payer.credentials,
               s.locale,
               Ecto.UUID.generate()
             )

    assert rows(Temperament.Attempt, :recipient_id, s.payer.account_id) == []
    assert Ash.get!(PlanRight, s.credit.id, authorize?: false) == s.credit

    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: s.payer.account_id})
             )

    s
  end

  defp step("started", nil, s) do
    assert {:ok, screen} =
             Temperament.participant_assessment(s.payer.credentials, s.locale, :screen)

    assert screen.binding == s.binding and screen.revision == 0 and screen.answers == %{}
    assert [row] = rows(Temperament.Attempt, :recipient_id, s.payer.account_id)

    assert_attempt_binding(s, row, screen)
    assert is_nil(row.claim_id)

    assert Ash.get!(PlanRight, s.credit.id, authorize?: false) == s.credit
    Map.put(s, :started, screen)
  end

  defp step("saved", nil, s) do
    assert {:ok, screen} =
             Temperament.participant_assessment(s.payer.credentials, s.locale, :screen)

    assert screen.binding == s.binding and screen.revision == 1 and
             screen.answers == %{"q1" => "o2"}

    assert screen.id == s.started.id and screen.deadline == s.started.deadline
    assert [row] = rows(Temperament.Attempt, :recipient_id, s.payer.account_id)

    assert_attempt_binding(s, row, screen)
    assert_saved_row(row, screen)

    assert Ash.get!(PlanRight, s.credit.id, authorize?: false) == %{
             s.credit
             | claim_id: row.claim_id
           }

    Map.merge(s, %{saved: screen, row: row})
  end

  defp step("resumed", nil, s) do
    assert {:ok, screen} =
             Temperament.participant_assessment(s.payer.credentials, s.locale, :screen)

    assert screen == s.saved
    assert [s.row] == rows(Temperament.Attempt, :recipient_id, s.payer.account_id)
    s
  end

  defp step("foreign", nil, s) do
    assert {:error, :unavailable} =
             Temperament.start_participant_assessment(
               s.foreign.credentials,
               s.locale,
               Ecto.UUID.generate()
             )

    assert rows(Temperament.Attempt, :recipient_id, s.foreign.account_id) == []
    assert owner_purchases(s.foreign.account_id) == []
    s
  end

  defp step("done", nil, s) do
    assert [s.payment] == rows(VerifiedPayment, :purchase_id, s.purchase.id)
    assert rows(Commerce.FixtureRefund, :purchase_id, s.purchase.id) == []

    expected =
      Enum.map(s.rights, fn right ->
        if right.id == s.credit.id, do: %{right | claim_id: s.row.claim_id}, else: right
      end)

    assert Enum.sort_by(rows(PlanRight, :purchase_id, s.purchase.id), & &1.id) ==
             Enum.sort_by(expected, & &1.id)

    assert [s.row] == rows(Temperament.Attempt, :recipient_id, s.payer.account_id)
    assert Ash.get!(Purchase, s.purchase.id, authorize?: false) == s.purchase
    assert owner_purchases(s.payer.account_id) == [s.purchase.id]
    assert [s.quote] == rows(PurchaseQuote, :operation_id, s.operation)
    assert [s.consequence] == rows(Commerce.PaymentConsequence, :purchase_id, s.purchase.id)
    assert Ash.get!(Commerce.AssessmentAdmission, s.purchase.id, authorize?: false) == s.admission
    assert receipts(s.reference) == s.receipts
    s
  end

  defp assert_attempt_binding(s, row, screen) do
    assert row.id == screen.id and row.purchase_id == s.purchase.id and
             row.right_id == s.credit.id

    assert row.candidate_id == s.binding.id and row.locale == s.locale and
             row.deadline == screen.deadline
  end

  defp assert_saved_row(row, screen) do
    assert row.state == :active and not row.recovery_required and is_binary(row.claim_id)
    assert row.answers == screen.answers and row.revision == screen.revision
  end

  defp checkout_snapshot(s) do
    assert [purchase] = rows(Purchase, :operation_id, s.operation)
    assert purchase.payer_id == s.payer.account_id and purchase.recipient_id == s.payer.account_id
    assert {:ok, accepted} = OfferAdmission.snapshot(s.payer.credentials, purchase.id)
    assert accepted.terms.product == :bundle and to_string(accepted.terms.language) == s.locale
    assert accepted.terms.disclosure_id == NewYouWeb.CheckoutCopy.disclosure_id(:bundle, s.locale)
    assert accepted.terms.amount_minor == s.amount and accepted.attempt_id == purchase.attempt_id
    assert [quote] = rows(PurchaseQuote, :operation_id, s.operation)

    assert quote.id == purchase.quote_id and quote.id == accepted.terms.quote_id and
             quote.state == :accepted

    assert quote.payer_id == s.payer.account_id and quote.recipient_id == s.payer.account_id
    {purchase, accepted, quote}
  end

  defp verify_and_deliver(s, purchase, accepted) do
    tag = s.tag
    assert_receive {^tag, "POST", "/transaction/initialize", _, fields}, 5_000
    assert fields["amount"] == s.amount
    refute_receive {^tag, "POST", "/transaction/initialize", _, _}, 0
    reference = fields["reference"]
    dispatch = Ash.get!(Commerce.HostedDispatch, accepted.attempt_id, authorize?: false)

    assert dispatch.reference == reference and
             dispatch.source_digest == Commerce.HostedDispatch.source_digest(accepted)

    assert receipts(reference) == []
    assert :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
    path = "/transaction/verify/" <> reference
    assert_receive {^tag, "GET", ^path, _, _}, 5_000
    assert [%{source: :verify, state: :qualified}] = qualified = receipts(reference)
    assert [payment] = rows(VerifiedPayment, :purchase_id, purchase.id)
    assert {:ok, consequence} = Commerce.AssessmentAdmissions.open_credit_consequence(purchase.id)
    assert :ok = Commerce.deliver_fixture_components(consequence)
    {payment, consequence, qualified, reference}
  end

  defp delivered_rights(s, purchase, quote, payment, consequence, qualified, reference) do
    rights = rows(PlanRight, :purchase_id, purchase.id)
    assert Enum.sort(Enum.map(rights, & &1.component)) == [:assessment, :plan]

    assert Enum.all?(
             rights,
             &(&1.recipient_id == s.payer.account_id and &1.payment_id == payment.id and
                 &1.state == :held_unconsumed and is_nil(&1.claim_id))
           )

    credit = Enum.find(rights, &(&1.component == :assessment))
    assert [fulfilled] = rows(Commerce.PaymentConsequence, :purchase_id, purchase.id)

    assert fulfilled.id == consequence and fulfilled.payment_id == payment.id and
             match?(%DateTime{}, fulfilled.fulfilled_at)

    admission = Ash.get!(Commerce.AssessmentAdmission, purchase.id, authorize?: false)

    assert admission.state == :reconciled and admission.recipient_id == s.payer.account_id and
             admission.resolution_id == credit.id

    assert rows(Commerce.FixtureRefund, :purchase_id, purchase.id) == []
    assert owner_purchases(s.payer.account_id) == [purchase.id]

    Map.merge(s, %{
      purchase: purchase,
      credit: credit,
      payment: payment,
      rights: rights,
      quote: quote,
      consequence: fulfilled,
      admission: admission,
      receipts: qualified,
      reference: reference
    })
  end

  defp owner_purchases(id) do
    Purchase
    |> Ash.Query.filter(payer_id == ^id or recipient_id == ^id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  defp receipts(reference) do
    Commerce.HostedPaymentReceipt
    |> Ash.Query.filter(reference == ^reference or requested_reference == ^reference)
    |> Ash.read!(authorize?: false)
  end

  defp short_browser_temp! do
    path = System.fetch_env!("NEWYOU_BROWSER_TMPDIR")
    assert short_temp_path?(path), "stock short browser temp unavailable"
    [_, _, adapter, _, _fd] = String.split(path, "/")
    assert scoped_ancestor?(System.pid(), adapter, 32), "short browser temp custody unavailable"
    short = File.stat!(path)
    backing = File.stat!(System.tmp_dir!())
    assert short.type == :directory and backing.type == :directory

    assert {short.inode, short.major_device, short.minor_device} ==
             {backing.inode, backing.major_device, backing.minor_device},
           "short browser temp backing differs"

    path
  end

  defp scoped_ancestor?(_, _, 0), do: false

  defp scoped_ancestor?(pid, expected, remaining) do
    with {:ok, membership} <- File.read("/proc/#{pid}/cgroup"),
         true <- membership == File.read!("/proc/self/cgroup"),
         {:ok, stat} <- File.read("/proc/#{pid}/stat") do
      if pid == expected do
        true
      else
        parent = stat |> String.split(") ") |> List.last() |> String.split() |> Enum.at(1)
        is_binary(parent) and parent != pid and scoped_ancestor?(parent, expected, remaining - 1)
      end
    else
      _ -> false
    end
  end

  defp profile_root do
    path = Path.join(short_browser_temp!(), "w600-" <> Ecto.UUID.generate())
    File.mkdir!(path)
    File.chmod!(path, 0o700)
    path
  end

  defp profile_absent?(path) do
    scope_members()
    |> Enum.all?(fn pid ->
      case File.read("/proc/#{pid}/cmdline") do
        {:ok, cmdline} -> not String.contains?(cmdline, path)
        {:error, reason} when reason in [:enoent, :esrch] -> true
        _ -> false
      end
    end)
  end

  defp cleanup_profile(path, baseline) do
    assert browser_processes() == baseline and profile_absent?(path)
    assert File.lstat!(path).type == :directory
    File.rm_rf!(path)
    refute File.exists?(path)
  end

  @doc "Prove exact nested fixture owner loss without killing the outer runner."
  def owner_loss do
    assert_focus!()
    NewYou.Proof.FixtureFailure.protect(:worker, &exercise_owner_loss/0)
  end

  defp exercise_owner_loss do
    parent = self()
    ref = make_ref()
    baseline = browser_processes()
    profile = profile_root()

    {owner, owner_monitor} = spawn_monitor(fn -> loss_owner(parent, ref, profile) end)

    try do
      {worker, fixture_ref} =
        receive do
          {^ref, :ready, pid, fixture} ->
            {pid, fixture}

          {^ref, :failed} ->
            assert_receive {:DOWN, ^owner_monitor, :process, ^owner, :normal}, 10_000
            assert wait_fixture(System.monotonic_time(:millisecond) + 8_000)
            cleanup_profile(profile, baseline)
            flunk("owned Chromium startup failed after scoped cleanup")
        after
          25_000 -> flunk("owned Chromium did not reach ready")
        end

      %{reference: ^fixture_ref, owner: ^owner, ports: ports} = P805.fixture_status()
      assert map_size(ports) == 1
      [{port, pid}] = Map.to_list(ports)
      assert browser_processes() != baseline
      worker_monitor = Process.monitor(worker)
      Process.exit(owner, :kill)
      assert_receive {:DOWN, ^owner_monitor, :process, ^owner, :killed}, 2_000
      assert_receive {:DOWN, ^worker_monitor, :process, ^worker, :normal}, 7_000
      assert P815Port.external_stopped?(pid) and is_nil(Port.info(port))
      assert wait_fixture(System.monotonic_time(:millisecond) + 8_000)
      cleanup_profile(profile, baseline)
    after
      if Process.alive?(owner), do: Process.exit(owner, :kill)
      # Unknown cleanup stays charged; never reset or manually clear it.
    end
  end

  defp loss_owner(parent, ref, profile) do
    P805.with_credential_fixture(fn ->
      owner = self()
      guardian = Process.get({P805, :guardian})
      deadline = System.monotonic_time(:millisecond) + @timeout

      {worker, _} =
        start_worker(owner, ref, guardian, deadline, %{mode: "loss", profile: profile})

      await_loss_marker(parent, ref, worker)
    end)
  end

  defp await_loss_marker(parent, ref, worker) do
    receive do
      {^ref, :terminal, {:failed, diagnostic}} ->
        record_failure(diagnostic)
        send(parent, {ref, :failed})

      {^ref, :frame, "ready"} ->
        send(parent, {ref, :ready, worker, P805.fixture_status().reference})
        receive do: ({^ref, :unexpected} -> flunk("owner-loss control did not interrupt"))
    after
      20_000 -> flunk("owned Chrome did not start")
    end
  end

  defp wait_fixture(deadline) do
    cond do
      P805.fixture_status() == :available ->
        true

      remaining(deadline) == 0 ->
        false

      true ->
        Process.sleep(25)
        wait_fixture(deadline)
    end
  end

  defp scope_members do
    scope = scope!()

    paths = [
      "/sys/fs/cgroup#{scope}/cgroup.procs"
      | Path.wildcard("/sys/fs/cgroup#{scope}/**/cgroup.procs")
    ]

    paths
    |> Enum.uniq()
    |> Enum.flat_map(&(File.read!(&1) |> String.split()))
    |> Enum.uniq()
  end

  defp browser_processes, do: scope_members() |> Enum.reduce(%{}, &add_browser_process/2)

  defp add_browser_process(pid, acc) do
    case File.read("/proc/#{pid}/cmdline") do
      {:ok, cmdline} ->
        if String.contains?(cmdline, ["google-chrome", "/chrome", "chrome_crashpad", "/chromium"]),
           do: Map.put(acc, pid, process_identity(pid)),
           else: acc

      {:error, reason} when reason in [:enoent, :esrch] ->
        acc

      _ ->
        raise "owned browser process inventory unavailable"
    end
  end

  defp process_identity(pid) do
    case File.read("/proc/#{pid}/stat") do
      {:ok, stat} ->
        stat |> String.split(") ") |> List.last() |> String.split() |> Enum.at(19)

      {:error, reason} when reason in [:enoent, :esrch] ->
        nil
    end
  end

  defp interact(data, state) do
    owner = self()
    ref = make_ref()
    deadline = System.monotonic_time(:millisecond) + @timeout
    guardian = Process.get({P805, :guardian})
    assert Process.get({P805, :fixture_checked_out}) == true and is_pid(guardian)
    baseline = browser_processes()
    profile = profile_root()

    {worker, monitor} =
      start_worker(owner, ref, guardian, deadline, Map.put(data, :profile, profile))

    try do
      await_frames(worker, monitor, ref, deadline, :operation, state)
    after
      if Process.alive?(worker) do
        send(worker, {ref, :cancel})

        receive do
          {:DOWN, ^monitor, :process, ^worker, _} -> :ok
        after
          3_000 -> flunk("owned browser cleanup unconfirmed")
        end
      end

      cleanup_profile(profile, baseline)
    end
  end

  defp start_worker(owner, ref, guardian, deadline, data) do
    {worker, monitor} =
      spawn_monitor(fn ->
        NewYou.Proof.FixtureFailure.protect(:worker, fn ->
          worker(owner, ref, guardian, deadline, data)
        end)
      end)

    assert :ok = P805.register_cleanup_worker(worker)
    send(worker, {ref, :start})
    {worker, monitor}
  end

  defp await_frames(worker, monitor, ref, deadline, phase, state) do
    receive do
      {^ref, :frame, frame} when is_binary(frame) and byte_size(frame) <= @max_frame ->
        assert System.monotonic_time(:millisecond) < deadline
        assert {:ok, next, value} = transition(phase, frame)
        updated = step(phase, value, state)
        send(worker, {ref, :ack})
        await_frames(worker, monitor, ref, deadline, next, updated)

      {^ref, :terminal, :clean} when phase == :complete ->
        assert_receive {:DOWN, ^monitor, :process, ^worker, :normal}, 2_000

      {^ref, :terminal, {:failed, diagnostic}} ->
        assert_receive {:DOWN, ^monitor, :process, ^worker, :normal}, 2_000
        record_failure(diagnostic)
        flunk("fixed browser proof failed after scoped cleanup")

      {:DOWN, ^monitor, :process, ^worker, _} ->
        flunk("browser terminated before verified completion")
    after
      remaining(deadline) -> flunk("browser proof deadline")
    end
  end

  defp record_failure({category, count, cleanup}) do
    IO.puts(
      "W600 browser failure stage=#{category} frames=#{count} child=#{cleanup} owned_cleanup=confirmed"
    )
  end

  defp remaining(deadline), do: max(0, deadline - System.monotonic_time(:millisecond))

  def scope! do
    ["0::" <> value] = File.read!("/proc/self/cgroup") |> String.split("\n", trim: true)
    value
  end

  defp worker(owner, ref, guardian, deadline, data) do
    owner_monitor = Process.monitor(owner)

    receive do
      {^ref, :start} ->
        launch(owner, owner_monitor, ref, guardian, deadline, data)

      {:DOWN, ^owner_monitor, :process, ^owner, _} ->
        :ok
    after
      remaining(deadline) -> exit(:startup_deadline)
    end
  end

  defp launch(owner, monitor, ref, guardian, deadline, data) do
    shell = System.find_executable("sh")
    node = System.find_executable("node")
    script = Path.expand("test/assets/same_customer_browser.mjs")

    baseline = browser_processes()
    temp = short_browser_temp!()
    true = Path.dirname(data.profile) == temp

    opts = [
      :binary,
      :exit_status,
      :stderr_to_stdout,
      {:line, @max_frame},
      env: child_environment(Map.put(System.get_env(), "TMPDIR", temp)),
      args: [
        "-c",
        "printf 'GROUP:%s\\n' \"$$\"; IFS= read -r go || exit 125; [ \"$go\" = GO ] || exit 125; printf 'READY\\n'; exec \"$@\"",
        "browser",
        node,
        script
      ]
    ]

    {:ok, port} = P805.open_restart_port(guardian, shell, opts)
    {:os_pid, pid} = Port.info(port, :os_pid)
    identity = process_identity(Integer.to_string(pid))
    true = is_binary(identity)
    Process.put({__MODULE__, :owned_members}, %{Integer.to_string(pid) => identity})

    result =
      try do
        receive do
          {^port, {:data, {:eol, "GROUP:" <> group}}} ->
            true = group == Integer.to_string(pid)
            {pgid, 0} = System.cmd("ps", ["-o", "pgid=", "-p", group])
            true = String.trim(pgid) == group
            true = File.read!("/proc/#{pid}/cgroup") == File.read!("/proc/self/cgroup")
            Process.put({__MODULE__, :owned_group}, pid)
            observe_group!(pid)
            true = remaining(deadline) > 0
            true = Port.command(port, "GO\n")

            receive do
              {^port, {:data, {:eol, "READY"}}} ->
                true = remaining(deadline) > 0
                true = Port.command(port, Jason.encode!(data) <> "\n")
                relay(port, owner, monitor, ref, deadline, pid, 0)

              {:DOWN, ^monitor, :process, ^owner, _} ->
                :ok

              {^port, _} ->
                exit(:invalid_startup)
            after
              remaining(deadline) -> exit(:startup_deadline)
            end

          {:DOWN, ^monitor, :process, ^owner, _} ->
            :ok
        after
          remaining(deadline) -> exit(:startup_deadline)
        end
      catch
        _, _ ->
          {:failed,
           {:launcher_protocol, Process.get({__MODULE__, :frame_count}, 0),
            :child_cleanup_not_flagged}}
      end

    if match?({:failed, _}, result) do
      {:failed, {category, count, child}} = result
      IO.puts("W600 browser terminal stage=#{category} frames=#{count} child=#{child}")
    end

    try do
      stop_owned(port, pid, Process.delete({__MODULE__, :owned_group}) == pid)

      unless browser_processes() == baseline and profile_absent?(data.profile),
        do: exit(:cleanup_unconfirmed)
    catch
      _, _ ->
        IO.puts(
          "W600 owned_cleanup=unconfirmed frames=#{Process.get({__MODULE__, :frame_count}, 0)}"
        )

        exit(:cleanup_unconfirmed)
    end

    if Process.alive?(owner), do: send(owner, {ref, :terminal, result})
  end

  defp relay(port, owner, monitor, ref, deadline, pid, count) do
    Process.put({__MODULE__, :frame_count}, count)

    receive do
      {^port, {:data, {:eol, frame}}} when count < 8 and byte_size(frame) <= @max_frame ->
        true = frame_allowed?(frame, count, System.monotonic_time(:millisecond), deadline)
        observe_group!(pid)
        send(owner, {ref, :frame, frame})
        started = System.monotonic_time(:millisecond)

        receive do
          {^ref, :ack} ->
            true = ack_allowed?(System.monotonic_time(:millisecond), deadline, started)
            true = Port.command(port, "ACK\n")
            relay(port, owner, monitor, ref, deadline, pid, count + 1)

          {^ref, :cancel} ->
            exit(:cancelled)

          {:DOWN, ^monitor, :process, ^owner, _} ->
            :ok
        after
          min(remaining(deadline), 15_000) -> exit(:ack_deadline)
        end

      {^port, {:exit_status, code}} ->
        if terminal_allowed?(
             :complete,
             count,
             code,
             System.monotonic_time(:millisecond),
             deadline
           ),
           do: :clean,
           else: {:failed, failure_category(code, count)}

      {^port, _} ->
        exit(:invalid_browser_protocol)

      {^ref, :cancel} ->
        {:failed, {:cancelled, count, :child_cleanup_not_flagged}}

      {:DOWN, ^monitor, :process, ^owner, _} ->
        :owner_lost
    after
      remaining(deadline) -> exit(:browser_deadline)
    end
  end

  defp group_members(pid) do
    {output, 0} = System.cmd("ps", ["-eo", "pid=,pgid="])
    group = Integer.to_string(pid)

    output
    |> String.split("\n", trim: true)
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(line) do
        [member, ^group] -> add_group_member(member, acc)
        _ -> acc
      end
    end)
  end

  defp add_group_member(member, acc) do
    case {process_identity(member), File.read("/proc/#{member}/cgroup")} do
      {identity, {:ok, scope}} when is_binary(identity) ->
        true = scope == File.read!("/proc/self/cgroup")
        Map.put(acc, member, identity)

      {nil, _} ->
        acc

      {_, {:error, reason}} when reason in [:enoent, :esrch] ->
        acc
    end
  end

  defp observe_group!(pid) do
    current = group_members(pid)
    known = Process.get({__MODULE__, :owned_members}, %{})
    true = Enum.any?(current, fn {member, identity} -> known[member] == identity end)
    Process.put({__MODULE__, :owned_members}, Map.merge(known, current))
    :ok
  end

  defp signal_owned(port, pid, group?, signal) do
    if group? do
      current = group_members(pid)
      known = Process.get({__MODULE__, :owned_members}, %{})
      gone? = map_size(current) == 0 and P815Port.external_stopped?(pid)

      case cleanup_authority(current, known, gone?) do
        :gone ->
          :ok

        :wait ->
          await_gone_without_signal(pid)

        :signal ->
          Process.put({__MODULE__, :owned_members}, Map.merge(known, current))
          System.cmd("kill", ["-s", signal, "--", "-#{pid}"], stderr_to_stdout: true)

        :unconfirmed ->
          exit(:cleanup_unconfirmed)
      end
    else
      signal_direct(port, pid, signal)
    end
  end

  defp signal_direct(port, pid, signal) do
    member = Integer.to_string(pid)
    known = Process.get({__MODULE__, :owned_members})
    identity = process_identity(member)

    cond do
      is_nil(identity) and P815Port.external_stopped?(pid) ->
        :ok

      is_nil(identity) ->
        await_gone_without_signal(pid)

      direct_pid_owned?(port, pid, identity, known[member]) ->
        System.cmd("kill", ["-s", signal, "--", member], stderr_to_stdout: true)

      true ->
        exit(:cleanup_unconfirmed)
    end
  end

  defp direct_pid_owned?(port, pid, identity, known) do
    with true <- Port.info(port, :os_pid) == {:os_pid, pid},
         true <- is_binary(identity) and identity == known,
         {:ok, scope} <- File.read("/proc/self/cgroup"),
         {:ok, ^scope} <- File.read("/proc/#{pid}/cgroup") do
      true
    else
      _ -> false
    end
  end

  defp await_gone_without_signal(pid) do
    unless wait_stopped(pid, 20), do: exit(:cleanup_unconfirmed)
  end

  defp stop_owned(port, pid, group?) do
    unless P815Port.external_stopped?(pid) do
      signal_owned(port, pid, group?, "TERM")
      unless wait_stopped(pid, 20), do: signal_owned(port, pid, group?, "KILL")
    end

    unless wait_stopped(pid, 40), do: exit(:cleanup_unconfirmed)
    if Port.info(port), do: Port.close(port)
    true = is_nil(Port.info(port))
  end

  defp wait_stopped(pid, 0), do: P815Port.external_stopped?(pid)

  defp wait_stopped(pid, attempts) do
    if P815Port.external_stopped?(pid),
      do: true,
      else:
        (
          Process.sleep(50)
          wait_stopped(pid, attempts - 1)
        )
  end
end
