defmodule NewYou.Commerce.FixtureReconciliationTest do
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Commerce.FixtureReconciliation, as: Scan
  alias NewYou.Repo
  require Ash.Query

  setup do
    Sandbox.checkout(Repo, sandbox: false)
  end

  test "provider scan identity remains distinct from fixture scans" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, fixture} = Scan.open(:payment, from, now, now)
    assert {:ok, provider} = NewYou.Commerce.ProviderListFixture.open(:payment, from, now, now)
    assert fixture.source == :local_fixture
    assert provider.source == :paystack_list
    refute fixture.id == provider.id

    assert {:error, :unavailable} =
             Scan.read_page(provider.id, now, fn _, _, _, _ -> flunk("fixture reader called") end)
  end

  test "provider intake retains an unresolved observation without fixture qualification" do
    now = DateTime.utc_now()

    assert {:ok, provider} =
             NewYou.Commerce.ProviderListFixture.open(:payment, DateTime.add(now, -60), now, now)

    row = %{"id" => 42, "reference" => String.duplicate("a", 32), "domain" => "test"}

    assert :ok =
             Scan.read_provider_page(provider.id, now, fn _, _, _, _ ->
               {:ok, [row], :terminal}
             end)

    assert {:ok, %{terminal?: false, unresolved: 1, complete?: false}} = Scan.status(provider.id)

    assert [
             %{
               payload: %{"provider_object_id" => "42", "reference" => reference},
               id: observation_id
             }
           ] =
             NewYou.Commerce.ReconciliationObservation
             |> Ash.Query.filter(window_id == ^provider.id)
             |> Ash.read!(authorize?: false)

    assert reference == String.duplicate("a", 32)

    assert :ok = Scan.qualify(observation_id, now)
    assert {:ok, %{unresolved: 1, complete?: false}} = Scan.status(provider.id)
  end

  test "provider correction discovery retains bounded source identity without private fields" do
    now = DateTime.utc_now()

    assert {:ok, provider} =
             NewYou.Commerce.ProviderListFixture.open(:dispute, DateTime.add(now, -60), now, now)

    row = %{
      "id" => 77,
      "status" => "pending",
      "domain" => "test",
      "email" => "private",
      "transaction" => %{
        "id" => 88,
        "reference" => "ref",
        "amount" => 100,
        "currency" => "ZAR",
        "domain" => "test"
      }
    }

    assert :ok =
             Scan.read_provider_page(provider.id, now, fn _, _, _, _ ->
               {:ok, [row], :terminal}
             end)

    assert [%{payload: payload}] =
             NewYou.Commerce.ReconciliationObservation
             |> Ash.Query.filter(window_id == ^provider.id)
             |> Ash.read!(authorize?: false)

    assert %{"provider_object_id" => "77", "transaction_id" => "88", "reference" => "ref"} =
             payload

    refute Map.has_key?(payload, "email")
  end

  test "refund discovery retains its refund and transaction identities" do
    now = DateTime.utc_now()

    assert {:ok, provider} =
             NewYou.Commerce.ProviderListFixture.open(:refund, DateTime.add(now, -60), now, now)

    row = %{
      "id" => 77,
      "transaction" => 88,
      "domain" => "test",
      "customer_note" => "private",
      "reference" => "refund_123",
      "amount" => 100,
      "currency" => "ZAR",
      "status" => "processed"
    }

    assert :ok =
             Scan.read_provider_page(provider.id, now, fn _, _, _, _ ->
               {:ok, [row], :terminal}
             end)

    assert [
             %{
               payload:
                 %{
                   "provider_object_id" => "77",
                   "transaction_id" => "88",
                   "reference" => "refund_123",
                   "amount_minor" => 100,
                   "status" => "processed"
                 } = payload
             }
           ] =
             NewYou.Commerce.ReconciliationObservation
             |> Ash.Query.filter(window_id == ^provider.id)
             |> Ash.read!(authorize?: false)

    refute Map.has_key?(payload, "customer_note")
  end

  test "only accounted pages and explicit exhaustion advance intake; unresolved evidence keeps the window open" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, run} = open_window(:payment, from, now, now)

    assert :ok = Scan.read_page(run.id, now, fn _, _, _, _ -> {:ok, [], 1} end)
    assert {:ok, %{position: 0, terminal?: false, complete?: false}} = Scan.status(run.id)

    retry = DateTime.add(now, 600)

    assert :ok =
             Scan.read_page(run.id, retry, fn :payment, ^from, ^now, 0 ->
               {:ok, [%{unexpected: "malformed"}], :terminal}
             end)

    assert {:ok, %{position: 1, terminal?: true, complete?: false, unresolved: 1}} =
             Scan.status(run.id)
  end

  for feed <- [:payment, :refund, :dispute] do
    test "#{feed} discovery preserves identities across full pages, overlap and late backfill" do
      feed = unquote(feed)
      now = DateTime.utc_now()
      beginning = DateTime.add(now, -3_600)
      assert {:ok, run} = open_window(feed, beginning, now, now)

      first = Enum.map(1..20, &slot(feed, &1))
      second = Enum.map(20..39, &slot(feed, &1))

      assert :ok =
               Scan.read_page(run.id, now, fn ^feed, ^beginning, ^now, 0 -> {:ok, first, 1} end)

      assert :ok =
               Scan.read_page(run.id, DateTime.add(now, 1), fn ^feed, _, _, 1 ->
                 {:rate_limited, 120}
               end)

      assert {:ok, %{position: 1, reason: :rate_limited, retry_at: retry_at, unresolved: 20}} =
               Scan.status(run.id)

      assert DateTime.diff(retry_at, now) >= 121

      assert :ok =
               Scan.read_page(run.id, DateTime.add(now, 2), fn _, _, _, _ ->
                 flunk("a rate-limited feed issued an early read")
               end)

      assert :ok = Scan.read_page(run.id, retry_at, fn ^feed, _, _, 1 -> {:ok, second, 2} end)
      later = DateTime.add(retry_at, 6)

      assert :ok =
               Scan.read_page(run.id, later, fn ^feed, _, _, 2 ->
                 {:ok, [slot(feed, 40)], :terminal}
               end)

      assert {:ok, %{position: 3, terminal?: true, unresolved: 40}} = Scan.status(run.id)
      assert observed(run.id) == MapSet.new(1..40, &digest(feed, &1))

      # A separate read pass over the prior window catches an insertion that
      # arrived after the first traversal. Source identity breaks fixture ties.
      assert {:ok, overlap} = open_window(feed, beginning, now, later)

      assert :ok =
               Scan.read_page(overlap.id, later, fn ^feed, _, _, 0 ->
                 {:ok, [slot(feed, 20), slot(feed, 41)], 1}
               end)

      assert :ok =
               Scan.read_page(overlap.id, DateTime.add(later, 6), fn ^feed, _, _, 1 ->
                 {:ok, [], :terminal}
               end)

      assert {:ok, %{position: 2, terminal?: true, unresolved: 2}} = Scan.status(overlap.id)
      assert observed(overlap.id) == MapSet.new([digest(feed, 20), digest(feed, 41)])
    end
  end

  test "scope failures retain only an evidence digest and no SQL query metadata" do
    now = DateTime.utc_now()
    assert {:ok, run} = open_window(:payment, DateTime.add(now, -60), now, now)
    marker = "well235-restricted-" <> Ecto.UUID.generate()
    invalid = Map.put(slot(:payment, 1), "integration", marker)
    handler = {__MODULE__, make_ref()}
    event = [:new_you, :repo, :query]

    :ok =
      :telemetry.attach(handler, event, &__MODULE__.collect_restricted_query/4, {self(), marker})

    try do
      assert :ok = Scan.read_page(run.id, now, fn _, _, _, _ -> {:ok, [invalid], :terminal} end)
      assert {:ok, %{complete?: false, unresolved: 1}} = Scan.status(run.id)
      refute_received :restricted_query
    after
      :telemetry.detach(handler)
    end

    assert [%{payload: nil, reason: :invalid_observation, due_at: nil}] =
             NewYou.Commerce.ReconciliationObservation
             |> Ash.Query.filter(window_id == ^run.id)
             |> Ash.read!(authorize?: false)
  end

  def collect_restricted_query(_, _, metadata, {owner, marker}) do
    if :binary.match(:erlang.term_to_binary(metadata), marker) != :nomatch do
      send(owner, :restricted_query)
    end
  end

  test "outage and timeout leave one feed due while the other feeds reach exhaustion" do
    now = DateTime.utc_now()
    from = DateTime.add(now, -60)
    assert {:ok, payment} = open_window(:payment, from, now, now)
    assert {:ok, refund} = open_window(:refund, from, now, now)
    assert {:ok, dispute} = open_window(:dispute, from, now, now)

    assert :ok =
             Scan.read_page(payment.id, now, fn :payment, _, _, 0 -> {:error, :unavailable} end)

    assert {:ok, %{position: 0, reason: :unavailable, retry_at: first_retry, complete?: false}} =
             Scan.status(payment.id)

    assert :ok = Scan.read_page(refund.id, now, fn :refund, _, _, 0 -> {:ok, [], :terminal} end)
    assert :ok = Scan.read_page(dispute.id, now, fn :dispute, _, _, 0 -> {:ok, [], :terminal} end)
    assert {:ok, %{position: 1, complete?: true}} = Scan.status(refund.id)
    assert {:ok, %{position: 1, complete?: true}} = Scan.status(dispute.id)

    assert :ok =
             Scan.read_page(payment.id, first_retry, fn :payment, _, _, 0 ->
               {:error, :timeout}
             end)

    assert {:ok, %{position: 0, reason: :timeout, retry_at: second_retry, unresolved: 0}} =
             Scan.status(payment.id)

    assert DateTime.diff(second_retry, first_retry) >= 60

    assert :ok =
             Scan.read_page(payment.id, second_retry, fn :payment, _, _, 0 ->
               {:ok, [], :terminal}
             end)

    assert {:ok, %{position: 1, terminal?: true, complete?: true, unresolved: 0}} =
             Scan.status(payment.id)
  end

  test "the last permitted nonterminal page commits and pauses until explicit resume" do
    now = DateTime.utc_now()
    assert {:ok, window} = open_window(:payment, DateTime.add(now, -60), now, now)
    Ash.update!(window, %{position: 999}, action: :progress, authorize?: false)
    row = slot(:payment, 1)

    assert :ok = Scan.read_page(window.id, now, fn _, _, _, 999 -> {:ok, [row], 1000} end)

    assert {:ok,
            %{
              position: 1000,
              terminal?: false,
              complete?: false,
              retry_at: nil,
              reason: :exhausted,
              unresolved: 1
            }} = Scan.status(window.id)

    assert observed(window.id) == MapSet.new([digest(:payment, 1)])

    owner = self()
    later = DateTime.add(now, 3600)
    assert :ok = Scan.read_page(window.id, later, fn _, _, _, _ -> send(owner, :futile_read) end)
    refute_received :futile_read

    assert :ok = Scan.resume(window.id, later)

    assert :ok =
             Scan.read_page(window.id, later, fn _, _, _, 1000 ->
               {:ok, [row, slot(:payment, 2)], :terminal}
             end)

    assert {:ok, %{position: 1001, terminal?: true, complete?: false, unresolved: 2}} =
             Scan.status(window.id)

    assert observed(window.id) == MapSet.new([digest(:payment, 1), digest(:payment, 2)])
    assert {:error, :unavailable} = Scan.resume(window.id, later)
  end

  test "repeated or backward continuations cannot commit a cycle or lose a page" do
    now = DateTime.utc_now()
    assert {:ok, window} = open_window(:payment, DateTime.add(now, -60), now, now)

    assert :ok =
             Scan.read_page(window.id, now, fn _, _, _, 0 -> {:ok, [slot(:payment, 1)], 1} end)

    assert :ok =
             Scan.read_page(window.id, DateTime.add(now, 6), fn _, _, _, 1 ->
               {:ok, [slot(:payment, 2)], 2}
             end)

    time = DateTime.add(now, 12)

    retry =
      Enum.reduce([2, 1, 0], time, fn next, due ->
        assert :ok =
                 Scan.read_page(window.id, due, fn _, _, _, 2 ->
                   {:ok, [slot(:payment, 3)], next}
                 end)

        assert {:ok, %{reason: :invalid_page, position: 2, unresolved: 2, retry_at: retry_at}} =
                 Scan.status(window.id)

        retry_at
      end)

    assert :ok =
             Scan.read_page(window.id, retry, fn _, _, _, 2 ->
               {:ok, [slot(:payment, 3)], :terminal}
             end)

    assert observed(window.id) == MapSet.new(1..3, &digest(:payment, &1))
  end

  defp open_window(feed, from, until_at, now) do
    assert {:ok, window} = Scan.open(feed, from, until_at, now)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        id = Ecto.UUID.dump!(window.id)
        Repo.query!("DELETE FROM commerce_reconciliation_observations WHERE window_id = $1", [id])
        Repo.query!("DELETE FROM commerce_reconciliation_windows WHERE id = $1", [id])
      end)
    end)

    {:ok, window}
  end

  defp slot(feed, id) do
    base = %{
      "id" => Integer.to_string(id),
      "reference" => String.pad_leading(Integer.to_string(id, 16), 32, "0") |> String.downcase(),
      "amount" => 39_900,
      "currency" => "ZAR"
    }

    scope = %{"provider" => "paystack", "integration" => "local_fixture", "environment" => "test"}

    case feed do
      :payment ->
        base |> Map.merge(scope) |> Map.put("status", "success")

      :refund ->
        base
        |> Map.merge(scope)
        |> Map.merge(%{"transaction" => Integer.to_string(id + 100), "status" => "processed"})

      :dispute ->
        Map.merge(base, %{
          "transaction" => Integer.to_string(id + 100),
          "revision" => 1,
          "outcome" => "contested",
          "scope" => "newyou_dispute_fixture"
        })
    end
  end

  defp digest(feed, id),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(slot(feed, id), [:deterministic]))

  defp observed(id) do
    NewYou.Commerce.ReconciliationObservation
    |> Ash.Query.filter(window_id == ^id)
    |> Ash.read!(authorize?: false)
    |> MapSet.new(& &1.digest)
  end
end
