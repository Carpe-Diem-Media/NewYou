Code.require_file("well292_list.exs", __DIR__)

defmodule NewYou.Proof.DevelopmentCheckout do
  @moduledoc false

  alias NewYou.Commerce.{
    HostedCheckout,
    HostedDispatch,
    HostedPaymentEvidence,
    OfferAdmission,
    OfferCatalogue,
    PaymentRecoveryMetrics,
    PaystackCheckout,
    PaystackCampaignTransport,
    PaystackTestIntegration,
    PaystackVerifyGate
  }

  alias NewYou.{Commerce, Entitlements, Identity, Privacy, Repo}
  require Ash.Query

  @host ~c"api.paystack.co"
  @scope %{provider: :paystack, integration: :voelgoedwinkel, environment: :test, channel: :card}
  @verify_denial_canary "verify-denial-private-canary"
  @checkout_url "https://checkout.paystack.com/dev-proof-canary"
  @signing_key "whsec_offline_dev_proof_canary"
  @webhook_integration "123"
  @webhook_integration_env "NEW_YOU_PAYSTACK_TEST_WEBHOOK_INTEGRATION_ID"
  @transaction 18_446_744_073_709_551_615
  @backfill_version 20_261_129_140_000
  @backfill NewYou.Repo.Migrations.ScheduleLegacyPaystackTestClaims
  @verify_gate_migration NewYou.Repo.Migrations.Well191PaystackVerifyGate
  @verify_gate_version 20_261_129_210_504
  @diagnostic_migrations [
    {20_261_130_071_751, NewYou.Repo.Migrations.Well224PaystackFailureEvidence,
     "priv/repo/migrations/20261130071751_well224_paystack_failure_evidence.exs"},
    {20_261_130_071_928, NewYou.Repo.Migrations.Well224InitializeFailure,
     "priv/repo/migrations/20261130071928_well224_initialize_failure.exs"},
    {20_261_130_084_448, NewYou.Repo.Migrations.Well224LatestVerifyReason,
     "priv/repo/migrations/20261130084448_well224_latest_verify_reason.exs"}
  ]
  @verify_scheduler NewYou.Commerce.Schedulers.VerifyPaystackTestReference
  @verify_worker NewYou.Commerce.Workers.VerifyPaystackTestReference
  @webhook_authorization "offline_success_webhook_authorization_canary"
  @verify_authorization "offline_success_verify_authorization_canary"
  @initialize_failure_event [:new_you, :commerce, :hosted_checkout, :initialize_diagnostic]

  def run(directory, group \\ "full")
      when group in ["full", "fast", "worker", "postgres", "repo-exit"] do
    boot!()

    :ok = :inet_db.set_lookup([:file])
    :ok = :inet_db.add_host({127, 0, 0, 1}, [@host])
    {:ok, {127, 0, 0, 1}} = :inet.getaddr(@host, :inet)
    {:error, _} = :inet.getaddr(@host, :inet6)

    server = NewYou.Proof.PaystackReceiver.start(directory, __MODULE__)

    try do
      if group == "worker" do
        NewYou.Proof.ListCompatibility.run(directory)
      else
        :ok = :public_key.cacerts_load(String.to_charlist(Path.join(directory, "receiver.pem")))
      end

      prove_checkouts(group)
      prove_dispute_transport_closed(directory)
    after
      Supervisor.stop(server)
    end

    IO.puts("WELL-190 DEV purchase, committed dispatch and encrypted recovery passed")
  end

  defp boot! do
    :dev = Mix.env()
    "true" = System.fetch_env!("GITHUB_ACTIONS")
    marker = System.fetch_env!("P815_JOB_DATABASE")
    true = byte_size(marker) > 0

    # Use the DEV build and its ordinary pool against this job's disposable database.
    repo = Application.fetch_env!(:new_you, Repo)

    Application.put_env(
      :new_you,
      Repo,
      Keyword.merge(repo, NewYou.LocalConfig.repo(:test) ++ [log: false])
    )

    oban = Application.fetch_env!(:new_you, Oban)
    Application.put_env(:new_you, Oban, Keyword.put(oban, :testing, :manual))
    Application.put_env(:tidewave, :project_name, "new_you")
    Application.put_env(:new_you, :identity_registration_expiry_enabled, false)
    Application.put_env(:new_you, :identity_token_signing_secret, :crypto.strong_rand_bytes(48))

    Application.put_env(:new_you, :identity_registration_binding_keys, %{
      active_version: "dev-checkout-proof",
      keys: %{"dev-checkout-proof" => :crypto.strong_rand_bytes(32)}
    })

    Application.put_env(:new_you, :communications_keyring, %{
      active: "dev-checkout-proof",
      keys: %{"dev-checkout-proof" => :crypto.strong_rand_bytes(32)}
    })

    {:ok, _} = Application.ensure_all_started(:new_you)

    DBConnection.ConnectionPool = Keyword.get(Repo.config(), :pool, DBConnection.ConnectionPool)

    %{rows: [["new_you_test", "new_you_test", ^marker]]} =
      Repo.query!("SELECT current_database(), current_user, current_setting('newyou.p815_job')")
  end

  defp prove_checkouts(group) do
    approved_plan = %{
      offer_id: Ecto.UUID.generate(),
      approval_id: Ecto.UUID.generate(),
      disclosure_en_id: Ecto.UUID.generate(),
      disclosure_af_id: Ecto.UUID.generate()
    }

    if group in ["full", "fast"] do
      timed(:diagnostic_migration, fn -> prove_diagnostic_migration_roundtrip() end)
      prove_fast_before_recovery(approved_plan)
    end

    if group in ["full", "worker"] do
      timed(:verify_worker_exit, fn -> prove_checkout(:verify_worker_exit, approved_plan) end)
    end

    prove_recovery_checkouts(group, approved_plan)

    if group in ["full", "fast"] do
      # Keep the unresolved Initialize fixture out of the real cron runs.
      timed(:initialize_failure, fn -> prove_checkout(:initialize_failure, approved_plan) end)

      timed(:initialize_write_failure, fn ->
        prove_checkout(:initialize_write_failure, approved_plan)
      end)
    end
  end

  defp prove_recovery_checkouts(group, approved_plan) do
    scenarios =
      case group do
        "full" -> [:unattended_recovery, :unexpected_repo_exit]
        "postgres" -> [:unattended_recovery]
        "repo-exit" -> [:unexpected_repo_exit]
        _ -> []
      end

    if scenarios != [] do
      with_normal_oban(fn -> Enum.each(scenarios, &prove_timed_checkout(&1, approved_plan)) end)
    end
  end

  defp prove_timed_checkout(scenario, approved_plan) do
    timed(scenario, fn -> prove_checkout(scenario, approved_plan) end)
  end

  defp timed(name, proof) do
    started = System.monotonic_time(:millisecond)
    result = proof.()
    elapsed = System.monotonic_time(:millisecond) - started
    IO.puts("WELL226_SCENARIO #{name} #{elapsed}")
    result
  end

  defp prove_fast_before_recovery(approved_plan) do
    paid_attempt = timed(:exhausted, fn -> prove_checkout(:exhausted, approved_plan) end)

    # Exercise the stored layout of a payment qualified before its first Verify.
    %{num_rows: 1} =
      Repo.query!(
        "UPDATE commerce_hosted_dispatches SET verify_round = 0 WHERE attempt_id = $1 AND verify_after IS NULL",
        [Ecto.UUID.dump!(paid_attempt)],
        log: false
      )

    timed(:legacy, fn -> prove_checkout(:legacy, approved_plan) end)

    %{verify_round: 0, verify_after: nil} =
      Ash.get!(HostedDispatch, paid_attempt, authorize?: false)

    for scenario <- [
          :webhook_commit_failure,
          :webhook_first,
          :concurrent_confirmation,
          :restart_recovery,
          :temporary_verify_failures
        ] do
      timed(scenario, fn -> prove_checkout(scenario, approved_plan) end)
    end

    timed(:shared_verify_cooldown, fn ->
      prove_shared_verify_cooldown(approved_plan)
      prove_checkout(:checkout_outage, approved_plan)
    end)

    timed(:provider_identity_and_schema, fn ->
      prove_provider_identity_and_schema(approved_plan)
    end)

    timed(:failure_evidence, fn -> prove_checkout(:failure_evidence, approved_plan) end)
  end

  defp prove_diagnostic_migration_roundtrip do
    for {version, migration, path} <- Enum.reverse(@diagnostic_migrations) do
      Code.require_file(path)
      :ok = Ecto.Migrator.down(Repo, version, migration, log: false)
    end

    for {version, migration, _} <- @diagnostic_migrations do
      :ok = Ecto.Migrator.up(Repo, version, migration, log: false)
    end
  end

  defp assert_diagnostic_rollback_denied(index, message) do
    {version, migration, _} = Enum.at(@diagnostic_migrations, index)

    try do
      Ecto.Migrator.down(Repo, version, migration, log: false)
      raise "rollback removed retained diagnostics"
    rescue
      error in Postgrex.Error -> %{message: ^message} = error.postgres
    end
  end

  defp prove_provider_identity_and_schema(approved_plan) do
    {first, first_reference} = prove_checkout(:provider_identity_first, approved_plan)
    {second, second_reference} = prove_checkout(:provider_identity_second, approved_plan)
    true = first.recipient_id != second.recipient_id

    %{email: other_email} =
      Ash.get!(NewYou.Identity.Account, second.recipient_id, authorize?: false)

    same_customer = %{
      id: 701,
      email: to_string(other_email),
      customer_code: "provider-only-customer"
    }

    first_data = %{payment_data(first_reference) | id: transaction_id(:provider_identity_first)}

    second_data = %{
      payment_data(second_reference)
      | id: transaction_id(:provider_identity_second)
    }

    prove_schema_evolution(first, first_reference, first_data)

    first_payment = Map.merge(first_data, %{customer: same_customer, new_optional_field: nil})
    %{id: receipt_id} = qualify_webhook(first_payment, :qualified, :applied)

    # The privileged read in qualify_webhook/3 found this exact receipt.
    # Ash filters it out of the anonymous read.
    {:ok, nil} =
      Ash.get(NewYou.Commerce.HostedPaymentReceipt, receipt_id,
        authorize?: true,
        not_found_error?: false
      )

    first_right = deliver_to_accepted_recipient(first)

    changed_customer = %{same_customer | id: 702, email: "changed-provider@example.test"}
    qualify_webhook(%{first_payment | customer: changed_customer}, :qualified, :replayed)

    %{recipient_id: first_recipient} =
      Ash.get!(Entitlements.PlanRight, first_right, authorize?: false)

    true = first_recipient == first.recipient_id

    qualify_webhook(
      %{first_payment | id: transaction_id(:provider_identity_second)},
      :quarantined,
      :payment_conflict
    )

    duplicated_transaction =
      Map.put(%{first_data | reference: second_reference}, :customer, same_customer)

    qualify_webhook(duplicated_transaction, :quarantined, :payment_conflict)
    [1, 0, 0, 0, 0] = webhook_counts(second, second_reference)

    qualify_webhook(Map.put(second_data, :customer, same_customer), :qualified, :applied)
    second_right = deliver_to_accepted_recipient(second)
    true = first_right != second_right
    [_, 1, 1, 1, 0] = webhook_counts(first, first_reference)
    [2, 1, 1, 1, 0] = webhook_counts(second, second_reference)
    assert_provider_value_absent_from_database(same_customer.customer_code)
    assert_provider_value_absent_from_database(changed_customer.email)
    assert_quiet()

    right_before_dispute = Ash.get!(Entitlements.PlanRight, first_right, authorize?: false)
    dispute_jobs_before = paystack_dispute_job_count()

    dispute_data = %{
      "id" => 739_001,
      "status" => "pending",
      "domain" => "test",
      "transaction" => %{
        "id" => Integer.to_string(first_data.id),
        "reference" => first_reference,
        "amount" => first_data.amount,
        "currency" => first_data.currency,
        "domain" => "test"
      }
    }

    {dispute_raw, dispute_signature} =
      sign_payment_data(dispute_data, "charge.dispute.create")

    400 = post_webhook(dispute_raw, dispute_signature)
    dispute_digest = :crypto.hash(:sha256, dispute_raw)

    [] =
      NewYou.Commerce.PaystackDisputeReceipt
      |> Ash.Query.filter(digest == ^dispute_digest)
      |> Ash.read!(authorize?: false)

    [] =
      NewYou.Commerce.PaystackDisputeCase
      |> Ash.Query.filter(dispute_id == "739001")
      |> Ash.read!(authorize?: false)

    ^right_before_dispute = Ash.get!(Entitlements.PlanRight, first_right, authorize?: false)
    ^dispute_jobs_before = paystack_dispute_job_count()

    IO.puts(
      "DEV provider customer and transaction collisions preserved accepted purchase ownership"
    )

    IO.puts("DEV signed dispute events returned HTTP 400 without a receipt, case, effect or job")
  end

  defp prove_dispute_transport_closed(directory) do
    root = Path.join(directory, "dispute-transport-denied")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    previous_binding = Application.get_env(:new_you, :campaign_binding)
    previous_scope = System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE")

    try do
      Application.put_env(:new_you, :campaign_binding, %{
        ledger_directory: root,
        expires_at: System.system_time(:second) + 60
      })

      System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE", "739001:1")

      request = Req.new(method: :get, url: "https://api.paystack.co/dispute/739001")

      {:error, :campaign_budget_unavailable} =
        PaystackCampaignTransport.attach_dispute_read(request, 1)

      [] = File.ls!(root)
      IO.puts("DEV dispute reads remained denied without reserving a legacy campaign slot")
    after
      if is_nil(previous_binding),
        do: Application.delete_env(:new_you, :campaign_binding),
        else: Application.put_env(:new_you, :campaign_binding, previous_binding)

      if is_nil(previous_scope),
        do: System.delete_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE"),
        else: System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE", previous_scope)

      File.rm_rf!(root)
    end
  end

  defp prove_schema_evolution(accepted, reference, data) do
    %{verify_after: due, verify_round: round, claim_id: claim} =
      Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    true = not is_nil(due)
    {unknown, signature} = sign_payment_data(data, "charge.future_unsupported_event")
    200 = post_webhook(unknown, signature)
    [[receipt_id]] = webhook_receipt_by_digest(unknown)
    200 = post_webhook(unknown, signature)
    [[^receipt_id]] = webhook_receipt_by_digest(unknown)
    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

    %{
      state: :quarantined,
      classification: :unknown,
      reference: ^reference,
      transaction_id: nil,
      amount_minor: nil,
      currency: nil
    } = Ash.get!(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false)

    %{verify_after: ^due, verify_round: ^round, claim_id: ^claim} =
      Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    [1, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_quiet()

    for event <- ["refund.future_unsupported_event", "charge.dispute.create"] do
      {unsupported, signature} = sign_payment_data(data, event)
      400 = post_webhook(unsupported, signature)
      [] = webhook_receipt_by_digest(unsupported)
    end

    for insufficient <- [
          %{data | status: "unknown_future_status"},
          Map.delete(data, :amount),
          Map.delete(data, :reference),
          Map.delete(data, :requested_amount),
          %{data | requested_amount: nil}
        ] do
      qualify_webhook(insufficient, :quarantined, :unknown)
    end

    System.put_env("NEWYOU_DEV_PROOF_TRANSACTION", Integer.to_string(data.id))
    System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", "missing_requested_amount")

    try do
      make_verify_due(accepted.attempt_id)
      perform_due_verify(accepted.attempt_id)
      assert_verify_seen(reference)
    after
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
    end

    %{rows: [[1]]} =
      Repo.query!(
        """
        SELECT count(*) FROM commerce_hosted_payment_receipts
        WHERE requested_reference = $1 AND source = 'verify' AND state = 'quarantined'
          AND classification = 'unknown'
        """,
        [reference],
        log: false
      )

    [_, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_quiet()
    IO.puts("DEV unknown charge receipt retained minimally without payment or Verify changes")
  end

  defp qualify_webhook(data, state, classification) do
    {raw, signature} = sign_payment_data(data)
    200 = post_webhook(raw, signature)
    [[receipt_id]] = webhook_receipt_by_digest(raw)
    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

    %{state: ^state, classification: ^classification} =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false)
  end

  defp webhook_receipt_by_digest(raw) do
    Repo.query!(
      "SELECT id::text FROM commerce_hosted_payment_receipts WHERE source = 'webhook' AND digest = $1",
      [:crypto.hash(:sha256, raw)],
      log: false
    ).rows
  end

  defp deliver_to_accepted_recipient(accepted) do
    %{purchase_id: purchase, recipient_id: recipient} = accepted
    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(purchase)

    {:ok, %{id: right, recipient_id: ^recipient, purchase_id: ^purchase, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    right
  end

  defp prove_shared_verify_cooldown(approved_plan) do
    {first, first_reference} = prove_checkout(:cooldown_first, approved_plan)
    {second, second_reference} = prove_checkout(:cooldown_second, approved_plan)

    backlog =
      for scenario <- [:cooldown_third, :cooldown_fourth, :cooldown_fifth] do
        {accepted, reference} = prove_checkout(scenario, approved_plan)
        make_verify_due(accepted.attempt_id)
        {accepted, reference, scenario, 1}
      end

    make_verify_due(first.attempt_id)

    updated = make_verify_due(second.attempt_id)
    second_before = Ash.get!(HostedDispatch, second.attempt_id, authorize?: false)

    different_fields =
      Enum.filter(Map.keys(updated), &(Map.fetch!(updated, &1) != Map.fetch!(second_before, &1)))

    IO.puts("DEV Ash update versus fresh read differs on fields: #{inspect(different_fields)}")

    %{
      reference: ^second_reference,
      claim_id: second_claim,
      verify_round: 0,
      verify_after: second_due,
      provider_capability: second_capability
    } = second_before

    System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", "429")
    System.put_env("NEWYOU_DEV_PROOF_HELD_VERIFY", first_reference)
    before_read = DateTime.utc_now()

    try do
      worker = Task.async(fn -> perform_due_verify(first.attempt_id) end)

      receive do
        {:held_verify, ^first_reference, receiver} ->
          try do
            :ok = HostedPaymentEvidence.verify_due(second.attempt_id)

            for {accepted, reference, _, _} <- backlog do
              :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)

              %{reference: ^reference, verify_round: 0, verify_after: %DateTime{}} =
                Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

              [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
            end

            %{
              reference: ^second_reference,
              claim_id: ^second_claim,
              verify_round: 0,
              verify_after: ^second_due,
              provider_capability: ^second_capability
            } =
              Ash.get!(HostedDispatch, second.attempt_id, authorize?: false)

            assert_quiet()
          after
            send(receiver, {:release_verify, first_reference})
          end
      after
        5_000 -> raise "first Verify never entered the TLS receiver"
      end

      :ok = Task.await(worker, 8_000)
    after
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
      System.delete_env("NEWYOU_DEV_PROOF_HELD_VERIFY")
    end

    after_read = DateTime.utc_now()
    assert_verify_cooldown(before_read, after_read, 3_600)
    [1, 0, 0, 0, 0] = webhook_counts(first, first_reference)
    [0, 0, 0, 0, 0] = webhook_counts(second, second_reference)

    fresh_dev_process("cooldown_verify", second.attempt_id, second_reference, 0)

    for {accepted, reference, _, _} <- backlog do
      %{reference: ^reference, verify_round: 0, verify_after: %DateTime{}} =
        Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

      [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    end

    %{
      reference: ^second_reference,
      claim_id: ^second_claim,
      verify_round: 0,
      verify_after: ^second_due,
      provider_capability: ^second_capability
    } =
      Ash.get!(HostedDispatch, second.attempt_id, authorize?: false)

    assert_quiet()
    assert_verify_cooldown(before_read, after_read, 3_600)
    assert_active_verify_gate_rollback_denied()
    expire_verify_gate()
    prove_verify_cooldown_write_failure(first, second, second_reference)

    drain_started = System.monotonic_time(:millisecond)

    for {accepted, reference, transaction, receipts} <-
          [
            {first, first_reference, :cooldown_first, 2},
            {second, second_reference, :cooldown_second, 1}
          ] ++ backlog do
      System.put_env(
        "NEWYOU_DEV_PROOF_TRANSACTION",
        Integer.to_string(transaction_id(transaction))
      )

      make_verify_due(accepted.attempt_id)
      perform_due_verify(accepted.attempt_id)
      assert_verify_seen(reference)
      {:ok, [consequence]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

      {:ok, %{id: right, state: :held_unconsumed}} =
        Commerce.deliver_plan_payment_consequence(consequence)

      {:ok, %{id: ^right, state: :held_unconsumed}} =
        Commerce.deliver_plan_payment_consequence(consequence)

      [^receipts, 1, 1, 1, 0] = webhook_counts(accepted, reference)
      assert_verify_not_scheduled(accepted.attempt_id)
    end

    IO.puts(
      "WELL196 verify backlog=5 drained_ms=#{System.monotonic_time(:millisecond) - drain_started}"
    )

    :ok = Ecto.Migrator.down(Repo, @verify_gate_version, @verify_gate_migration, log: false)
    :ok = Ecto.Migrator.up(Repo, @verify_gate_version, @verify_gate_migration, log: false)
    %{token: nil, unavailable_until: seeded} = verify_gate()
    true = DateTime.compare(seeded, DateTime.utc_now()) in [:eq, :lt]
    [2, 1, 1, 1, 0] = webhook_counts(first, first_reference)
    [1, 1, 1, 1, 0] = webhook_counts(second, second_reference)

    IO.puts(
      "DEV shared Verify cooldown blocked a second due reference in flight and after restart"
    )
  end

  defp assert_active_verify_gate_rollback_denied do
    Code.require_file("priv/repo/migrations/20261129210504_well191_paystack_verify_gate.exs")
    %{token: nil, unavailable_until: deadline} = verify_gate()

    try do
      Ecto.Migrator.down(Repo, @verify_gate_version, @verify_gate_migration, log: false)
      raise "active Verify fence was lost on rollback"
    rescue
      error in Postgrex.Error ->
        %{code: :object_not_in_prerequisite_state} = error.postgres
    end

    %{token: nil, unavailable_until: ^deadline} = verify_gate()
  end

  defp prove_verify_cooldown_write_failure(first, second, reference) do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :paystack_test_payment, :verify],
        &__MODULE__.observe_verify_rate_limit/4,
        self()
      )

    Repo.query!(
      """
      ALTER TABLE commerce_paystack_verify_gates ADD CONSTRAINT dev_reject_verify_reset
        CHECK (unavailable_until < CURRENT_TIMESTAMP + INTERVAL '120 seconds') NOT VALID
      """,
      [],
      log: false
    )

    System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", "429")

    try do
      make_verify_due(second.attempt_id)
      {:error, :unavailable} = HostedPaymentEvidence.verify_due(second.attempt_id)
      assert_verify_seen(reference)

      receive do
        :verify_rate_limit_received -> :ok
      after
        0 -> raise "the Verify worker did not observe the 429 reset"
      end
    after
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
      :ok = :telemetry.detach(handler)

      Repo.query!(
        "ALTER TABLE commerce_paystack_verify_gates DROP CONSTRAINT dev_reject_verify_reset",
        [],
        log: false
      )
    end

    %{token: token, unavailable_until: deadline} = interrupted = verify_gate()
    true = is_binary(token)
    true = DateTime.diff(deadline, DateTime.utc_now(), :millisecond) >= 60_000
    [0, 0, 0, 0, 0] = webhook_counts(second, reference)
    make_verify_due(first.attempt_id)
    :ok = HostedPaymentEvidence.verify_due(first.attempt_id)
    assert_quiet()

    Repo.query!(
      "UPDATE commerce_paystack_verify_gates SET unavailable_until = CURRENT_TIMESTAMP WHERE token = $1",
      [Ecto.UUID.dump!(token)],
      log: false
    )

    {:error, :unavailable} = PaystackVerifyGate.complete(interrupted, 0)
    {:ok, successor} = PaystackVerifyGate.acquire()
    {:error, :unavailable} = PaystackVerifyGate.complete(interrupted, 0)
    true = PaystackVerifyGate.ready?(successor)
    :ok = PaystackVerifyGate.complete(successor, 3_600)
    {:error, :unavailable} = PaystackVerifyGate.complete(interrupted, 0)
    :paused = PaystackVerifyGate.acquire()
    expire_verify_gate()
    IO.puts("DEV failed 429 persistence preserved fallback and fenced the expired owner")
  end

  def observe_verify_rate_limit(_, %{retry_after: 3_600}, %{outcome: :rate_limited}, owner),
    do: send(owner, :verify_rate_limit_received)

  def observe_verify_rate_limit(_, _, _, _), do: :ok

  defp verify_gate,
    do: Ash.get!(PaystackVerifyGate, :voelgoedwinkel_test_verify, authorize?: false)

  defp assert_verify_cooldown(before_read, after_read, delay) do
    %{token: nil, unavailable_until: until} =
      Ash.get!(PaystackVerifyGate, :voelgoedwinkel_test_verify, authorize?: false)

    true = DateTime.compare(until, DateTime.add(before_read, delay)) in [:eq, :gt]
    true = DateTime.compare(until, DateTime.add(after_read, delay)) in [:eq, :lt]
  end

  defp expire_verify_gate do
    # Emulate window expiry only in CI's disposable database.
    %{num_rows: 1} =
      Repo.query!(
        "UPDATE commerce_paystack_verify_gates SET unavailable_until = CURRENT_TIMESTAMP WHERE scope = 'voelgoedwinkel_test_verify' AND token IS NULL",
        [],
        log: false
      )
  end

  defp prove_checkout(recovery, approved_plan) do
    System.put_env("NEWYOU_DEV_PROOF_TRANSACTION", Integer.to_string(transaction_id(recovery)))
    %{account_id: payer, credentials: credentials} = register_payer()
    operation = Ecto.UUID.generate()
    %{offer_id: offer, disclosure_en_id: disclosure} = approved_plan

    System.put_env(
      "NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL",
      Jason.encode!(Map.merge(approved_plan, %{payer_id: payer, operation_id: operation}))
    )

    authority = %{credentials: credentials}
    request = %{product: :plan, language: :en}
    {:error, :offer_unavailable} = OfferCatalogue.prepare_development_plan(%{})

    {:ok, %{offer_id: ^offer, amount_minor: 39_900}} =
      OfferCatalogue.prepare_development_plan(credentials)

    {:error, :purchase_unavailable} = OfferAdmission.quote(authority, request)
    :ok = Privacy.register_development_checkout_subject(credentials)

    {:ok, %{operation_id: ^operation, disclosure_id: ^disclosure} = quote} =
      OfferAdmission.quote(authority, request)

    acceptance = Map.take(quote, [:operation_id, :quote_id, :disclosure_fingerprint])

    {:ok, %{payer_id: ^payer, recipient_id: ^payer, attempt_id: attempt_id} = accepted} =
      OfferAdmission.accept(authority, acceptance)

    {:ok, ^accepted} = OfferAdmission.snapshot(credentials, accepted.purchase_id)
    configure_checkout(attempt_id)

    invalid_session = Map.put(credentials, :token, "invalid-proof-token")
    {:error, :checkout_unavailable} = HostedCheckout.prepare(invalid_session, accepted, @scope)

    changed = put_in(accepted.terms.amount_minor, 1)
    {:error, :checkout_unavailable} = HostedCheckout.prepare(credentials, changed, @scope)

    {:ok, %{status: :prepared, reference: reference}} =
      HostedCheckout.prepare(credentials, accepted, @scope)

    {:ok, {:error, :checkout_unavailable}} =
      Repo.transaction(fn -> HostedCheckout.initialize(credentials, accepted, @scope) end)

    assert_quiet()

    result = prove_initialized_checkout(recovery, accepted, reference, credentials)
    :ok = Identity.revoke_session(credentials)
    {:error, :checkout_unavailable} = HostedCheckout.recover(credentials, accepted, @scope)

    {:error, :purchase_unavailable} =
      Commerce.paystack_test_payment_status(credentials, accepted.purchase_id)

    result
  end

  defp prove_initialized_checkout(:initialize_failure, accepted, reference, credentials) do
    System.put_env("NEWYOU_DEV_PROOF_INITIALIZE_ERROR", "true")

    try do
      prove_authorization_containment(
        "initialize-response-private-canary",
        [:new_you, :commerce, :hosted_checkout, :http],
        fn ->
          {:ok, %{status: :ambiguous, reference: ^reference, authorization_url: nil}} =
            HostedCheckout.initialize(credentials, accepted, @scope)
        end
      )
    after
      System.delete_env("NEWYOU_DEV_PROOF_INITIALIZE_ERROR")
    end

    receive do
      {:initialize, ^reference, _, claim} when is_binary(claim) ->
        %{
          claim_id: ^claim,
          initialize_diagnostic: %{
            http_status: 400,
            api_status: "error",
            api_type: "validation_error",
            api_code: "invalid_params"
          }
        } = Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)
    after
      2_000 -> raise "Initialize failure never reached the TLS receiver"
    end

    {:ok, %{status: :ambiguous, reference: ^reference, authorization_url: nil}} =
      HostedCheckout.initialize(credentials, accepted, @scope)

    {:ok,
     %{status: :unresolved, reason: :initialize_unresolved, next_action: :await_reconciliation}} =
      Commerce.paystack_test_payment_status(credentials, accepted.purchase_id)

    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_quiet()
    assert_diagnostic_rollback_denied(1, "Cannot remove retained Paystack Initialize diagnostics")
    IO.puts("DEV retained Initialize diagnostics without resending or granting")
  end

  defp prove_initialized_checkout(:initialize_write_failure, accepted, reference, credentials) do
    Repo.query!(
      "ALTER TABLE commerce_hosted_dispatches ADD CONSTRAINT dev_reject_initialize_diagnostic CHECK (initialize_diagnostic IS NULL) NOT VALID",
      [],
      log: false
    )

    try do
      prove_failed_initialize_write(accepted, reference, credentials)
    after
      Repo.query!(
        "ALTER TABLE commerce_hosted_dispatches DROP CONSTRAINT dev_reject_initialize_diagnostic",
        [],
        log: false
      )
    end

    System.put_env("NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED", "true")
    make_verify_due(accepted.attempt_id)
    perform_due_verify(accepted.attempt_id)
    assert_verify_seen(reference)
    deliver_to_accepted_recipient(accepted)
    [1, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    assert_quiet()

    IO.puts(
      "DEV Initialize diagnostic write rejection preserved the claim and scheduled recovery"
    )
  end

  defp prove_initialized_checkout(recovery, accepted, reference, credentials) do
    attempt_id = accepted.attempt_id

    {caller_backend,
     {:ok,
      %{status: :retained, reference: ^reference, authorization_url: @checkout_url} = retained}} =
      Repo.checkout(fn ->
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        false = Repo.in_transaction?()
        {backend, HostedCheckout.initialize(credentials, accepted, @scope)}
      end)

    receive do
      {:initialize, ^reference, backend, claim_id}
      when is_integer(backend) and backend != caller_backend and is_binary(claim_id) ->
        %{claim_id: ^claim_id, provider_capability: ciphertext} =
          Ash.get!(HostedDispatch, attempt_id, authorize?: false)

        true = is_binary(ciphertext) and not String.contains?(ciphertext, @checkout_url)
    after
      2_000 -> raise "DEV proof receiver did not observe Initialize"
    end

    retained = %{retained | authorization_url: nil}
    {:ok, ^retained} = HostedCheckout.recover(credentials, accepted, @scope)
    {:ok, ^retained} = HostedCheckout.initialize(credentials, accepted, @scope)
    assert_quiet()
    :ok = System.put_env("NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED", "true")

    case recovery do
      :failure_evidence -> prove_failure_evidence(accepted, reference, credentials)
      :checkout_outage -> prove_checkout_outage(accepted, reference, credentials, retained)
      _ -> run_checkout_proof(accepted, reference, recovery)
    end
  end

  defp prove_checkout_outage(accepted, reference, credentials, retained) do
    verify_observation(accepted.attempt_id, reference, "503")
    assert_unresolved_reason(credentials, accepted.purchase_id, :awaiting_payment_evidence)
    [1, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    {:ok, ^accepted} = OfferAdmission.snapshot(credentials, accepted.purchase_id)
    {:ok, ^retained} = HostedCheckout.recover(credentials, accepted, @scope)
    {:ok, ^retained} = HostedCheckout.initialize(credentials, accepted, @scope)

    %{rows: [[1, attempt, ^reference]]} =
      Repo.query!(
        """
        SELECT count(*), min(d.attempt_id::text), min(d.reference)
        FROM commerce_hosted_dispatches d
        JOIN commerce_plan_purchases p ON p.attempt_id = d.attempt_id
        WHERE p.operation_id = (
          SELECT operation_id FROM commerce_plan_purchases WHERE id = $1
        )
        """,
        [Ecto.UUID.dump!(accepted.purchase_id)],
        log: false
      )

    true = attempt == accepted.attempt_id
    assert_quiet()
    make_verify_due(accepted.attempt_id)
    perform_due_verify(accepted.attempt_id)
    assert_verify_seen(reference)
    deliver_to_accepted_recipient(accepted)
    [2, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    accepted.attempt_id
  end

  defp prove_failed_initialize_write(accepted, reference, credentials) do
    System.put_env("NEWYOU_DEV_PROOF_INITIALIZE_ERROR", "true")

    try do
      prove_authorization_containment(
        "initialize-response-private-canary",
        {@initialize_failure_event, %{outcome: :persistence_failed}},
        fn ->
          {:ok, %{status: :ambiguous, reference: ^reference, authorization_url: nil}} =
            HostedCheckout.initialize(credentials, accepted, @scope)
        end
      )
    after
      System.delete_env("NEWYOU_DEV_PROOF_INITIALIZE_ERROR")
    end

    receive do
      {:initialize, ^reference, _, claim} ->
        %{claim_id: ^claim, initialize_diagnostic: nil, verify_after: %DateTime{}} =
          Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)
    after
      2_000 -> raise "Initialize failure never reached the TLS receiver"
    end

    {:ok, %{status: :ambiguous, reference: ^reference}} =
      HostedCheckout.initialize(credentials, accepted, @scope)

    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_quiet()
  end

  defp prove_failure_evidence(accepted, reference, credentials) do
    purchase = accepted.purchase_id
    attempt = accepted.attempt_id
    %{claim_id: claim} = Ash.get!(HostedDispatch, attempt, authorize?: false)
    {:error, :purchase_unavailable} = Commerce.paystack_test_payment_status(%{}, purchase)
    %{credentials: other_credentials} = register_payer()
    {:ok, %{account_id: other}} = Identity.authorize_canonical_session(other_credentials)
    true = other != accepted.payer_id

    {:error, :purchase_unavailable} =
      Commerce.paystack_test_payment_status(other_credentials, purchase)

    prove_authorization_containment("failure-response-private-canary", :verify, fn ->
      verify_observation(attempt, reference, "insufficient_funds")
    end)

    [1, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    %{claim_id: ^claim, reference: ^reference, verify_after: %DateTime{}} =
      Ash.get!(HostedDispatch, attempt, authorize?: false)

    {:ok, %{status: :unresolved, reason: :insufficient_funds, next_action: :await_reconciliation}} =
      Commerce.paystack_test_payment_status(credentials, purchase)

    [[failure_id, received_at]] =
      Repo.query!(
        "SELECT id::text, received_at FROM commerce_hosted_payment_receipts WHERE requested_reference = $1 AND classification = 'failed'",
        [reference],
        log: false
      ).rows

    verify_observation(attempt, reference, "404")
    assert_unresolved_reason(credentials, purchase, :awaiting_payment_evidence)

    # Reproduce a pre-diagnostic row in the disposable database. The same
    # provider bytes must leave the historical row intact and refresh the reason.
    %{num_rows: 1} =
      Repo.query!(
        "UPDATE commerce_hosted_payment_receipts SET diagnostic = NULL WHERE id = $1",
        [Ecto.UUID.dump!(failure_id)],
        log: false
      )

    verify_observation(attempt, reference, "insufficient_funds")
    assert_unresolved_reason(credentials, purchase, :insufficient_funds)
    [2, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    %{rows: [[^received_at, nil]]} =
      Repo.query!(
        "SELECT received_at, diagnostic FROM commerce_hosted_payment_receipts WHERE id = $1",
        [Ecto.UUID.dump!(failure_id)],
        log: false
      )

    verify_observation(attempt, reference, "missing_requested_amount")
    assert_unresolved_reason(credentials, purchase, :awaiting_payment_evidence)
    [3, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    prove_late_verify_processing(attempt, reference)
    assert_unresolved_reason(credentials, purchase, :awaiting_payment_evidence)
    [3, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    make_verify_due(attempt)
    perform_due_verify(attempt)
    assert_verify_seen(reference)
    deliver_to_accepted_recipient(accepted)

    :ok = Commerce.apply_hosted_payment_evidence(failure_id)
    assert_diagnostic_rollback_denied(0, "Cannot remove retained Paystack response diagnostics")
    [4, 1, 1, 1, 0] = webhook_counts(accepted, reference)

    {:ok, %{status: :verified, reason: :verified, next_action: :none}} =
      Commerce.paystack_test_payment_status(credentials, purchase)

    suppress_status_privacy(accepted.payer_id)
    {:ok, %{account_id: payer}} = Identity.authorize_canonical_session(credentials)
    true = payer == accepted.payer_id
    {:error, :purchase_unavailable} = Commerce.paystack_test_payment_status(credentials, purchase)

    assert_quiet()
    IO.puts("DEV persisted bounded failure evidence and recovered the same reference once")
  end

  defp suppress_status_privacy(payer) do
    NewYou.Privacy.SyntheticDeletionScope
    |> Ash.get!(payer, authorize?: false)
    |> Ash.update!(%{}, action: :suppress, authorize?: false)
  end

  defp prove_late_verify_processing(attempt, reference) do
    :ok =
      :telemetry.attach(
        {__MODULE__, :late_verify},
        [:new_you, :commerce, :paystack_test_payment, :verify_checkpoint],
        &__MODULE__.pause_older_verify/4,
        self()
      )

    System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", "insufficient_funds")
    make_verify_due(attempt)

    older =
      Task.async(fn ->
        Process.put({__MODULE__, :pause_older_verify}, true)
        HostedPaymentEvidence.verify_due(attempt)
      end)

    try do
      assert_verify_seen(reference)

      receive do
        {:older_receipt_committed, pid} when pid == older.pid -> :ok
      after
        5_000 -> raise "older Verify never committed its receipt"
      end

      verify_observation(attempt, reference, "404")
      send(older.pid, :finish_older_verify)
      :ok = Task.await(older, 5_000)
    after
      Task.shutdown(older, :brutal_kill)
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
      :ok = :telemetry.detach({__MODULE__, :late_verify})
    end
  end

  def pause_older_verify(_, _, %{outcome: :evidence_committed}, owner) do
    if Process.get({__MODULE__, :pause_older_verify}) do
      send(owner, {:older_receipt_committed, self()})

      receive do
        :finish_older_verify -> :ok
      after
        15_000 -> :ok
      end
    end
  end

  defp verify_observation(attempt, reference, response) do
    System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", response)

    try do
      make_verify_due(attempt)
      perform_due_verify(attempt)
      assert_verify_seen(reference)
    after
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
    end
  end

  defp assert_unresolved_reason(credentials, purchase, reason) do
    {:ok, %{status: :unresolved, reason: ^reason, next_action: :await_reconciliation}} =
      Commerce.paystack_test_payment_status(credentials, purchase)
  end

  defp run_checkout_proof(accepted, reference, recovery)
       when recovery in [
              :cooldown_first,
              :cooldown_second,
              :cooldown_third,
              :cooldown_fourth,
              :cooldown_fifth,
              :provider_identity_first,
              :provider_identity_second
            ],
       do: {accepted, reference}

  defp run_checkout_proof(accepted, reference, recovery) do
    proof = fn -> prove_payment(accepted, reference, recovery) end

    case recovery do
      :webhook_first ->
        prove_authorization_containment(@webhook_authorization, :receipt_checkpoint, proof)

      :temporary_verify_failures ->
        prove_verify_observer_rejection(reference)
        System.put_env("NEWYOU_DEV_PROOF_VERIFY_AUTHORIZATION", @verify_authorization)

        try do
          prove_authorization_containment(@verify_authorization, :verify_checkpoint, proof)
        after
          System.delete_env("NEWYOU_DEV_PROOF_VERIFY_AUTHORIZATION")
        end

      _ ->
        proof.()
    end

    accepted.attempt_id
  end

  defp assert_recovery_poller do
    [{_, poller, _, _}] = Supervisor.which_children(NewYouWeb.Telemetry)
    true = {PaymentRecoveryMetrics, :publish, []} in :telemetry_poller.list_measurements(poller)
  end

  defp recovery_sample(verify_count, plan_count) do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :payment_recovery, :sample],
        &__MODULE__.observe_recovery_sample/4,
        self()
      )

    try do
      :ok = PaymentRecoveryMetrics.publish()

      receive do
        {:recovery_sample, sample, metadata} ->
          true = map_size(metadata) == 0

          %{
            verify_open_count: ^verify_count,
            plan_open_count: ^plan_count,
            verify_oldest_age_seconds: verify_age,
            plan_oldest_age_seconds: plan_age
          } = sample

          4 = map_size(sample)
          true = is_integer(verify_age) and verify_age >= 0
          true = is_integer(plan_age) and plan_age >= 0
          true = verify_count != 0 or verify_age == 0
          true = plan_count != 0 or plan_age == 0
          sample
      after
        0 -> raise "Commerce recovery metrics did not publish a sample"
      end
    after
      :ok = :telemetry.detach(handler)
    end
  end

  def observe_recovery_sample(_, sample, metadata, owner) when owner == self(),
    do: send(owner, {:recovery_sample, sample, metadata})

  def observe_recovery_sample(_, _, _, _), do: :ok

  defp prove_payment(accepted, reference, :webhook_commit_failure) do
    {raw, signature} = signed_webhook(reference)
    true = Regex.match?(~r/\A[0-9a-f]{32}\z/, reference)

    Repo.query!(
      """
      ALTER TABLE commerce_hosted_payment_receipts
      ADD CONSTRAINT dev_proof_reject_receipt CHECK (reference <> '#{reference}') NOT VALID
      """,
      [],
      log: false
    )

    try do
      503 = post_webhook(raw, signature)
      [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    after
      Repo.query!(
        "ALTER TABLE commerce_hosted_payment_receipts DROP CONSTRAINT dev_proof_reject_receipt",
        [],
        log: false
      )
    end

    assert_quiet()
    200 = post_webhook(raw, signature)
    [1, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    %{rows: [[receipt_id]]} =
      Repo.query!(
        "SELECT id::text FROM commerce_hosted_payment_receipts WHERE source = 'webhook' AND reference = $1 AND state = 'pending'",
        [reference],
        log: false
      )

    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

    %{state: :qualified, classification: :applied} =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false)

    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

    {:ok, %{id: right_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    200 = post_webhook(raw, signature)
    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

    {:ok, %{id: ^right_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    [1, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    assert_quiet()

    IO.puts(
      "DEV v1 receipt insert failure returned 503; retry created exactly one payment, consequence and Plan right"
    )
  end

  defp prove_payment(accepted, reference, recovery)
       when recovery in [:unattended_recovery, :unexpected_repo_exit] do
    id = accepted.attempt_id

    %{attempt_id: ^id, claim_id: claim, reference: ^reference} =
      attempt =
      Ash.get!(HostedDispatch, id, authorize?: false)

    true = is_binary(claim)
    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    if recovery == :unattended_recovery do
      # Keep the fixture out of the warm-up tick before the coordinated outage.
      Ash.update!(attempt, %{verify_after: DateTime.add(DateTime.utc_now(), 120)},
        action: :defer_verify,
        authorize?: false
      )

      ticks = completed_scheduler_jobs()
      wait_for!(fn -> completed_scheduler_jobs() > ticks end, 90_000)
    end

    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_quiet()
    due = DateTime.add(DateTime.utc_now(), 3)

    Ash.update!(attempt, %{verify_round: 0, verify_after: due},
      action: :defer_verify,
      authorize?: false
    )

    case recovery do
      :unattended_recovery -> interrupt_persistence_until_due(due)
      :unexpected_repo_exit -> kill_live_repo()
    end

    await_unattended_payment(accepted, reference, due)

    %{attempt_id: ^id, claim_id: ^claim, reference: ^reference, verify_after: nil} =
      Ash.get!(HostedDispatch, id, authorize?: false)

    IO.puts("DEV Oban cron recovered #{recovery} without a webhook or manual enqueue")
  end

  defp prove_payment(accepted, reference, :verify_worker_exit) do
    id = accepted.attempt_id
    %{claim_id: claim, reference: ^reference} = Ash.get!(HostedDispatch, id, authorize?: false)
    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    with_normal_oban(fn ->
      {job_id, job_pid} = interrupt_verify_worker(id, reference)

      wait_for!(
        fn -> match?(%Oban.Job{state: "discarded"}, Repo.get(Oban.Job, job_id)) end,
        5_000
      )

      %{claim_id: ^claim, reference: ^reference, verify_round: 1, verify_after: due} =
        Ash.get!(HostedDispatch, id, authorize?: false)

      %{unavailable_until: lease_deadline} = verify_gate()
      true = DateTime.after?(due, DateTime.utc_now())
      true = DateTime.after?(lease_deadline, due)
      false = Process.alive?(job_pid)
      [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
      assert_quiet()

      await_unattended_payment(accepted, reference, lease_deadline, 150_000)

      %{claim_id: ^claim, reference: ^reference, verify_round: 2, verify_after: nil} =
        Ash.get!(HostedDispatch, id, authorize?: false)

      "verify" = applied_source(accepted.purchase_id)
    end)

    IO.puts("DEV Oban cron recovered from a discarded Verify worker after its in-flight TLS GET")
  end

  defp prove_payment(accepted, reference, :restart_recovery) do
    id = accepted.attempt_id
    %{claim_id: claim, reference: ^reference} = Ash.get!(HostedDispatch, id, authorize?: false)
    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    fresh_dev_process("receive", accepted.purchase_id, reference, 70)
    [{receipt_id, "pending", nil, nil, nil, nil}] = restart_snapshot(reference)
    [1, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    fresh_dev_process("grant", accepted.purchase_id, reference, 71)
    [{^receipt_id, "qualified", payment, consequence, right, nil}] = restart_snapshot(reference)
    true = Enum.all?([payment, consequence, right], &is_binary/1)
    [1, 1, 1, 1, 0] = webhook_counts(accepted, reference)

    fresh_dev_process("acknowledge", accepted.purchase_id, reference, 0)

    [{^receipt_id, "qualified", ^payment, ^consequence, ^right, %DateTime{}}] =
      restart_snapshot(reference)

    [1, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    true = fulfilled_plan_right?(accepted.purchase_id)

    %{claim_id: ^claim, reference: ^reference, verify_after: nil} =
      Ash.get!(HostedDispatch, id, authorize?: false)

    assert_quiet()
    IO.puts("DEV fresh BEAMs recovered the original receipt, payment, consequence and Plan right")
  end

  defp prove_payment(accepted, reference, order)
       when order in [:webhook_first, :concurrent_confirmation] do
    %{claim_id: claim, reference: ^reference, verify_after: due} =
      Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    prior_receipts =
      if order == :webhook_first do
        prove_rejected_amounts(accepted, reference)

        %{claim_id: ^claim, reference: ^reference, verify_after: ^due} =
          Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

        2
      else
        0
      end

    {raw, signature} =
      if order == :webhook_first do
        reference
        |> payment_data_with_authorization(@webhook_authorization)
        |> sign_payment_data()
      else
        signed_webhook(reference)
      end

    if order == :webhook_first do
      prove_runner_source_guards()
      prove_loopback_webhook(raw, signature)
    else
      200 = post_webhook(raw, signature)
      200 = post_webhook(raw, signature)
    end

    pending_count = prior_receipts + 1
    [^pending_count, 0, 0, 0, 0] = webhook_counts(accepted, reference)

    %{rows: [[receipt_id]]} =
      Repo.query!(
        "SELECT id::text FROM commerce_hosted_payment_receipts WHERE source = 'webhook' AND reference = $1 AND state = 'pending'",
        [reference],
        log: false
      )

    receipt_count =
      case order do
        :webhook_first ->
          :ok = Commerce.apply_hosted_payment_evidence(receipt_id)
          :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)
          "webhook" = applied_source(accepted.purchase_id)
          pending_count

        :concurrent_confirmation ->
          run_concurrent_confirmation(accepted, receipt_id)
          assert_verify_seen(reference)

          %{rows: [["applied", 1], ["replayed", 1]]} =
            Repo.query!(
              """
              SELECT classification, count(*) FROM commerce_hosted_payment_receipts
              WHERE reference = $1 AND state = 'qualified'
              GROUP BY classification ORDER BY classification
              """,
              [reference],
              log: false
            )

          2
      end

    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)

    {:ok, %{id: right_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)
    :ok = HostedPaymentEvidence.verify_due(accepted.attempt_id)

    {:ok, %{id: ^right_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    [^receipt_count, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    true = fulfilled_plan_right?(accepted.purchase_id)

    %{claim_id: ^claim, reference: ^reference, verify_after: nil} =
      Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    assert_quiet()
    IO.puts("DEV #{order} confirmation produced one payment, consequence and Plan right")
  end

  defp prove_payment(accepted, reference, :temporary_verify_failures) do
    id = accepted.attempt_id
    %{claim_id: claim, reference: ^reference} = Ash.get!(HostedDispatch, id, authorize?: false)
    [0, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    assert_recovery_poller()
    %{verify_oldest_age_seconds: initial_age} = recovery_sample(1, 0)

    # The clock advances only in the disposable fixture. The worker owns each new due time.
    failures = [
      {"404", 404, "not_found", "absent", 30},
      {"429", 429, "rate_limited", "absent", 60},
      {"503", 503, "unavailable", "absent", 120},
      {"edge_denial", 403, "unavailable", "malformed", 240},
      {"permission_denial", 403, "unavailable", "error", 480},
      {"html_denial", 403, "unavailable", "absent", 900}
    ]

    try do
      for {{response, status, outcome, api_status, delay}, round} <-
            Enum.with_index(failures, 1) do
        System.put_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE", response)
        make_verify_due(id)
        before_read = DateTime.utc_now()

        if status == 403 do
          prove_authorization_containment(@verify_denial_canary, :verify, fn ->
            perform_due_verify(id)
          end)
        else
          perform_due_verify(id)
        end

        assert_verify_seen(reference)
        assert_quiet()
        after_read = DateTime.utc_now()

        %{claim_id: ^claim, reference: ^reference, verify_round: ^round, verify_after: due} =
          Ash.get!(HostedDispatch, id, authorize?: false)

        true = DateTime.compare(due, DateTime.add(before_read, delay)) in [:eq, :gt]
        true = DateTime.compare(due, DateTime.add(after_read, delay)) in [:eq, :lt]
        IO.puts("WELL196 verify round=#{round} delay_seconds=#{delay} jitter_seconds=0")

        %{rows: [["unresolved", ^outcome, diagnostic]]} =
          Repo.query!(
            """
            SELECT state, classification, diagnostic FROM commerce_hosted_payment_receipts
            WHERE source = 'verify' AND requested_reference = $1
            ORDER BY received_at DESC LIMIT 1
            """,
            [reference],
            log: false
          )

        %{"http_status" => ^status, "api_status" => ^api_status} = diagnostic
        false = String.contains?(inspect(diagnostic), @verify_denial_canary)

        [^round, 0, 0, 0, 0] = webhook_counts(accepted, reference)
        assert_verify_not_scheduled(id)

        if response == "429" do
          assert_verify_cooldown(before_read, after_read, 3_600)
          expire_verify_gate()
        end
      end
    after
      System.delete_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE")
    end

    Process.sleep(1_100)
    %{verify_oldest_age_seconds: later_age} = recovery_sample(1, 0)
    true = later_age > initial_age

    make_verify_due(id)
    perform_due_verify(id)
    assert_verify_seen(reference)
    "verify" = applied_source(accepted.purchase_id)

    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(accepted.purchase_id)
    receipt_count = length(failures) + 1
    [^receipt_count, 1, 1, 0, 0] = webhook_counts(accepted, reference)
    recovery_sample(0, 1)

    {:ok, %{id: right, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    {:ok, %{id: ^right, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    [^receipt_count, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    recovery_sample(0, 0)
    true = fulfilled_plan_right?(accepted.purchase_id)

    %{claim_id: ^claim, reference: ^reference, verify_after: nil} =
      Ash.get!(HostedDispatch, id, authorize?: false)

    assert_verify_not_scheduled(id)

    IO.puts(
      "DEV scheduled Verify recovered after HTTP 404, bounded 429, 503 and three 403 responses"
    )

    IO.puts("DEV recovery metrics tracked unpaid checkout, undelivered Plan and replay")
  end

  defp prove_payment(accepted, reference, recovery) do
    id = accepted.attempt_id
    purchase_id = accepted.purchase_id

    %{verify_after: %DateTime{} = scheduled} =
      attempt =
      Ash.get!(HostedDispatch, id, authorize?: false)

    true = DateTime.after?(scheduled, DateTime.utc_now())

    prepare_verify_recovery(attempt, recovery)

    approved_attempt = System.fetch_env!("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID")
    approved_source = System.fetch_env!("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL")

    next_attempt = Ecto.UUID.generate()

    next_source =
      approved_source
      |> Jason.decode!()
      |> Map.new(fn {field, _} -> {field, Ecto.UUID.generate()} end)
      |> Jason.encode!()

    System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID", next_attempt)
    System.put_env("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL", next_source)

    # No browser return or webhook has supplied evidence for the original attempt.
    perform_due_verify(id)

    assert_verify_seen(reference)
    "verify" = applied_source(purchase_id)

    :ok = HostedPaymentEvidence.verify_due(id)
    assert_quiet()

    {raw, signature} = signed_webhook(reference)

    System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID", approved_attempt)
    System.put_env("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL", approved_source)
    401 = post_webhook(raw <> " ", signature)
    200 = post_webhook(raw, signature)

    System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID", next_attempt)
    System.put_env("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL", next_source)
    200 = post_webhook(raw, signature)

    %{rows: [[receipt_id]]} =
      Repo.query!(
        "SELECT id::text FROM commerce_hosted_payment_receipts WHERE source = 'webhook' AND reference = $1",
        [reference],
        log: false
      )

    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)
    :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

    %{state: :qualified, classification: :replayed} =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, receipt_id, authorize?: false)

    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(purchase_id)

    {:ok,
     %{id: right_id, payment_id: payment_id, purchase_id: ^purchase_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    {:ok,
     %{id: ^right_id, payment_id: ^payment_id, purchase_id: ^purchase_id, state: :held_unconsumed}} =
      Commerce.deliver_plan_payment_consequence(consequence)

    %{rows: [[1, 1, 1, 0]]} =
      Repo.query!(
        """
        SELECT (SELECT count(*) FROM commerce_verified_payments WHERE purchase_id = $1 AND provider_receipt_id IS NOT NULL),
               (SELECT count(*) FROM commerce_payment_consequences WHERE purchase_id = $1),
               (SELECT count(*) FROM entitlements_plan_rights WHERE purchase_id = $1 AND state = 'held_unconsumed'),
               (SELECT count(*) FROM entitlements_assessment_credit_evidence WHERE recipient_id = $2)
        """,
        [Ecto.UUID.dump!(purchase_id), Ecto.UUID.dump!(accepted.recipient_id)],
        log: false
      )

    IO.puts("DEV #{recovery} reference yielded one payment, consequence and Plan right")

    System.put_env("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID", approved_attempt)
    System.put_env("NEW_YOU_PAYSTACK_DEV_PLAN_APPROVAL", approved_source)
  end

  def run_restart_stage(stage, purchase, reference) do
    boot!()
    restart_stage(stage, purchase, reference)
  end

  defp restart_stage("cooldown_verify", attempt_id, _reference) do
    perform_due_verify(attempt_id)
    IO.puts("DEV_RESTART_VERIFY_COOLDOWN_RESPECTED")
  end

  defp restart_stage("receive", _purchase, reference) do
    {raw, signature} = signed_webhook(reference)
    200 = post_webhook(raw, signature)
    IO.puts("DEV_RESTART_RECEIPT_COMMITTED")
    System.halt(70)
  end

  defp restart_stage("grant", purchase, reference) do
    resource = NewYou.Commerce.HostedPaymentReceipt

    %{rows: [[receipt_id]]} =
      Repo.query!(
        "SELECT id::text FROM commerce_hosted_payment_receipts WHERE reference = $1 AND source = 'webhook'",
        [reference],
        log: false
      )

    [receipt] =
      NewYou.Commerce.Schedulers.ProcessPaystackTestReceipt.stream(resource, nil, nil)
      |> Enum.filter(&(&1.id == receipt_id))

    %{id: job_id} = AshOban.run_trigger(receipt, :process_paystack_test_receipt)
    :ok = NewYou.Commerce.Workers.ProcessPaystackTestReceipt.perform(Repo.get!(Oban.Job, job_id))
    :ok = Oban.cancel_job(job_id)

    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(purchase)
    {:ok, %{state: :held_unconsumed}} = Entitlements.grant_paid_plan(consequence)
    IO.puts("DEV_RESTART_PLAN_RIGHT_COMMITTED")
    System.halt(71)
  end

  defp restart_stage("acknowledge", purchase, _reference) do
    {:ok, [consequence]} = Commerce.open_plan_payment_consequences(purchase)
    {:ok, %{state: :held_unconsumed}} = Commerce.deliver_plan_payment_consequence(consequence)
    {:ok, []} = Commerce.open_plan_payment_consequences(purchase)
    IO.puts("DEV_RESTART_CONSEQUENCE_ACKNOWLEDGED")
  end

  defp fresh_dev_process(stage, purchase, reference, expected_status) do
    {output, status} =
      System.cmd(
        "timeout",
        [
          "-k",
          "2s",
          "25s",
          System.find_executable("elixir"),
          "--erl",
          "+S 2:2",
          "-pa",
          "_build/dev/lib/*/ebin",
          "-e",
          """
          Mix.start()
          Mix.env(:dev)
          Application.put_all_env(Config.Reader.read!("config/config.exs", env: :dev, target: Mix.target()))
          Code.require_file("test/proof/well190_dev_checkout.exs")
          """,
          "--",
          "restart",
          stage,
          purchase,
          reference
        ],
        stderr_to_stdout: true
      )

    marker =
      case stage do
        "receive" -> "DEV_RESTART_RECEIPT_COMMITTED"
        "grant" -> "DEV_RESTART_PLAN_RIGHT_COMMITTED"
        "acknowledge" -> "DEV_RESTART_CONSEQUENCE_ACKNOWLEDGED"
        "cooldown_verify" -> "DEV_RESTART_VERIFY_COOLDOWN_RESPECTED"
      end

    unless status == expected_status and marker in String.split(output, "\n") do
      raise "DEV restart stage #{stage} failed with exit #{status}"
    end
  end

  defp restart_snapshot(reference) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT r.id::text, r.state, p.id::text, c.id::text, pr.id::text, c.fulfilled_at
        FROM commerce_hosted_payment_receipts r
        LEFT JOIN commerce_verified_payments p ON p.provider_receipt_id = r.id
        LEFT JOIN commerce_payment_consequences c ON c.payment_id = p.id
        LEFT JOIN entitlements_plan_rights pr ON pr.payment_id = p.id
        WHERE r.reference = $1 AND r.source = 'webhook'
        """,
        [reference],
        log: false
      )

    Enum.map(rows, &List.to_tuple/1)
  end

  defp run_concurrent_confirmation(accepted, receipt_id) do
    attempt = Ash.get!(HostedDispatch, accepted.attempt_id, authorize?: false)

    Ash.update!(
      attempt,
      %{verify_round: 0, verify_after: DateTime.add(DateTime.utc_now(), -1)},
      action: :defer_verify,
      authorize?: false
    )

    job = queue_due_verify(accepted.attempt_id)
    observer = self()

    {:ok, {webhook, verify}} =
      Repo.transaction(fn ->
        %{rows: [[locker]]} =
          Repo.query!(
            "SELECT pg_backend_pid() FROM commerce_plan_purchases WHERE id = $1 FOR UPDATE",
            [Ecto.UUID.dump!(accepted.purchase_id)],
            log: false
          )

        webhook =
          start_confirmation(observer, :webhook, fn ->
            Commerce.apply_hosted_payment_evidence(receipt_id)
          end)

        verify = start_confirmation(observer, :verify, fn -> @verify_worker.perform(job) end)
        webhook_backend = confirmation_backend(:webhook)
        verify_backend = confirmation_backend(:verify)
        true = MapSet.size(MapSet.new([locker, webhook_backend, verify_backend])) == 3

        # Both real workers must contend for the accepted purchase before release.
        wait_for!(
          fn ->
            %{rows: [[both_waiting]]} =
              Repo.query!(
                "SELECT cardinality(pg_blocking_pids($1)) > 0 AND cardinality(pg_blocking_pids($2)) > 0",
                [webhook_backend, verify_backend],
                log: false
              )

            both_waiting
          end,
          5_000
        )

        {webhook, verify}
      end)

    :ok = Task.await(webhook, 8_000)
    :ok = Task.await(verify, 8_000)
    :ok = Oban.cancel_job(job.id)
  end

  defp start_confirmation(observer, source, work) do
    Task.async(fn ->
      Repo.checkout(fn ->
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
        send(observer, {:confirmation_backend, source, backend})
        work.()
      end)
    end)
  end

  defp confirmation_backend(source) do
    receive do
      {:confirmation_backend, ^source, backend} -> backend
    after
      2_000 -> raise "independent confirmation connection was not acquired"
    end
  end

  defp applied_source(purchase_id) do
    %{rows: [[source]]} =
      Repo.query!(
        """
        SELECT r.source FROM commerce_verified_payments p
        JOIN commerce_hosted_payment_receipts r ON r.id = p.provider_receipt_id
        WHERE p.purchase_id = $1 AND r.classification = 'applied'
        """,
        [Ecto.UUID.dump!(purchase_id)],
        log: false
      )

    source
  end

  defp assert_verify_seen(reference) do
    receive do
      {:verify, ^reference} -> :ok
    after
      1_000 -> raise "DEV reconciliation did not reach the TLS receiver"
    end
  end

  defp webhook_counts(accepted, reference) do
    %{rows: [counts]} =
      Repo.query!(
        """
        SELECT (SELECT count(*) FROM commerce_hosted_payment_receipts WHERE reference = $3 OR requested_reference = $3),
               (SELECT count(*) FROM commerce_verified_payments WHERE purchase_id = $1),
               (SELECT count(*) FROM commerce_payment_consequences WHERE purchase_id = $1),
               (SELECT count(*) FROM entitlements_plan_rights WHERE purchase_id = $1),
               (SELECT count(*) FROM entitlements_assessment_credit_evidence WHERE recipient_id = $2)
        """,
        [
          Ecto.UUID.dump!(accepted.purchase_id),
          Ecto.UUID.dump!(accepted.recipient_id),
          reference
        ],
        log: false
      )

    counts
  end

  defp with_normal_oban(proof) do
    manual = Application.fetch_env!(:new_you, Oban)
    replace_oban(Keyword.delete(manual, :testing))

    try do
      proof.()
    after
      replace_oban(manual)
    end
  end

  defp replace_oban(options) do
    :ok = Supervisor.terminate_child(NewYou.Persistence, Oban)
    :ok = Supervisor.delete_child(NewYou.Persistence, Oban)
    settings = AshOban.config(Application.fetch_env!(:new_you, :ash_domains), options)
    {:ok, _} = Supervisor.start_child(NewYou.Persistence, {Oban, settings})
  end

  defp interrupt_verify_worker(attempt_id, reference) do
    handler = {__MODULE__, make_ref()}
    worker = inspect(@verify_worker)

    :ok =
      :telemetry.attach(
        handler,
        [:oban, :job, :start],
        &observe_verify_worker/4,
        {self(), worker, attempt_id}
      )

    System.put_env("NEWYOU_DEV_PROOF_HELD_VERIFY", reference)

    try do
      make_verify_due(attempt_id)

      receive do
        {:verify_worker_started, job_id, worker_pid} ->
          receive do
            {:held_verify, ^reference, receiver} ->
              stop_held_verify(worker_pid, receiver, reference)
              {job_id, worker_pid}
          after
            5_000 -> raise "Verify worker did not reach the held TLS response"
          end
      after
        90_000 -> raise "Oban did not start the initially due Verify worker"
      end
    after
      System.delete_env("NEWYOU_DEV_PROOF_HELD_VERIFY")
      :ok = :telemetry.detach(handler)
    end
  end

  defp stop_held_verify(worker, receiver, reference) do
    monitor = Process.monitor(worker)
    Process.exit(worker, :kill)

    try do
      receive do
        {:DOWN, ^monitor, :process, ^worker, :killed} -> :ok
      after
        2_000 -> raise "Verify worker did not exit while the TLS response was held"
      end
    after
      send(receiver, {:release_verify, reference})
    end
  end

  def observe_verify_worker(_, _, %{job: job}, {owner, worker, attempt_id}) do
    if job.worker == worker and job.args["primary_key"]["attempt_id"] == attempt_id do
      send(owner, {:verify_worker_started, job.id, self()})
    end
  end

  defp interrupt_persistence_until_due(due) do
    oban = Oban.whereis(Oban)
    true = is_pid(oban)
    :ok = Supervisor.terminate_child(NewYou.Persistence, Oban)
    :ok = Supervisor.terminate_child(NewYou.Persistence, Repo)

    try do
      nil = Process.whereis(Repo)
      nil = Oban.whereis(Oban)
      true = DateTime.before?(DateTime.utc_now(), due)
      Process.sleep(max(0, DateTime.diff(due, DateTime.utc_now(), :millisecond)) + 300)
      true = DateTime.after?(DateTime.utc_now(), due)
      nil = Process.whereis(Repo)
      nil = Oban.whereis(Oban)
      assert_quiet()
    after
      {:ok, _} = Supervisor.restart_child(NewYou.Persistence, Repo)
      {:ok, _} = Supervisor.restart_child(NewYou.Persistence, Oban)
    end

    restarted = Oban.whereis(Oban)
    true = is_pid(restarted) and restarted != oban
  end

  defp kill_live_repo do
    root = Process.whereis(NewYou.Supervisor)
    telemetry = Process.whereis(NewYouWeb.Telemetry)
    persistence = Process.whereis(NewYou.Persistence)
    repo = Process.whereis(Repo)
    oban = Oban.whereis(Oban)
    true = Enum.all?([root, telemetry, persistence, repo, oban], &is_pid/1)
    repo_monitor = Process.monitor(repo)
    oban_monitor = Process.monitor(oban)

    Process.exit(repo, :kill)

    await_process_exit(repo, repo_monitor, :killed)
    await_process_exit(oban, oban_monitor, :shutdown)

    # A supervisor call waits for the restart callback to finish.
    children = Supervisor.which_children(persistence)
    {Repo, new_repo, :supervisor, _} = List.keyfind(children, Repo, 0)
    {Oban, new_oban, :supervisor, _} = List.keyfind(children, Oban, 0)
    true = is_pid(new_repo) and new_repo != repo
    true = is_pid(new_oban) and new_oban != oban
    ^root = Process.whereis(NewYou.Supervisor)
    ^telemetry = Process.whereis(NewYouWeb.Telemetry)
    %{rows: [[1]]} = Repo.query!("SELECT 1", [], log: false)
  end

  defp await_process_exit(pid, monitor, reason) do
    receive do
      {:DOWN, ^monitor, :process, ^pid, ^reason} -> :ok
    after
      5_000 -> raise "expected persistence child to exit with #{inspect(reason)}"
    end
  end

  defp await_unattended_payment(accepted, reference, earliest_read, receive_timeout \\ 90_000) do
    id = accepted.attempt_id

    receive do
      {:verify, ^reference} -> :ok
    after
      receive_timeout -> raise "unattended Oban Verify did not reach the TLS receiver"
    end

    wait_for!(
      fn ->
        webhook_counts(accepted, reference) == [1, 1, 1, 1, 0] and
          completed_verify_jobs_since(id, earliest_read) == 1 and
          fulfilled_plan_right?(accepted.purchase_id)
      end,
      90_000
    )

    %{verify_after: nil} = Ash.get!(HostedDispatch, id, authorize?: false)
    ticks = completed_scheduler_jobs()
    wait_for!(fn -> completed_scheduler_jobs() > ticks end, 90_000)

    [1, 1, 1, 1, 0] = webhook_counts(accepted, reference)
    1 = completed_verify_jobs_since(id, earliest_read)
    assert_quiet()
  end

  defp completed_scheduler_jobs do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM oban_jobs WHERE worker = $1 AND state = 'completed'",
        [inspect(@verify_scheduler)],
        log: false
      )

    count
  end

  # A cron job can finish during the shared pause without making a request.
  # The recovered job must start after the applicable durable deadline.
  defp completed_verify_jobs_since(attempt_id, earliest_read) do
    %{rows: [[count]]} =
      Repo.query!(
        """
        SELECT count(*) FROM oban_jobs
        WHERE worker = $1 AND state = 'completed' AND args->'primary_key'->>'attempt_id' = $2
          AND attempted_at >= $3
        """,
        [inspect(@verify_worker), attempt_id, DateTime.to_naive(earliest_read)],
        log: false
      )

    count
  end

  defp fulfilled_plan_right?(purchase_id) do
    %{rows: [[true_or_false]]} =
      Repo.query!(
        """
        SELECT EXISTS (
          SELECT 1 FROM commerce_payment_consequences c
          JOIN entitlements_plan_rights r ON r.payment_id = c.payment_id
          WHERE c.purchase_id = $1 AND r.purchase_id = $1
            AND c.fulfilled_at IS NOT NULL AND r.state = 'held_unconsumed'
        )
        """,
        [Ecto.UUID.dump!(purchase_id)],
        log: false
      )

    true_or_false
  end

  defp wait_for!(check, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_observation!(check, deadline)
  end

  defp await_observation!(check, deadline) do
    cond do
      check.() ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        raise "timed out observing Oban recovery"

      true ->
        Process.sleep(250)
        await_observation!(check, deadline)
    end
  end

  defp prove_rejected_amounts(accepted, reference) do
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    canary = "offline_reusable_authorization_canary"

    payload =
      Map.put(payment_data(reference), :authorization, %{
        reusable: true,
        authorization_code: canary
      })

    cases = [
      {%{payload | amount: 39_899, requested_amount: 39_899}, "source_mismatch"},
      {%{payload | amount: 39_899}, "amount_mismatch"}
    ]

    for {{data, reason}, count} <- Enum.with_index(cases, 1) do
      {raw, signature} = sign_payment_data(data)

      logs =
        ExUnit.CaptureLog.capture_log(fn ->
          200 = post_webhook(raw, signature)

          %{rows: [[receipt_id]]} =
            Repo.query!(
              "SELECT id::text FROM commerce_hosted_payment_receipts WHERE reference = $1 AND source = 'webhook' AND state = 'pending'",
              [reference],
              log: false
            )

          :ok = Commerce.apply_hosted_payment_evidence(receipt_id)

          %{rows: [["quarantined", ^reason, false]]} =
            Repo.query!(
              """
              SELECT state, classification, strpos(to_jsonb(receipt)::text, $2) > 0
              FROM commerce_hosted_payment_receipts AS receipt WHERE id = $1
              """,
              [Ecto.UUID.dump!(receipt_id), canary],
              log: false
            )
        end)

      false = String.contains?(logs, canary)
      [^count, 0, 0, 0, 0] = webhook_counts(accepted, reference)
    end

    IO.puts(
      "DEV signed wrong amounts were quarantined without payment or authorization retention"
    )
  end

  defp signed_webhook(reference), do: sign_payment_data(payment_data(reference))

  defp prove_verify_observer_rejection(reference) do
    handler = {__MODULE__, make_ref()}
    {:ok, gate} = PaystackVerifyGate.acquire()

    :ok =
      :telemetry.attach(handler, [:finch, :request, :stop], &__MODULE__.count_transport/4, self())

    try do
      {:ok, settings} = PaystackTestIntegration.reconciliation_settings()
      false = PaystackCheckout.verify_paystack_test(reference, settings, gate)

      receive do
        :authorization_transport_event -> raise "Verify ran with a Finch observer attached"
      after
        0 -> :ok
      end

      assert_quiet()
    after
      :ok = :telemetry.detach(handler)
      :ok = PaystackVerifyGate.complete(gate, 0)
    end
  end

  def count_transport(_, _, _, owner), do: send(owner, :authorization_transport_event)

  defp prove_authorization_containment(canary, checkpoint, proof) do
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    handler = {__MODULE__, make_ref()}
    counters = :counters.new(2, [])
    prefix = [:new_you, :commerce, :paystack_test_payment]

    expected =
      case checkpoint do
        {event, metadata} -> {event, metadata}
        event when is_list(event) -> {event, %{}}
        event -> {prefix ++ [event], %{}}
      end

    events = [
      prefix ++ [:receipt],
      prefix ++ [:receipt_checkpoint],
      prefix ++ [:verify],
      prefix ++ [:verify_checkpoint],
      [:new_you, :commerce, :hosted_checkout, :http],
      @initialize_failure_event,
      [:new_you, :repo, :query]
    ]

    :ok =
      :telemetry.attach_many(
        handler,
        events,
        &__MODULE__.inspect_evidence_event/4,
        {canary, expected, counters}
      )

    logs =
      try do
        ExUnit.CaptureLog.capture_log(
          [formatter: Logger.default_formatter(metadata: :all)],
          proof
        )
      after
        :ok = :telemetry.detach(handler)
      end

    true = :counters.get(counters, 1) > 0
    0 = :counters.get(counters, 2)
    false = String.contains?(logs, canary)
    assert_provider_value_absent_from_database(canary)
  end

  def inspect_evidence_event(
        event,
        measurements,
        metadata,
        {canary, {checkpoint, expected}, counters}
      ) do
    if event == checkpoint and Map.take(metadata, Map.keys(expected)) == expected,
      do: :counters.add(counters, 1, 1)

    if :binary.match(:erlang.term_to_binary({measurements, metadata}), canary) != :nomatch do
      :counters.add(counters, 2, 1)
    end
  end

  defp assert_provider_value_absent_from_database(canary) do
    # The launcher has already verified this is the isolated CI job database.
    %{rows: [[true]]} =
      Repo.without_query_telemetry(fn ->
        Repo.query!(
          """
          SELECT NOT EXISTS (
            SELECT 1 FROM (
              SELECT to_jsonb(r) AS payload FROM commerce_hosted_payment_receipts r
              UNION ALL SELECT to_jsonb(d) FROM commerce_hosted_dispatches d
              UNION ALL SELECT to_jsonb(p) FROM commerce_plan_purchases p
              UNION ALL SELECT to_jsonb(p) FROM commerce_verified_payments p
              UNION ALL SELECT to_jsonb(c) FROM commerce_payment_consequences c
              UNION ALL SELECT to_jsonb(r) FROM entitlements_plan_rights r
              UNION ALL SELECT to_jsonb(e) FROM entitlements_assessment_credit_evidence e
              UNION ALL SELECT to_jsonb(j) FROM oban_jobs j
            ) retained WHERE strpos(payload::text, $1) > 0
          )
          """,
          [canary],
          log: false
        )
      end)
  end

  defp sign_payment_data(data, event \\ "charge.success") do
    raw = Jason.encode!(%{event: event, data: data})
    timestamp = Integer.to_string(System.system_time(:second))
    digest = :crypto.mac(:hmac, :sha512, @signing_key, [timestamp, ".", raw])
    {raw, "t=" <> timestamp <> ",v1=key:" <> Base.encode16(digest, case: :lower)}
  end

  defp prepare_verify_recovery(attempt, :exhausted) do
    %{verify_round: 6, verify_after: due_at} =
      Ash.update!(attempt, %{verify_round: 6, verify_after: DateTime.add(DateTime.utc_now(), -1)},
        action: :defer_verify,
        authorize?: false
      )

    true = DateTime.before?(due_at, DateTime.utc_now())
  end

  defp prepare_verify_recovery(attempt, :legacy) do
    # Reproduce the stored shape of a claim made before schedules were unconditional.
    %{verify_round: 0, verify_after: nil} =
      Ash.update!(attempt, %{}, action: :close_verify, authorize?: false)

    scheduler = NewYou.Commerce.Schedulers.VerifyPaystackTestReference
    id = attempt.attempt_id
    false = Enum.any?(scheduler.stream(HostedDispatch, nil, nil), &(&1.attempt_id == id))

    Code.require_file(
      "priv/repo/migrations/20261129140000_schedule_legacy_paystack_test_claims.exs"
    )

    # The disposable job database has already run every migration.
    :ok = Ecto.Migrator.down(Repo, @backfill_version, @backfill, log: false)
    :ok = Ecto.Migrator.up(Repo, @backfill_version, @backfill, log: false)
  end

  defp transaction_id(:exhausted), do: @transaction
  defp transaction_id(:legacy), do: @transaction - 1
  defp transaction_id(:webhook_commit_failure), do: @transaction - 2
  defp transaction_id(:unattended_recovery), do: @transaction - 3
  defp transaction_id(:webhook_first), do: @transaction - 4
  defp transaction_id(:concurrent_confirmation), do: @transaction - 5
  defp transaction_id(:restart_recovery), do: @transaction - 6
  defp transaction_id(:temporary_verify_failures), do: @transaction - 7
  defp transaction_id(:verify_worker_exit), do: @transaction - 8
  defp transaction_id(:cooldown_first), do: @transaction - 9
  defp transaction_id(:cooldown_second), do: @transaction - 10
  defp transaction_id(:provider_identity_first), do: @transaction - 11
  defp transaction_id(:provider_identity_second), do: @transaction - 12
  defp transaction_id(:failure_evidence), do: @transaction - 13
  defp transaction_id(:initialize_failure), do: @transaction - 14
  defp transaction_id(:initialize_write_failure), do: @transaction - 15
  defp transaction_id(:unexpected_repo_exit), do: @transaction - 16
  defp transaction_id(:checkout_outage), do: @transaction - 17
  defp transaction_id(:cooldown_third), do: @transaction - 18
  defp transaction_id(:cooldown_fourth), do: @transaction - 19
  defp transaction_id(:cooldown_fifth), do: @transaction - 20

  defp make_verify_due(id) do
    attempt = Ash.get!(HostedDispatch, id, authorize?: false)

    Ash.update!(
      attempt,
      %{verify_round: attempt.verify_round, verify_after: DateTime.add(DateTime.utc_now(), -1)},
      action: :defer_verify,
      authorize?: false
    )
  end

  defp assert_verify_not_scheduled(attempt_id) do
    :ok = @verify_scheduler.perform(%Oban.Job{args: %{}})
    [] = available_verify_jobs(attempt_id)
    :ok = HostedPaymentEvidence.verify_due(attempt_id)
    assert_quiet()
  end

  defp perform_due_verify(attempt_id) do
    job = queue_due_verify(attempt_id)
    :ok = Task.await(Task.async(fn -> @verify_worker.perform(job) end), 8_000)
    :ok = Oban.cancel_job(job.id)
  end

  defp queue_due_verify(attempt_id) do
    :ok = @verify_scheduler.perform(%Oban.Job{args: %{}})
    [[job_id]] = available_verify_jobs(attempt_id)
    Repo.get!(Oban.Job, job_id)
  end

  defp available_verify_jobs(attempt_id) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT id FROM oban_jobs WHERE worker = $1 AND state = 'available'
          AND args->'primary_key'->>'attempt_id' = $2
        """,
        [inspect(@verify_worker), attempt_id],
        log: false
      )

    rows
  end

  defp prove_runner_source_guards do
    alias NewYou.Commerce.PaystackCampaign

    # Enable only the runner's entry guard. Invalid source identities must fail
    # before transport, even with the DEV checkout settings already loaded.
    nil = Application.get_env(:new_you, :campaign_binding)
    Application.put_env(:new_you, :campaign_binding, %{proof: :invalid_source})

    try do
      {:error, _} = PaystackCampaign.qualify_primary(%{}, Ecto.UUID.generate())
      {:error, _} = PaystackCampaign.qualify_secondary(Ecto.UUID.generate(), Ecto.UUID.generate())
      assert_quiet()
    after
      Application.delete_env(:new_you, :campaign_binding)
    end
  end

  defp prove_loopback_webhook(raw, signature) do
    endpoint = NewYouWeb.Endpoint
    original = Application.fetch_env!(:new_you, endpoint)
    adapter = Bandit.PhoenixAdapter
    {:error, _} = adapter.server_info(endpoint, :http)
    true = Oban.config().testing == :manual

    options =
      NewYou.CampaignBinding.receiver_options(true)
      |> Keyword.put(:http, ip: {127, 0, 0, 1}, port: 0)

    :ok = Supervisor.terminate_child(NewYou.Supervisor, endpoint)
    Application.put_env(:new_you, endpoint, Keyword.merge(original, options))

    try do
      {:ok, _} = Supervisor.restart_child(NewYou.Supervisor, endpoint)
      {:ok, {{127, 0, 0, 1}, port}} = adapter.server_info(endpoint, :http)

      post = fn body, header ->
        {:ok, %Req.Response{status: status}} =
          Req.post("http://127.0.0.1:#{port}/api/webhooks/paystack",
            body: body,
            headers: [{"content-type", "application/json"}, {"paystack-signature", header}],
            retry: false,
            redirect: false
          )

        status
      end

      prove_webhook_denials(post, raw, signature)
      200 = post.(raw, signature)
      200 = post.(raw, signature)

      unidentified_refund = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

      {refund_raw, refund_signature} =
        sign_payment_data(
          %{
            reference: unidentified_refund,
            refund_reference: nil,
            transaction_reference: "excess-" <> unidentified_refund,
            integration: String.to_integer(@webhook_integration),
            id: "123456",
            domain: "test",
            currency: "ZAR",
            amount: 39_900,
            status: "processed"
          },
          "refund.processed"
        )

      assert_unconfigured_refund_webhook(post, refund_raw, refund_signature)

      401 = post.(refund_raw <> " ", refund_signature)
      400 = post.(refund_raw, refund_signature)
      400 = post.(refund_raw, refund_signature)

      query =
        Ash.Query.filter(
          NewYou.Commerce.PaystackRefundReceipt,
          digest == ^:crypto.hash(:sha256, refund_raw)
        )

      {:ok, false} = Ash.exists(query, authorize?: false)
      :ok = Supervisor.terminate_child(NewYou.Supervisor, endpoint)
      {:error, :econnrefused} = :gen_tcp.connect({127, 0, 0, 1}, port, [], 1_000)
    after
      Supervisor.terminate_child(NewYou.Supervisor, endpoint)
      Application.put_env(:new_you, endpoint, original)
      {:ok, _} = Supervisor.restart_child(NewYou.Supervisor, endpoint)
    end

    {:error, _} = adapter.server_info(endpoint, :http)
    assert_quiet()
    IO.puts("DEV signed webhook reached the loopback listener and stopped cleanly")
  end

  defp prove_webhook_denials(post, raw, signature) do
    event = Jason.decode!(raw)
    ordered = Jason.decode!(raw, objects: :ordered_objects)
    reordered = ordered |> Enum.reverse() |> Jason.OrderedObject.new() |> Jason.encode!()
    true = reordered != raw and Jason.decode!(reordered) == event

    changed = event |> update_in(["data", "id"], &(&1 + 1)) |> Jason.encode!()
    {prefix, digit} = String.split_at(signature, -1)
    invalid = prefix <> if(digit == "0", do: "1", else: "0")

    baseline = webhook_state()

    for {control, body, header} <- [
          {"whitespace", raw <> " ", signature},
          {"EV021-01 key order", reordered, signature},
          {"EV021-02 transaction ID", changed, signature},
          {"EV021-03 invalid v1 signature", raw, invalid}
        ] do
      401 = post.(body, header)
      ^baseline = webhook_state()
      IO.puts("DEV #{control}: HTTP 401, durable webhook and owner state unchanged")
    end
  end

  # Compare every row across references in one snapshot. Keep row contents out of proof logs.
  defp webhook_state do
    tables = ~w(
      commerce_hosted_payment_receipts commerce_paystack_refund_receipts
      commerce_paystack_dispute_receipts commerce_paystack_dispute_exceptions
      commerce_paystack_refund_unresolved_observations commerce_reconciliation_observations
      commerce_hosted_dispatches commerce_verified_payments commerce_payment_consequences
      entitlements_plan_rights entitlements_assessment_credit_evidence
    )

    sql =
      Enum.map_join(tables, " UNION ALL ", fn table ->
        "SELECT '#{table}', sha256(convert_to(to_jsonb(r)::text, 'UTF8')) FROM #{table} r"
      end)

    Repo.query!(sql <> " ORDER BY 1, 2", [], log: false).rows
  end

  defp assert_unconfigured_refund_webhook(post, raw, signature) do
    integration = System.fetch_env!(@webhook_integration_env)
    System.delete_env(@webhook_integration_env)

    try do
      503 = post.(raw, signature)
      401 = post.(raw <> " ", signature)
    after
      System.put_env(@webhook_integration_env, integration)
    end
  end

  defp post_webhook(raw, signature) do
    Plug.Test.conn("POST", "/api/webhooks/paystack", raw)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Plug.Conn.put_req_header("paystack-signature", signature)
    |> NewYouWeb.Endpoint.call([])
    |> Map.fetch!(:status)
  end

  defp paystack_dispute_job_count do
    workers = [
      Oban.Worker.to_string(NewYou.Commerce.Workers.ReadPaystackDisputeCase),
      Oban.Worker.to_string(NewYou.Commerce.Workers.DeliverPaystackDisputeCase)
    ]

    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM oban_jobs WHERE worker IN ($1, $2)",
        workers,
        log: false
      )

    count
  end

  defp register_payer do
    id = Ecto.UUID.generate()
    email = "checkout-#{id}@example.test"
    password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    legal = Application.fetch_env!(:new_you, :identity_registration_legal_versions)

    input =
      Map.merge(legal, %{
        operation_id: id,
        first_name: "Proof",
        surname: "Participant",
        email: email,
        password: password,
        preferred_language: :en,
        confirmed_age_18?: true
      })

    {:ok, registration} = Identity.register(input)
    {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    {:ok, credentials} = Identity.authenticate_password(email, password)
    %{account_id: registration.account_id, credentials: credentials}
  end

  defp configure_checkout(attempt_id) do
    System.put_env(%{
      "NEW_YOU_PAYSTACK_TEST_ENABLED" => "true",
      "NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID" => attempt_id,
      "NEW_YOU_PAYSTACK_TEST_RESTRICTED_KEY" => "rk_test_dev_proof_canary",
      "NEW_YOU_PAYSTACK_TEST_EMAIL" => "checkout-dev-proof@example.test",
      "NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED" => "false",
      "NEW_YOU_PAYSTACK_TEST_WEBHOOK_MODE" => "v1",
      "NEW_YOU_PAYSTACK_TEST_WEBHOOK_SIGNING_SECRET" => @signing_key,
      @webhook_integration_env => @webhook_integration,
      "NEW_YOU_PAYSTACK_TEST_CAPABILITY_KEY" => Base.encode64(:crypto.strong_rand_bytes(32))
    })
  end

  def init(owner), do: owner

  def call(
        %Plug.Conn{
          method: "POST",
          request_path: "/transaction/initialize",
          host: "api.paystack.co"
        } = conn,
        owner
      ) do
    ["Bearer rk_test_dev_proof_canary"] = Plug.Conn.get_req_header(conn, "authorization")
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    %{"reference" => reference} = payload = Jason.decode!(body)

    true =
      payload == %{
        "amount" => 39_900,
        "currency" => "ZAR",
        "channels" => ["card"],
        "email" => "checkout-dev-proof@example.test",
        "reference" => reference
      }

    # This request handler is a separate process, using a regular pool checkout.
    %{rows: [[backend, claim_id]]} =
      Repo.query!(
        "SELECT pg_backend_pid(), claim_id::text FROM commerce_hosted_dispatches WHERE reference = $1",
        [reference],
        log: false
      )

    send(owner, {:initialize, reference, backend, claim_id})

    initialize_response(conn, reference, System.get_env("NEWYOU_DEV_PROOF_INITIALIZE_ERROR"))
  end

  def call(
        %Plug.Conn{method: "GET", path_info: ["transaction", "verify", reference]} = conn,
        owner
      ) do
    ["Bearer rk_test_dev_proof_canary"] = Plug.Conn.get_req_header(conn, "authorization")

    if System.get_env("NEWYOU_DEV_PROOF_HELD_VERIFY") == reference do
      send(owner, {:held_verify, reference, self()})

      receive do
        {:release_verify, ^reference} -> :ok
      after
        5_000 -> :ok
      end

      if System.get_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE") == "429",
        do: verify_response(conn, reference),
        else: Plug.Conn.send_resp(conn, 503, "")
    else
      send(owner, {:verify, reference})
      verify_response(conn, reference)
    end
  end

  def call(%Plug.Conn{method: "GET", request_path: path} = conn, owner)
      when path in ["/transaction", "/refund"] do
    NewYou.Proof.ListCompatibility.call(conn, owner)
  end

  def call(conn, owner) do
    send(owner, :unexpected_http_request)
    Plug.Conn.send_resp(conn, 400, "")
  end

  defp initialize_response(conn, _reference, "true") do
    Plug.Conn.send_resp(
      conn,
      400,
      Jason.encode!(%{
        status: false,
        type: "validation_error",
        code: "invalid_params",
        message: "initialize-response-private-canary"
      })
    )
  end

  defp initialize_response(conn, reference, nil) do
    Plug.Conn.send_resp(
      conn,
      200,
      Jason.encode!(%{
        status: true,
        data: %{
          reference: reference,
          access_code: "dev-proof-canary",
          authorization_url: @checkout_url
        }
      })
    )
  end

  defp verify_response(conn, reference) do
    verify_response(conn, reference, System.get_env("NEWYOU_DEV_PROOF_VERIFY_RESPONSE"))
  end

  defp verify_response(conn, _reference, "edge_denial") do
    conn
    |> Plug.Conn.put_resp_header("server", "cloudflare")
    |> Plug.Conn.put_resp_header("cf-ray", "synthetic-ray")
    |> Plug.Conn.put_resp_header("content-type", "application/problem+json")
    |> Plug.Conn.send_resp(
      403,
      Jason.encode!(%{status: 403, error_code: 1010, detail: @verify_denial_canary})
    )
  end

  defp verify_response(conn, _reference, "permission_denial") do
    conn
    |> Plug.Conn.put_resp_header("server", "cloudflare")
    |> Plug.Conn.put_resp_header("cf-ray", "synthetic-ray")
    |> Plug.Conn.put_resp_header("content-type", "application/json")
    |> Plug.Conn.send_resp(
      403,
      Jason.encode!(%{
        status: false,
        message: "Restricted key not permitted " <> @verify_denial_canary
      })
    )
  end

  defp verify_response(conn, _reference, "html_denial") do
    conn
    |> Plug.Conn.put_resp_header("content-type", "text/html")
    |> Plug.Conn.send_resp(403, "<html>" <> @verify_denial_canary <> "</html>")
  end

  defp verify_response(conn, reference, response) do
    case response do
      "404" ->
        Plug.Conn.send_resp(conn, 404, "")

      "429" ->
        conn
        |> Plug.Conn.put_resp_header("x-ratelimit-reset", "3600")
        |> Plug.Conn.put_resp_header("retry-after", "120")
        |> Plug.Conn.send_resp(429, "")

      "503" ->
        Plug.Conn.send_resp(conn, 503, "")

      "missing_requested_amount" ->
        data = reference |> payment_data() |> Map.delete(:requested_amount)
        Plug.Conn.send_resp(conn, 200, Jason.encode!(%{status: true, data: data}))

      "insufficient_funds" ->
        data =
          reference
          |> payment_data()
          |> Map.merge(%{
            status: "failed",
            gateway_response_code: "insufficient_funds",
            response_code: "51",
            gateway_response: "failure-response-private-canary"
          })

        Plug.Conn.send_resp(conn, 200, Jason.encode!(%{status: true, data: data}))

      nil ->
        data =
          case System.get_env("NEWYOU_DEV_PROOF_VERIFY_AUTHORIZATION") do
            nil -> payment_data(reference)
            canary -> payment_data_with_authorization(reference, canary)
          end

        Plug.Conn.send_resp(
          conn,
          200,
          Jason.encode!(%{status: true, data: data})
        )
    end
  end

  defp payment_data(reference) do
    %{
      id: System.fetch_env!("NEWYOU_DEV_PROOF_TRANSACTION") |> String.to_integer(),
      domain: "test",
      status: "success",
      reference: reference,
      amount: 39_900,
      requested_amount: 39_900,
      currency: "ZAR",
      channel: "card"
    }
  end

  defp payment_data_with_authorization(reference, canary) do
    Map.put(payment_data(reference), :authorization, %{reusable: true, authorization_code: canary})
  end

  defp assert_quiet do
    receive do
      {:initialize, _, _, _} -> raise "unexpected Initialize"
      {:verify, _} -> raise "unexpected Verify"
      {:held_verify, _, _} -> raise "unexpected held Verify"
      {:read, _} -> raise "unexpected List request"
      :unexpected_http_request -> raise "unexpected HTTP request"
    after
      100 -> :ok
    end
  end
end

case System.argv() do
  [directory] ->
    NewYou.Proof.DevelopmentCheckout.run(directory)

  [directory, group] when group in ["fast", "worker", "postgres", "repo-exit"] ->
    NewYou.Proof.DevelopmentCheckout.run(directory, group)

  ["restart", stage, purchase, reference] ->
    NewYou.Proof.DevelopmentCheckout.run_restart_stage(stage, purchase, reference)
end
