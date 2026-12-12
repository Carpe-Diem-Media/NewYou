defmodule NewYou.Commerce.IntegratedWorkloadTest do
  use ExUnit.Case, async: false

  # Freeze before capture: A and B each owe one Plan to the accepted recipient.
  # Unverified attempts contribute nothing. A processed full Plan refund effective
  # by cutoff removes both sides of that key. Expected original 2/2, revised 1/1.
  @window 900
  test "IW-05 counts distinct verified obligations, preserving missing and late facts" do
    t = ~U[2026-01-01 00:00:00Z]
    cutoff = DateTime.add(t, @window)
    cohort = [:a, :b]
    assert report(cohort, [], [], [], cutoff) == {0, 0, 0, nil}
    assert report(cohort, [a: t], :unknown, [], cutoff) == :unknown
    assert report(cohort, :unknown, [], [], cutoff) == :unknown
    payments = [a: t, b: t, b: t]
    original = report(cohort, payments, [a: t], [], cutoff)
    assert original == {1, 2, 1, 50.0}
    late = DateTime.add(cutoff, 1)
    assert report(cohort, payments, [a: t, b: late], [], late) == original
    arrived = [a: t, b: cutoff, b: cutoff]
    assert report(cohort, payments, arrived, [a: late], cutoff) == {2, 2, 0, 100.0}
    assert report(cohort, payments, arrived, [a: late], late) == {1, 1, 0, 100.0}
  end

  # Matured views only. Absence from a known owner snapshot differs from unavailable truth.
  defp report(_, _, :unknown, _, _), do: :unknown
  defp report(_, :unknown, _, _, _), do: :unknown

  defp report(cohort, payments, grants, corrections, cutoff) do
    eligible =
      for {key, verified} <- Enum.uniq(payments),
          key in cohort,
          not DateTime.after?(DateTime.add(verified, @window), cutoff),
          not Enum.any?(corrections, fn {source, at} ->
            source == key and not DateTime.after?(at, cutoff)
          end),
          into: %{},
          do: {key, verified}

    hits =
      Enum.count(eligible, fn {key, verified} ->
        Enum.any?(grants, fn {source, granted} ->
          source == key and not DateTime.before?(granted, verified) and
            not DateTime.after?(granted, DateTime.add(verified, @window))
        end)
      end)

    total = map_size(eligible)
    {hits, total, total - hits, if(total > 0, do: 100 * hits / total)}
  end

  # Only the isolated launcher supplies a disposable database and loopback namespace.
  if System.get_env("WELL288_LOOPBACK") == "1" do
    use AshOban.Test, repo: NewYou.Repo
    import NewYou.Commerce.OfferFixtures
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{Commerce, Repo}

    alias NewYou.Commerce.{
      HostedCheckout,
      HostedDispatch,
      HostedPaymentReceipt,
      OfferAdmission,
      PaymentConsequence,
      VerifiedPayment
    }

    alias NewYou.Commerce.HostedCheckoutReceiver, as: Receiver
    alias NewYou.Entitlements.PlanRight
    alias NewYou.Proof.P805
    require Ash.Query

    @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
    @amount 47_500
    @request 5_000
    @lock 1_000
    # Pinned TEST transport: 500 ms connect/pool/receive, 1 s request.
    # Two Initialize POSTs, two A Verify reads (503 then success), zero B reads.
    @interrupt 100
    @hold 400
    @drain 5_000
    @wall 20_000
    @events [
      [:new_you, :commerce, :hosted_checkout, :checkpoint],
      [:new_you, :commerce, :fixture_payment, :verify_checkpoint],
      [:new_you, :commerce, :fixture_payment, :verify],
      [:new_you, :commerce, :hosted_checkout, :http]
    ]

    @tag timeout: 30_000
    test "IW-01–04 signed replay overlaps a claim race and a reserved Verify interruption" do
      assert Repo.config()[:hostname] == "127.0.0.1"
      assert Repo.config()[:pool_size] == 10
      assert Application.fetch_env!(:new_you, Oban)[:testing] == :manual
      assert Application.fetch_env!(:new_you, Oban)[:queues][:commerce_fixture] == 2
      previous = Application.fetch_env(:new_you, :fixture_webhook_key)
      key = :crypto.strong_rand_bytes(32)
      Application.put_env(:new_you, :fixture_webhook_key, key)

      on_exit(fn ->
        case previous do
          :error -> Application.delete_env(:new_you, :fixture_webhook_key)
          {:ok, old} -> Application.put_env(:new_you, :fixture_webhook_key, old)
        end
      end)

      P805.with_credential_fixture(fn ->
        if System.get_env("GITHUB_ACTIONS") == "true" do
          assert [[marker]] = Repo.query!("SELECT current_setting('newyou.p815_job', true)").rows
          assert marker == System.fetch_env!("P815_JOB_DATABASE")
        else
          assert [[marker]] =
                   Repo.query!(
                     "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname=current_database()"
                   ).rows

          assert marker == "newyou-disposable:" <> System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
        end

        assert {:ok, interfaces} = :inet.getifaddrs()

        assert Enum.all?(interfaces, fn {name, opts} ->
                 name == ~c"lo" or :up not in opts[:flags]
               end)

        publish!(:plan, %{amount_minor: @amount, plan_list_minor: @amount})
        a = plan(:a)
        b = plan(:b)
        assert a.id != b.id and a.ref != b.ref and a.tx != b.tx
        parent = self()
        reads = :atomics.new(1, [])

        reply = fn
          %{path_info: ["transaction", "initialize"]} = conn, payload ->
            Receiver.success(conn, payload)

          %{path_info: ["transaction", "verify", ref]} = conn, _ when ref == a.ref ->
            case :atomics.add_get(reads, 1, 1) do
              1 ->
                send(parent, {:held, self(), now()})

                receive do
                  :interrupt -> send(parent, {:released, now()})
                after
                  @hold -> raise "Verify release deadline"
                end

                Plug.Conn.send_resp(conn, 503, "")

              2 ->
                Receiver.json(conn, 200, %{status: true, data: data(a)})
            end

          %{path_info: ["refund"]} = conn, _ ->
            Plug.Conn.send_resp(conn, 409, "")
        end

        Receiver.with_bound_receiver(reply, fn listener, tag ->
          start = now()

          assert {:ok, %{status: :retained}} =
                   timed(:purchase, nil, fn -> initialize(b, listener) end)

          b_claim = dispatch(b).claim_id
          assert is_binary(b_claim)
          callback = fn -> ingest(key, b) end
          race(a, listener, callback)
          assert {:ok, %{status: :retained}} = initialize(a, listener)
          assert {:ok, %{status: :retained}} = initialize(b, listener)
          assert %{claim_id: claim, reference: ref} = dispatch(a)
          assert is_binary(claim) and ref == a.ref
          assert [receipt] = receipts(b)
          assert receipt.state == :pending
          assert {2, 1, 0} = snapshot(:before, [a, b])
          before_verify = DateTime.utc_now()
          verify = independent(fn -> worker(dispatch(a), :verify_fixture_reference) end)
          assert_receive {:held, receiver, held}, @request
          assert %{verify_round: 1, verify_after: due, claim_id: ^claim} = dispatch(a)
          assert DateTime.diff(due, before_verify, :millisecond) in 30_000..31_000
          assert DateTime.after?(due, DateTime.utc_now())
          probe(a)
          empty(a)
          callback.()
          {admit_start, admit_end} = worker(receipt, :process_fixture_receipt)
          assert {1, 0, 1} = snapshot(:held, [a, b])
          [pending] = consequences(b)
          {grant_start, grant_end} = worker(pending, :deliver_plan_payment)
          b_result = settled(b)
          callback.()
          Process.sleep(max(0, @interrupt - div(now() - held, 1000)))
          send(receiver, :interrupt)
          assert_receive {:released, released}, @request
          assert (released - held) in (@interrupt * 1000)..(@hold * 1000)
          assert held < admit_start and admit_end <= grant_start and grant_end < released
          log(:held_interval, {held, released})
          {verify_pid, {from, to}} = Task.await(verify, @request)
          assert verify_pid != backend()
          assert from < held and released < to
          # Direct perform_job calls have no scheduler queue. Both B intervals are
          # nested within A, and distinct from one another.
          log(:manual_workers, %{peak_active: 2, queued: 0})
          log(:verify_us, {to - from, released - held, to - from - (released - held)})

          assert %{
                   verify_round: 1,
                   verify_after: ^due,
                   latest_verify_reason: :verification_unavailable
                 } = dispatch(a)

          assert [%{state: :unresolved, classification: :unavailable}] = receipts(a)
          empty(a)
          assert settled(b) == b_result
          assert {1, 0, 0} = snapshot(:interrupted, [a, b])
          assert DateTime.before?(DateTime.utc_now(), due)
          assert :ok = Commerce.HostedPaymentEvidence.verify_due(a.attempt)
          assert :atomics.get(reads, 1) == 1
          assert %{verify_after: ^due, verify_round: 1} = dispatch(a)
          assert [%{id: saved}] = receipts(b)
          assert saved == receipt.id
          log(:retry_due, due)
          recovery = now()

          Ash.update!(dispatch(a), %{verify_after: DateTime.add(DateTime.utc_now(), -1)},
            action: :defer_verify,
            authorize?: false
          )

          worker(dispatch(a), :verify_fixture_reference)
          [consequence] = consequences(a)
          worker(consequence, :deliver_plan_payment)
          assert %{verify_round: 2, verify_after: nil, claim_id: ^claim} = dispatch(a)
          assert dispatch(b).verify_after == nil
          assert %{verify_round: 0, claim_id: ^b_claim} = dispatch(b)
          assert :atomics.get(reads, 1) == 2
          a_result = settled(a)
          b_dispatch = dispatch(b)
          b_receipts = receipts(b)
          assert :ok = Commerce.apply_hosted_payment_evidence(receipt.id)
          assert {:ok, _} = Commerce.deliver_plan_payment_consequence(pending.id)
          assert settled(b) == b_result
          assert settled(a) == a_result
          assert dispatch(b) == b_dispatch and receipts(b) == b_receipts
          assert {0, 0, 0} = snapshot(:drained, [a, b])
          elapsed(:drain, recovery, @drain)
          wire(tag, a, b)
          metric(a, b, a_result, b_result, key)
          elapsed(:wall, start, @wall)
        end)
      end)
    end

    defp plan(name) do
      payer = verified_party()
      recipient = verified_party()
      authority = parties(payer, recipient)

      assert {:ok, accepted} =
               OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

      assert {:ok, %{reference: ref}} =
               HostedCheckout.prepare(payer.credentials, accepted, @scope)

      %{
        name: name,
        payer: payer,
        recipient: recipient.account_id,
        accepted: accepted,
        id: accepted.purchase_id,
        attempt: accepted.attempt_id,
        ref: ref,
        tx: large_provider_id()
      }
    end

    defp data(s),
      do: %{
        reference: s.ref,
        id: String.to_integer(s.tx),
        amount: @amount,
        currency: "ZAR",
        status: "success",
        provider: "paystack",
        integration: "local_fixture",
        environment: "test"
      }

    defp initialize(s, listener) do
      start = now()
      result = HostedCheckout.initialize(s.payer.credentials, s.accepted, @scope, listener)
      elapsed({:initialize, s.name}, start, @request)
      result
    end

    defp ingest(key, b) do
      signed(key, "charge.success", data(b))
      assert [%{source: :webhook}] = receipts(b)
    end

    defp signed(key, event, data) do
      body = Jason.encode!(%{event: event, data: data})
      signature = :crypto.mac(:hmac, :sha512, key, body) |> Base.encode16(case: :lower)
      start = now()

      conn =
        Plug.Test.conn(:post, "/__test/commerce/fixture-webhook", body)
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_req_header("x-newyou-fixture-signature", signature)
        |> NewYouWeb.Endpoint.call([])

      assert conn.status == 202
      elapsed(event, start, @lock)
    end

    defp independent(fun) do
      Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> {backend(), fun.()} end) end)
    end

    defp backend, do: hd(hd(Repo.query!("SELECT pg_backend_pid()").rows))

    defp race(a, listener, callback) do
      observer = self()

      contender = fn pause ->
        independent(fn ->
          send(observer, {:contender, self(), backend()})

          receive do
            :start -> timed(:purchase, pause, fn -> initialize(a, listener) end)
          after
            @request -> flunk("contender deadline")
          end
        end)
      end

      winner = contender.(observer)
      loser = contender.(nil)
      w = winner.pid
      l = loser.pid
      assert_receive {:contender, ^w, first}, @request
      assert_receive {:contender, ^l, second}, @request
      assert length(Enum.uniq([first, second, backend()])) == 3
      send(w, :start)
      assert_receive :claim_written, @request
      send(l, :start)
      blocked(first, second, now())
      log(:blocked, {first, second, now()})
      pressure(:race)
      callback.()
      callback.()
      assert [[true]] = blocking(first, second)
      assert dispatch(a).claim_id == nil
      send(w, :release)
      assert {^first, {:ok, %{status: :retained}}} = Task.await(winner, @request)
      assert {^second, {:ok, %{status: state}}} = Task.await(loser, @request)
      assert state in [:ambiguous, :retained]
    end

    defp blocking(holder, waiter),
      do:
        Repo.query!("SELECT $1::integer = ANY(pg_blocking_pids($2::integer))", [holder, waiter]).rows

    defp blocked(holder, waiter, start) do
      assert now() - start < @lock * 1000

      unless blocking(holder, waiter) == [[true]] do
        Process.sleep(2)
        blocked(holder, waiter, start)
      end
    end

    defp probe(a) do
      start = now()

      assert {:ok, :free} =
               Repo.transaction(fn ->
                 assert [[1]] =
                          Repo.query!(
                            "SELECT 1 FROM commerce_plan_purchases WHERE id=$1 FOR UPDATE NOWAIT",
                            [Ecto.UUID.dump!(a.id)]
                          ).rows

                 assert [[1]] =
                          Repo.query!(
                            "SELECT 1 FROM commerce_hosted_dispatches WHERE attempt_id=$1 AND verify_round=1 FOR UPDATE NOWAIT",
                            [Ecto.UUID.dump!(a.attempt)]
                          ).rows

                 :free
               end)

      elapsed(:probe, start, @lock)
    end

    defp timed(kind, pause, fun) do
      id = make_ref()
      :ok = :telemetry.attach_many(id, @events, &__MODULE__.checkpoint/4, {self(), pause, id})

      try do
        began = now()
        result = fun.()
        duration = now() - began
        events = Process.get(id, %{})

        {start, acquired, released} =
          case kind do
            :purchase ->
              {events.purchase_wait, events.purchase_acquired, events.purchase_released}

            :reservation ->
              {events.reservation_wait, events.reservation_acquired, events.reservation_released}
          end

        assert start <= acquired and acquired <= released
        assert released - start < @lock * 1000
        log(kind, {acquired - start, released - acquired})

        if kind == :reservation or events[:claim_written] do
          assert events.http_us in 1..1_000_000
          assert duration - events.http_us < @lock * 1000
          log({kind, :http_internal_us}, {events.http_us, duration - events.http_us})
        end

        result
      after
        :telemetry.detach(id)
        Process.delete(id)
      end
    end

    def checkpoint(_, %{duration: duration}, _, {pid, _, id}) when pid == self() do
      us = System.convert_time_unit(duration, :native, :microsecond)
      Process.put(id, Map.put(Process.get(id, %{}), :http_us, us))
    end

    def checkpoint(_, _, meta, {pid, pause, id}) when pid == self() do
      stage = meta[:stage] || meta[:outcome]
      Process.put(id, Map.put_new(Process.get(id, %{}), stage, now()))

      if stage == :claim_written and is_pid(pause) do
        send(pause, :claim_written)

        receive do
          :release -> :ok
        after
          @lock -> exit(:claim_timeout)
        end
      end
    end

    def checkpoint(_, _, _, _), do: :ok

    defp worker(record, trigger) do
      job = AshOban.build_trigger(record, trigger) |> Ecto.Changeset.apply_changes()
      start = now()
      worker = AshOban.Info.oban_trigger(record.__struct__, trigger).worker
      run = fn -> perform_job(worker, job.args) end

      result =
        if trigger == :verify_fixture_reference, do: timed(:reservation, nil, run), else: run.()

      assert result == :ok
      finish = now()
      assert finish - start < @request * 1000
      log(trigger, {start, finish})
      {start, finish}
    end

    defp pressure(stage) do
      [%{ready_conn_count: ready, checkout_queue_length: waiting} | _] =
        DBConnection.get_connection_metrics(Ecto.Adapter.lookup_meta(Repo).pid,
          pool: DBConnection.Ownership
        )

      assert ready in 1..10 and waiting == 0
      log(stage, %{checked_out: 10 - ready, queued: waiting})
    end

    defp snapshot(stage, subjects) do
      pressure(stage)
      # Round one moves eligibility forward 30 s. Keep the reservation age
      # separate from due age while the interrupted obligation is outstanding.
      due = for s <- subjects, d = dispatch(s), at = d.verify_after, do: {at, d.verify_round}
      pending = for s <- subjects, r <- receipts(s), r.state == :pending, do: r.received_at

      owed =
        for s <- subjects,
            c <- consequences(s),
            is_nil(c.fulfilled_at),
            do: hd(payments(s)).verified_at

      clock = DateTime.utc_now()

      verify_origins = for {at, round} <- due, do: DateTime.add(at, -30 * round)

      log(
        {stage, :eligible_verify},
        Enum.count(due, fn {at, _} -> not DateTime.after?(at, clock) end)
      )

      for {kind, times} <- [verify: verify_origins, admission: pending, consequence: owed] do
        age = times |> Enum.map(&DateTime.diff(clock, &1, :millisecond)) |> Enum.max(fn -> 0 end)

        log(
          {stage, kind},
          {length(times), max(0, age)}
        )
      end

      {length(due), length(pending), length(owed)}
    end

    defp dispatch(s) do
      d = Ash.get!(HostedDispatch, s.attempt, authorize?: false)
      assert d.reference == s.ref
      d
    end

    defp receipts(s),
      do:
        HostedPaymentReceipt
        |> Ash.Query.filter(reference == ^s.ref or requested_reference == ^s.ref)
        |> Ash.read!(authorize?: false)

    defp payments(s),
      do:
        VerifiedPayment |> Ash.Query.filter(purchase_id == ^s.id) |> Ash.read!(authorize?: false)

    defp consequences(s),
      do:
        PaymentConsequence
        |> Ash.Query.filter(purchase_id == ^s.id)
        |> Ash.read!(authorize?: false)

    defp rights(s),
      do: PlanRight |> Ash.Query.filter(purchase_id == ^s.id) |> Ash.read!(authorize?: false)

    defp empty(s) do
      assert payments(s) == [] and consequences(s) == [] and rights(s) == []
    end

    defp settled(s) do
      assert [payment] = payments(s)
      assert payment.collection_kind == :primary and payment.fixture_transaction_id == s.tx

      assert Enum.any?(
               receipts(s),
               &(&1.id == payment.fixture_receipt_id and &1.state == :qualified)
             )

      assert [c] = consequences(s)
      assert c.payment_id == payment.id and is_struct(c.fulfilled_at, DateTime)
      assert [right] = rights(s)
      assert right.payment_id == payment.id and right.recipient_id == s.recipient
      assert right.component == :plan and right.state == :held_unconsumed

      assert [] ==
               Ash.read!(
                 Ash.Query.filter(
                   NewYou.Entitlements.AssessmentCreditEvidence,
                   recipient_id == ^s.recipient
                 ),
                 authorize?: false
               )

      {payment, c, right}
    end

    defp wire(tag, a, b) do
      for ref <- [b.ref, a.ref] do
        assert_receive {^tag, "POST", "/transaction/initialize", _, %{"reference" => ^ref}}
      end

      path = "/transaction/verify/" <> a.ref
      for _ <- 1..2, do: assert_receive({^tag, "GET", ^path, _, _})
      refute_receive {^tag, _, _, _, _}, 0
    end

    defp now, do: System.monotonic_time(:microsecond)

    defp elapsed(label, start, limit) do
      duration = now() - start
      assert duration < limit * 1000
      log(label, {start, duration})
    end

    defp log(label, value), do: IO.puts("IW #{inspect(label)} #{inspect(value)}")

    defp metric(a, b, {pa, ca, ra}, {pb, _, rb}, key) do
      ka = {a.id, :plan, a.recipient}
      kb = {b.id, :plan, b.recipient}
      cohort = [ka, kb]
      payments = [{ka, pa.verified_at}, {kb, pb.verified_at}]
      grants = [{ka, ra.granted_at}, {kb, rb.granted_at}]
      cutoff = DateTime.add(Enum.max([pa.verified_at, pb.verified_at], DateTime), @window)
      original = report(cohort, payments, grants, [], cutoff)
      assert original == {2, 2, 0, 100.0}
      assert report(cohort, payments ++ payments, grants ++ grants, [], cutoff) == original
      assert report(cohort, payments, [{kb, rb.granted_at}], [], cutoff) == {1, 2, 1, 50.0}

      authorization =
        proof(%{
          scope: :hosted_refund_authorization,
          purchase_id: a.id,
          quote_id: a.accepted.terms.quote_id,
          payment_id: pa.id,
          transaction_id: a.tx,
          payer_id: a.payer.account_id,
          recipient_id: a.recipient,
          amount_minor: @amount,
          currency: "ZAR",
          allocation: :plan
        })

      assert {:ok, refund} = Commerce.authorize_fixture_refund(a.payer.credentials, authorization)
      assert {:ok, _} = Commerce.reserve_fixture_refund(a.payer.credentials, refund.id)
      assert {:ok, _} = Commerce.dispatch_fixture_refund(a.payer.credentials, refund.id)

      signed(key, "refund.processed", %{
        reference: refund.reference,
        transaction: a.tx,
        id: large_provider_id(refund.reference),
        amount: @amount,
        currency: "ZAR",
        provider: "paystack",
        integration: "local_fixture",
        environment: "test",
        status: "processed"
      })

      receipt =
        Ash.read_one!(
          Ash.Query.filter(Commerce.FixtureRefundReceipt, reference == ^refund.reference),
          authorize?: false
        )

      assert :ok = Commerce.apply_fixture_refund_receipt(receipt.id)
      assert :ok = Commerce.deliver_fixture_refund(refund.id)

      assert %{state: :processed, processed_at: at} =
               Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)

      assert :ok = Commerce.apply_hosted_payment_evidence(pa.fixture_receipt_id)
      assert [^ca] = consequences(a)
      assert [ended] = rights(a)
      assert ended.id == ra.id and ended.granted_at == ra.granted_at and ended.state == :ended
      assert [^rb] = rights(b)
      log(:historical_grants, {ra.granted_at, rb.granted_at})
      assert [^pa] = payments(a)
      assert [^pb] = payments(b)
      assert not DateTime.after?(at, cutoff)
      revised = report(cohort, payments, grants, [{ka, at}], cutoff)
      assert revised == {1, 1, 0, 100.0}
      log(:metric, {cutoff, original, :processed_plan_refund, at, revised})
    end
  end
end
