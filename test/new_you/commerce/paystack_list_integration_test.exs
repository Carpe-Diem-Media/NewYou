defmodule NewYou.Commerce.PaystackListIntegrationTest do
  use ExUnit.Case, async: false
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Commerce.{FixtureReconciliation, HostedCheckoutReceiver, PaystackListPage}
  alias NewYou.Proof.{FreshMix, P815Port}
  alias NewYou.Repo
  require Ash.Query

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    on_exit(fn -> Sandbox.unboxed_run(Repo, &expire_list_cooldown/0) end)
    :ok
  end

  test "a loopback page is durably retained as unresolved provider evidence" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)

    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: [%{id: 42, domain: "test", private: String.duplicate("x", 3_000)}],
        meta: %{page: 1, perPage: 20, total: 1, pageCount: 1}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      reader = fn feed, start_at, end_at, position ->
        PaystackListPage.fetch(feed, start_at, end_at, position, listener)
      end

      assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)
      assert_receive {^tag, "GET", "/transaction", _, %{}}
    end)

    assert {:ok, %{position: 0, terminal?: false, unresolved: 1, complete?: false}} =
             FixtureReconciliation.status(window.id)

    assert [%{payload: payload}] =
             NewYou.Commerce.ReconciliationObservation
             |> Ash.Query.filter(window_id == ^window.id)
             |> Ash.read!(authorize?: false)

    refute Map.has_key?(payload, "private")
  end

  test "an identical set of objects cannot terminate the next provider page" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)

    rows =
      for id <- 1..20,
          do: %{"id" => id, "domain" => "test", "created_at" => DateTime.to_iso8601(from)}

    assert :ok =
             FixtureReconciliation.read_provider_page(window.id, now, fn _, _, _, 0 ->
               {:ok, rows, 1}
             end)

    assert :ok =
             FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 1), fn _,
                                                                                          _,
                                                                                          _,
                                                                                          1 ->
               {:ok, Enum.reverse(rows), :terminal}
             end)

    assert {:ok, %{position: 1, complete?: false, reason: :invalid_page}} =
             FixtureReconciliation.status(window.id)
  end

  test "a non-adjacent repeated provider page cannot be confirmed" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)

    rows = fn range ->
      Enum.map(
        range,
        &%{"id" => &1, "domain" => "test", "created_at" => DateTime.to_iso8601(from)}
      )
    end

    reader = fn
      _, _, _, 0 -> {:ok, rows.(1..20), 1}
      _, _, _, 1 -> {:ok, rows.(20..39), 2}
      _, _, _, 2 -> {:ok, rows.(1..20), :terminal}
    end

    for offset <- [0, 1, 2] do
      assert :ok =
               FixtureReconciliation.read_provider_page(
                 window.id,
                 DateTime.add(now, offset),
                 reader
               )
    end

    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well235_reconciliation_restart.exs"])

    input =
      Jason.encode!(%{
        repeat_window_id: window.id,
        position: 2,
        now: DateTime.to_iso8601(DateTime.add(now, 100)),
        rows: rows.(1..20)
      })

    assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
             P815Port.run(program, args, input, 60_000)

    assert {:ok, %{position: 2, terminal?: false, reason: :invalid_page, complete?: false}} =
             FixtureReconciliation.status(window.id)
  end

  test "a provider page with duplicate IDs retains evidence and cannot advance" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)
    row = %{"id" => 42, "domain" => "test", "created_at" => DateTime.to_iso8601(from)}

    assert :ok =
             FixtureReconciliation.read_provider_page(window.id, now, fn _, _, _, _ ->
               {:ok, [row, row], :terminal}
             end)

    assert {:ok, %{position: 0, terminal?: false, unresolved: 1, reason: :invalid_page}} =
             FixtureReconciliation.status(window.id)
  end

  test "unresolved provider work exhausts and remains visible for investigation" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)
    row = %{"id" => 42, "domain" => "test", "created_at" => DateTime.to_iso8601(from)}
    reader = fn _, _, _, _ -> {:ok, [row, %{"malformed" => true}], :terminal} end

    assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)
    assert :ok = FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 1), reader)

    observation =
      NewYou.Commerce.ReconciliationObservation
      |> Ash.Query.filter(window_id == ^window.id and not is_nil(payload))
      |> Ash.read_one!(authorize?: false)

    for offset <- 1..7 do
      assert :ok =
               FixtureReconciliation.qualify(observation.id, DateTime.add(now, offset * 1_000))
    end

    assert %{state: :unresolved, attempts: 6, due_at: nil} =
             Ash.get!(NewYou.Commerce.ReconciliationObservation, observation.id,
               authorize?: false
             )

    assert {:ok, %{terminal?: true, complete?: false, escalated: 2, unresolved: 2}} =
             FixtureReconciliation.status(window.id)
  end

  test "a short page requires confirmation before terminal intake" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)
    row = %{"id" => 42, "domain" => "test", "created_at" => DateTime.to_iso8601(from)}
    reader = fn _, _, _, _ -> {:ok, [row], :terminal} end

    assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)

    assert {:ok, %{position: 0, terminal?: false, unresolved: 1}} =
             FixtureReconciliation.status(window.id)

    assert :ok = FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 1), reader)

    assert {:ok, %{position: 1, terminal?: true, unresolved: 1}} =
             FixtureReconciliation.status(window.id)
  end

  test "a changed short page must be confirmed again" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)
    read = fn id -> fn _, _, _, _ -> {:ok, [%{"id" => id, "domain" => "test"}], :terminal} end end

    assert :ok = FixtureReconciliation.read_provider_page(window.id, now, read.(1))

    assert :ok =
             FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 1), read.(2))

    assert {:ok, %{position: 0, terminal?: false, unresolved: 2}} =
             FixtureReconciliation.status(window.id)

    assert :ok =
             FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 2), read.(2))

    assert {:ok, %{position: 1, terminal?: true, unresolved: 2}} =
             FixtureReconciliation.status(window.id)
  end

  test "an error or malformed response leaves the provider checkpoint unchanged" do
    now = DateTime.utc_now()

    for response <- [:server_error, :bad_json, :inconsistent] do
      assert {:ok, window} =
               NewYou.Commerce.ProviderListFixture.open(
                 :payment,
                 DateTime.add(now, -60),
                 now,
                 now
               )

      reply = fn conn, _ ->
        case response do
          :server_error ->
            Plug.Conn.send_resp(conn, 500, "")

          :bad_json ->
            Plug.Conn.send_resp(conn, 200, "{")

          :inconsistent ->
            HostedCheckoutReceiver.json(conn, 200, %{
              status: true,
              data: [],
              meta: %{page: 1, perPage: 20, total: 21, pageCount: 2}
            })
        end
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
        reader = fn feed, from_at, until_at, position ->
          PaystackListPage.fetch(feed, from_at, until_at, position, listener)
        end

        assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)
      end)

      assert {:ok, %{position: 0, terminal?: false, reason: :invalid_page}} =
               FixtureReconciliation.status(window.id)
    end
  end

  test "a rate-limited loopback response retains the checkpoint and defers the window" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(:refund, from, now, now)

    reply = fn conn, _ ->
      conn
      |> Plug.Conn.put_resp_header("x-ratelimit-reset", "120")
      |> Plug.Conn.send_resp(429, "")
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      reader = fn feed, start_at, end_at, position ->
        PaystackListPage.fetch(feed, start_at, end_at, position, listener)
      end

      assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)
      assert_receive {^tag, "GET", "/refund", _, _}
      assert {:ok, peer} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)

      assert :ok = FixtureReconciliation.read_provider_page(peer.id, now, reader)
      refute_receive {^tag, "GET", _, _, _}

      assert {:ok, %{position: 0, reason: :unavailable}} = FixtureReconciliation.status(peer.id)
    end)

    assert {:ok, %{position: 0, reason: :rate_limited, retry_at: retry_at}} =
             FixtureReconciliation.status(window.id)

    assert DateTime.diff(retry_at, now) >= 120
    expire_list_cooldown()
  end

  test "a timed-out loopback read preserves the checkpoint" do
    now = DateTime.utc_now()

    assert {:ok, window} =
             NewYou.Commerce.ProviderListFixture.open(:payment, DateTime.add(now, -60), now, now)

    reply = fn conn, _ ->
      Process.sleep(700)
      Plug.Conn.send_resp(conn, 500, "")
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
      reader = fn feed, from_at, until_at, position ->
        PaystackListPage.fetch(feed, from_at, until_at, position, listener)
      end

      assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)
    end)

    assert {:ok, %{position: 0, terminal?: false, reason: :unavailable, retry_at: %DateTime{}}} =
             FixtureReconciliation.status(window.id)
  end

  test "each feed pauses mid-stream on 429 and resumes its same page" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)

    for feed <- [:payment, :refund, :dispute] do
      assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(feed, from, now, now)
      count = :counters.new(1, [])

      reply = fn conn, _ ->
        conn = Plug.Conn.fetch_query_params(conn)
        :counters.add(count, 1, 1)

        case :counters.get(count, 1) do
          1 ->
            HostedCheckoutReceiver.json(conn, 200, %{
              status: true,
              data: Enum.map(1..20, &%{id: &1, domain: "test"}),
              meta: %{page: 1, perPage: 20, total: 21, pageCount: 2}
            })

          2 ->
            conn
            |> Plug.Conn.put_resp_header("x-ratelimit-reset", "120")
            |> Plug.Conn.send_resp(429, "")

          3 ->
            assert conn.query_params["page"] == "2"

            HostedCheckoutReceiver.json(conn, 200, %{
              status: true,
              data: [%{id: 21, domain: "test"}],
              meta: %{page: 2, perPage: 20, total: 21, pageCount: 2}
            })
        end
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
        reader = fn f, a, b, p -> PaystackListPage.fetch(f, a, b, p, listener) end
        assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)

        assert :ok =
                 FixtureReconciliation.read_provider_page(window.id, DateTime.add(now, 1), reader)

        assert {:ok, %{position: 1, reason: :rate_limited, retry_at: retry_at}} =
                 FixtureReconciliation.status(window.id)

        assert DateTime.diff(retry_at, now) >= 121
        expire_list_cooldown()

        assert :ok =
                 FixtureReconciliation.read_provider_page(
                   window.id,
                   DateTime.add(retry_at, 1),
                   reader
                 )

        assert {:ok, %{position: 1, terminal?: false, reason: :short_boundary}} =
                 FixtureReconciliation.status(window.id)
      end)

      assert :counters.get(count, 1) == 3
    end
  end

  test "the scheduled action selects provider loopback intake by persisted provenance" do
    now = DateTime.utc_now()

    assert {:ok, window} =
             NewYou.Commerce.ProviderListFixture.open(:dispute, DateTime.add(now, -60), now, now)

    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: [],
        meta: %{page: 1, perPage: 20, total: 0, pageCount: 0}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      previous = Application.fetch_env(:new_you, :paystack_list_loopback)
      Application.put_env(:new_you, :paystack_list_loopback, listener)

      try do
        assert :ok =
                 NewYou.Commerce.ReconciliationWindow
                 |> Ash.ActionInput.for_action(:read_page, %{primary_key: %{"id" => window.id}})
                 |> Ash.run_action(authorize?: false)

        assert_receive {^tag, "GET", "/dispute", _, %{}}
        assert {:ok, %{position: 0, terminal?: false}} = FixtureReconciliation.status(window.id)

        assert :ok =
                 NewYou.Commerce.ReconciliationWindow
                 |> Ash.ActionInput.for_action(:read_page, %{primary_key: %{"id" => window.id}})
                 |> Ash.run_action(authorize?: false)

        assert_receive {^tag, "GET", "/dispute", _, %{}}
      after
        case previous do
          {:ok, value} -> Application.put_env(:new_you, :paystack_list_loopback, value)
          :error -> Application.delete_env(:new_you, :paystack_list_loopback)
        end
      end
    end)

    assert {:ok, %{position: 1, terminal?: true}} = FixtureReconciliation.status(window.id)
  end

  test "the source-backed scheduler replaces discarded provider page work" do
    now = DateTime.add(DateTime.utc_now(), -60)

    assert {:ok, window} =
             NewYou.Commerce.ProviderListFixture.open(:payment, DateTime.add(now, -60), now, now)

    worker = NewYou.Commerce.Workers.ReadReconciliationPage
    job = worker.new(%{"primary_key" => %{"id" => window.id}}, max_attempts: 1) |> Oban.insert!()
    Repo.update!(Ecto.Changeset.change(job, state: "discarded", attempt: 1))

    reply = fn conn, _ ->
      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: [],
        meta: %{page: 1, perPage: 20, total: 0, pageCount: 0}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      previous = Application.fetch_env(:new_you, :paystack_list_loopback)
      Application.put_env(:new_you, :paystack_list_loopback, listener)

      try do
        assert %{failure: 0, discard: 0, queues_not_drained: []} =
                 AshOban.Test.schedule_and_run_triggers(
                   {NewYou.Commerce.ReconciliationWindow, :read_page}
                 )

        assert_receive {^tag, "GET", "/transaction", _, %{}}

        assert {:ok, %{position: 0, terminal?: false, reason: :empty_boundary}} =
                 FixtureReconciliation.status(window.id)

        assert %{failure: 0, discard: 0, queues_not_drained: []} =
                 AshOban.Test.schedule_and_run_triggers(
                   {NewYou.Commerce.ReconciliationWindow, :read_page}
                 )

        assert_receive {^tag, "GET", "/transaction", _, %{}}
      after
        case previous do
          {:ok, value} -> Application.put_env(:new_you, :paystack_list_loopback, value)
          :error -> Application.delete_env(:new_you, :paystack_list_loopback)
        end
      end
    end)

    assert {:ok, %{position: 1, terminal?: true}} = FixtureReconciliation.status(window.id)
  end

  test "inclusive provider pages retain overlap without blocking half-open accounting" do
    now = DateTime.utc_now()
    boundary = DateTime.add(now, -30)
    from = DateTime.add(boundary, -30)

    # Sanitized Transaction and filtered Refund List campaign shapes.
    for {feed, path, counts} <- [
          {:payment, "/transaction", {1, 3}},
          {:refund, "/refund", {2, 1}}
        ] do
      edge = inclusive_row(feed, 1, boundary)
      upper_rows = if feed == :payment, do: [edge], else: [edge, inclusive_row(feed, 2, from)]

      lower_rows =
        if feed == :payment,
          do: [
            inclusive_row(feed, 3, DateTime.add(boundary, 1)),
            inclusive_row(feed, 2, DateTime.add(boundary, 1)),
            edge
          ],
          else: [edge]

      reply = fn conn, _ ->
        assert conn.request_path == path
        conn = Plug.Conn.fetch_query_params(conn)
        assert conn.query_params["page"] == "1"

        {rows, total} =
          if conn.query_params["to"] == DateTime.to_iso8601(boundary),
            do: {upper_rows, elem(counts, 0)},
            else: {lower_rows, elem(counts, 1)}

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: rows,
          meta: %{page: 1, perPage: 20, total: total, pageCount: 1}
        })
      end

      HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
        for {start_at, end_at, unresolved} <- [
              {from, boundary, elem(counts, 0) - 1},
              {boundary, now, elem(counts, 1)}
            ] do
          assert {:ok, window} =
                   NewYou.Commerce.ProviderListFixture.open(feed, start_at, end_at, now)

          reader = fn kind, left, right, position ->
            PaystackListPage.fetch(kind, left, right, position, listener)
          end

          assert :ok = FixtureReconciliation.read_provider_page(window.id, now, reader)

          assert {:ok, %{terminal?: false, position: 0, unresolved: ^unresolved}} =
                   FixtureReconciliation.status(window.id)

          if feed == :payment and end_at == boundary do
            {program, args} =
              FreshMix.command([
                "run",
                "--no-compile",
                "test/proof/well235_reconciliation_restart.exs"
              ])

            input = Jason.encode!(%{overlap_window_id: window.id, rows: upper_rows})

            assert %{status: :ok, cleanup: :confirmed, marker: :well235_completed} =
                     P815Port.run(program, args, input, 60_000)
          else
            assert :ok =
                     FixtureReconciliation.read_provider_page(
                       window.id,
                       DateTime.add(now, 1),
                       reader
                     )
          end

          assert {:ok,
                  %{position: 1, terminal?: true, unresolved: ^unresolved, complete?: complete?}} =
                   FixtureReconciliation.status(window.id)

          assert complete? == (unresolved == 0)

          observations =
            NewYou.Commerce.ReconciliationObservation
            |> Ash.Query.filter(window_id == ^window.id)
            |> Ash.read!(authorize?: false)

          expected = if end_at == boundary, do: upper_rows, else: lower_rows

          assert Enum.sort(Enum.map(observations, & &1.payload["provider_object_id"])) ==
                   Enum.sort(Enum.map(expected, &to_string(&1["id"])))

          observed = Enum.find(observations, &(&1.payload["provider_object_id"] == "1"))

          if end_at == boundary do
            assert %{
                     state: :resolved,
                     attempts: 0,
                     due_at: nil,
                     payload: %{"in_window" => false, "upper_boundary_overlap" => true}
                   } = observed
          else
            assert %{state: :unresolved, payload: %{"in_window" => true}} = observed
          end
        end
      end)
    end
  end

  defp inclusive_row(:payment, id, at) do
    iso = DateTime.to_iso8601(at)

    %{
      "id" => id,
      "reference" => String.pad_leading(Integer.to_string(id, 16), 32, "0"),
      "domain" => "test",
      "created_at" => iso,
      "createdAt" => iso,
      "amount" => 100,
      "requested_amount" => 100,
      "currency" => "ZAR",
      "channel" => "card",
      "status" => "success"
    }
  end

  defp inclusive_row(:refund, id, at) do
    %{
      "id" => id,
      "transaction" => 42,
      "reference" => "refund-fixture-#{id}",
      "domain" => "test",
      "createdAt" => DateTime.to_iso8601(at),
      "amount" => 100,
      "currency" => "ZAR",
      "status" => "processed"
    }
  end

  test "multiple pages, overlap and a later pass retain all discovered identities" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)

    reply = fn conn, _ ->
      conn = Plug.Conn.fetch_query_params(conn)
      page = String.to_integer(conn.query_params["page"])

      ids =
        case page do
          1 -> Enum.to_list(1..20)
          2 -> Enum.to_list(20..39)
          3 -> [40]
        end

      rows =
        Enum.map(ids, fn
          20 when conn.request_path == "/transaction" -> inclusive_row(:payment, 20, now)
          20 when conn.request_path == "/refund" -> inclusive_row(:refund, 20, now)
          id -> page_row(conn.request_path, id, from)
        end)

      HostedCheckoutReceiver.json(conn, 200, %{
        status: true,
        data: rows,
        meta: %{page: page, perPage: 20, total: 41, pageCount: 3}
      })
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
      reader = fn feed, start_at, end_at, position ->
        PaystackListPage.fetch(feed, start_at, end_at, position, listener)
      end

      for feed <- [:payment, :refund, :dispute] do
        assert {:ok, window} = NewYou.Commerce.ProviderListFixture.open(feed, from, now, now)

        for offset <- 0..3 do
          assert :ok =
                   FixtureReconciliation.read_provider_page(
                     window.id,
                     DateTime.add(now, offset),
                     reader
                   )
        end

        expected_unresolved = if feed == :dispute, do: 40, else: 39

        assert {:ok,
                %{
                  position: 3,
                  terminal?: true,
                  complete?: false,
                  unresolved: ^expected_unresolved
                }} =
                 FixtureReconciliation.status(window.id)

        ids =
          NewYou.Commerce.ReconciliationObservation
          |> Ash.Query.filter(window_id == ^window.id)
          |> Ash.read!(authorize?: false)
          |> Enum.map(& &1.payload["provider_object_id"])
          |> MapSet.new()

        assert ids == MapSet.new(1..40, &Integer.to_string/1)
      end
    end)

    assert {:ok, later} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)

    assert :ok =
             FixtureReconciliation.read_provider_page(later.id, now, fn _, _, _, _ ->
               {:ok, [%{"id" => 20, "domain" => "test"}, %{"id" => 41, "domain" => "test"}],
                :terminal}
             end)

    assert {:ok, %{terminal?: false, unresolved: 2}} = FixtureReconciliation.status(later.id)
  end

  test "equal timestamps and shifted pages are rediscovered in an overlapping pass" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)

    for {feed, path} <- [payment: "/transaction", refund: "/refund", dispute: "/dispute"] do
      pass = :counters.new(1, [])

      reply = fn conn, _ ->
        conn = Plug.Conn.fetch_query_params(conn)
        page = String.to_integer(conn.query_params["page"])

        {ids, total, pages} =
          case {:counters.get(pass, 1), page} do
            {0, 1} -> {Enum.to_list(2..21), 40, 2}
            {0, 2} -> {Enum.to_list(22..41), 40, 2}
            {1, 1} -> {Enum.to_list(1..20), 41, 3}
            {1, 2} -> {Enum.to_list(21..40), 41, 3}
            {1, 3} -> {[41], 41, 3}
          end

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: Enum.map(ids, &page_row(path, &1, from)),
          meta: %{page: page, perPage: 20, total: total, pageCount: pages}
        })
      end

      assert {:ok, first} = NewYou.Commerce.ProviderListFixture.open(feed, from, now, now)

      later =
        HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, _ ->
          reader = fn feed, a, b, position ->
            PaystackListPage.fetch(feed, a, b, position, listener)
          end

          for offset <- 0..2 do
            assert :ok =
                     FixtureReconciliation.read_provider_page(
                       first.id,
                       DateTime.add(now, offset),
                       reader
                     )
          end

          assert {:ok, %{position: 2, terminal?: true, unresolved: 40}} =
                   FixtureReconciliation.status(first.id)

          :counters.put(pass, 1, 1)
          assert {:ok, later} = NewYou.Commerce.ProviderListFixture.backfill(first, now)

          for offset <- 0..3 do
            assert :ok =
                     FixtureReconciliation.read_provider_page(
                       later.id,
                       DateTime.add(now, offset),
                       reader
                     )
          end

          later
        end)

      assert {:ok, %{position: 3, terminal?: true, unresolved: 41}} =
               FixtureReconciliation.status(later.id)

      ids =
        NewYou.Commerce.ReconciliationObservation
        |> Ash.Query.filter(window_id == ^later.id)
        |> Ash.read!(authorize?: false)
        |> Enum.map(& &1.payload["provider_object_id"])
        |> MapSet.new()

      assert ids == MapSet.new(1..41, &Integer.to_string/1)
    end
  end

  defp page_row("/transaction", id, from),
    do: %{id: id, domain: "test", created_at: DateTime.to_iso8601(from)}

  defp page_row("/refund", id, from),
    do: %{id: id, transaction: id, domain: "test", created_at: DateTime.to_iso8601(from)}

  defp page_row("/dispute", id, from),
    do: %{
      id: id,
      status: "pending",
      domain: "test",
      createdAt: DateTime.to_iso8601(from),
      transaction: %{id: id, reference: "ref", amount: 100, currency: "ZAR", domain: "test"}
    }

  defp expire_list_cooldown, do: NewYou.Commerce.ProviderListFixture.expire_cooldown()
end
