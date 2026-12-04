defmodule NewYou.Commerce.PaystackRefundSourceTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  alias NewYou.Commerce.{
    HostedCheckoutReceiver,
    HostedDispatch,
    HostedPaymentEvidence,
    HostedPaymentReceipt,
    OfferAdmission,
    PaystackCheckout,
    PaystackRefundDispatch,
    PaystackRefundIntent,
    PaystackRefundReceipt,
    PaystackRefundSource,
    Purchase,
    VerifiedPayment
  }

  alias NewYou.Proof.P805

  import NewYou.Commerce.OfferFixtures
  require Ash.Query

  test "only the bound payer and qualified provider source resolve the original component allocation" do
    P805.with_credential_fixture(fn ->
      payer = verified_party()
      recipient = verified_party()
      publish!(:plan)
      authority = parties(payer, recipient)

      assert {:ok, accepted} =
               OfferAdmission.accept(authority, acceptance(quote!(authority, :plan)))

      purchase = Ash.get!(Purchase, accepted.purchase_id, authorize?: false)
      transaction_id = large_provider_id()
      reference = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

      attempt =
        Ash.create!(
          HostedDispatch,
          %{
            attempt_id: purchase.attempt_id,
            reference: reference,
            source_digest: HostedDispatch.source_digest(OfferAdmission.bound_snapshot(purchase)),
            provider: :paystack,
            integration: :voelgoedwinkel,
            environment: :test,
            channel: :card
          },
          action: :bind,
          authorize?: false
        )

      Ash.update!(attempt, %{claim_id: uuid()}, action: :claim, authorize?: false)

      receipt =
        Ash.create!(
          HostedPaymentReceipt,
          %{
            source: :verify,
            integration: :voelgoedwinkel,
            digest: :crypto.hash(:sha256, reference),
            requested_reference: reference,
            reference: reference,
            transaction_id: transaction_id,
            amount_minor: 39_900,
            currency: "ZAR",
            outcome: :succeeded
          },
          action: :receive_evidence,
          authorize?: false
        )

      payment =
        Ash.create!(
          VerifiedPayment,
          %{
            purchase_id: purchase.id,
            provider_receipt_id: receipt.id,
            provider_transaction_id: transaction_id
          },
          action: :apply,
          authorize?: false
        )

      refute_source(payer.credentials, payment.id, :plan)

      Ash.update!(receipt, %{state: :qualified, classification: :applied},
        action: :classify,
        authorize?: false
      )

      assert {:ok, source} = lookup(payer.credentials, payment.id, :plan)

      assert source == %{
               purchase_id: purchase.id,
               quote_id: purchase.quote_id,
               payment_id: payment.id,
               payer_id: payer.account_id,
               recipient_id: recipient.account_id,
               transaction_id: transaction_id,
               allocation: :plan,
               amount_minor: 39_900,
               currency: "ZAR"
             }

      refute_source(payer.credentials, payment.id, :assessment)
      refute_source(recipient.credentials, payment.id, :plan)

      assert {:error, :refund_source_unavailable} =
               PaystackRefundSource.locked(payer.credentials, payment.id, :plan)

      assert_rolled_back_intent(source)
      assert_independent_claim_winner(source, payer, recipient)
    end)
  end

  defp assert_rolled_back_intent(source) do
    {:ok, attrs, _} = intent_attributes(source)
    cut = make_ref()

    assert {:error, _} =
             Ash.transact(Purchase, fn ->
               assert {:ok, %{state: :owed}} = record(attrs)
               send(self(), cut)
               Ash.DataLayer.rollback(Purchase, :discard_synthetic_intent)
             end)

    assert_received ^cut

    assert {:ok, false} =
             PaystackRefundIntent
             |> Ash.Query.filter(payment_id == ^source.payment_id)
             |> Ash.exists(authorize?: false)
  end

  defp assert_intent_binding(source, attributes, body, intent) do
    assert Jason.decode!(body) == %{
             "transaction" => source.transaction_id,
             "reference" => attributes.reference,
             "amount" => source.amount_minor,
             "currency" => "ZAR"
           }

    assert {:error, _} =
             Ash.create(PaystackRefundIntent, %{attributes | request_digest: <<0::256>>},
               action: :record_obligation,
               authorize?: false
             )

    over_capacity = %{
      attributes
      | reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
        allocation: :assessment
    }

    assert {:error, _} =
             Ash.create(PaystackRefundIntent, over_capacity,
               action: :record_obligation,
               authorize?: false
             )

    assert {:ok, replayed} =
             Ash.create(PaystackRefundIntent, attributes,
               action: :record_obligation,
               authorize?: false
             )

    assert replayed.id == intent.id

    different_authority = %{attributes | authority_digest: <<1::256>>}
    assert {:error, _} = record(different_authority)
  end

  defp assert_independent_claim_winner(source, payer, recipient) do
    {:ok, attrs, body} = intent_attributes(source)

    assert [{:ok, %{id: id, state: :owed} = persisted}, {:ok, %{id: id, state: :owed}}] =
             contend(fn -> record(attrs) end)

    assert_intent_binding(source, attrs, body, persisted)

    parent = self()
    provider = start_supervised!({Agent, fn -> nil end})
    before_fetch = start_supervised!({Agent, fn -> fn -> :ok end end}, id: :before_fetch)

    refund = %{
      "id" => large_provider_id(),
      "reference" => attrs.reference,
      "transaction" => %{"id" => attrs.transaction_id},
      "domain" => "test",
      "currency" => "ZAR",
      "amount" => attrs.amount_minor,
      "status" => "processed"
    }

    reply = fn
      %{method: "POST", request_path: "/refund"} = conn, payload ->
        accepted = %{
          refund
          | "reference" => Map.fetch!(payload, "reference"),
            "transaction" => %{"id" => Map.fetch!(payload, "transaction")},
            "amount" => Map.fetch!(payload, "amount"),
            "currency" => Map.fetch!(payload, "currency")
        }

        Agent.update(provider, fn _ -> accepted end)

        observed =
          Sandbox.unboxed_run(Repo, fn ->
            Ash.get!(PaystackRefundIntent, persisted.id, authorize?: false)
          end)

        send(parent, {:claim_at_wire, observed.state, observed.claim_id, observed.request_digest})

        # Close the actual connection after reading the entire request and before
        # sending headers. The following reads model the receiver's durable record.
        {Bandit.Adapter, %{transport: %Bandit.HTTP1.Socket{socket: socket}}} = conn.adapter
        :ok = ThousandIsland.Socket.close(socket)
        Plug.Conn.halt(%{conn | state: :sent})

      %{method: "GET", request_path: "/refund"} = conn, _ ->
        query = URI.decode_query(conn.query_string)
        accepted = Agent.get(provider, & &1)

        rows =
          list_accepted_refund(query, accepted)

        HostedCheckoutReceiver.json(conn, 200, %{
          status: true,
          data: rows,
          meta: %{page: 1, perPage: 10, total: length(rows), pageCount: length(rows)}
        })

      %{method: "GET", path_info: ["refund", provider_id]} = conn, _
      when provider_id == :erlang.map_get("id", refund) ->
        callback = Agent.get_and_update(before_fetch, &{&1, fn -> :ok end})
        callback.()
        HostedCheckoutReceiver.json(conn, 200, %{status: true, data: Agent.get(provider, & &1)})
    end

    HostedCheckoutReceiver.with_bound_receiver(reply, fn listener, tag ->
      refute function_exported?(PaystackCheckout, :build_claimed_refund_fixture, 2)
      refute function_exported?(PaystackCheckout, :read_claimed_refund_fixture, 2)

      forged = %{persisted | state: :unresolved, claim_id: uuid()}

      assert {:error, :refund_dispatch_unavailable} =
               PaystackRefundDispatch.dispatch(payer.credentials, forged, listener)

      assert {:unresolved, :uncorroborated_refund} =
               PaystackRefundDispatch.reconcile({persisted.id, {:id, refund["id"]}}, listener)

      refute_received {^tag, "GET", _, _, _}

      assert {:error, :refund_dispatch_unavailable} =
               PaystackRefundDispatch.dispatch(recipient.credentials, persisted.id, listener)

      assert {:ok, :inside_transaction} =
               Ash.transact(Purchase, fn ->
                 assert {:error, :refund_dispatch_unavailable} =
                          PaystackRefundDispatch.dispatch(
                            payer.credentials,
                            persisted.id,
                            listener
                          )

                 :inside_transaction
               end)

      refute_received {^tag, "POST", "/refund", _, _}
      assert is_nil(Agent.get(provider, & &1))

      results =
        contend(fn ->
          PaystackRefundDispatch.dispatch(payer.credentials, persisted.id, listener)
        end)

      assert Enum.all?(results, &match?({:ok, %{state: :unresolved}}, &1))

      assert_receive {^tag, "POST", "/refund", _, payload}

      assert payload == %{
               "transaction" => attrs.transaction_id,
               "reference" => attrs.reference,
               "amount" => attrs.amount_minor,
               "currency" => "ZAR"
             }

      assert_receive {:claim_at_wire, :unresolved, claim, digest}
      assert is_binary(claim) and digest == attrs.request_digest
      refute_received {^tag, "POST", "/refund", _, _}

      assert {:ok, %{state: :unresolved, claim_id: ^claim}} =
               PaystackRefundDispatch.dispatch(payer.credentials, persisted.id, listener)

      assert {:ok, %{status: :processed, provider_refund_id: provider_id}} =
               recover(persisted.id, listener)

      assert provider_id == refund["id"]

      assert [%{provider_refund_id: ^provider_id, status: :processed}] =
               refund_receipts(persisted.id, :reconciliation)

      assert_receive {^tag, "GET", "/refund", _, _}
      assert_receive {^tag, "GET", "/refund", _, _}
      assert_receive {^tag, "GET", "/refund/" <> ^provider_id, _, _}
      refute_receive {^tag, "POST", "/refund", _, _}, 6_000

      assert {:ok, %{claim_id: ^claim, state: :unresolved}} = record(attrs)
      assert_signed_receipts(persisted.id, refund, listener, before_fetch)
    end)
  end

  defp list_accepted_refund(
         %{"page" => "1", "perPage" => "10", "reference" => ref},
         %{"reference" => ref} = accepted
       ),
       do: [accepted]

  defp list_accepted_refund(
         %{"page" => "1", "perPage" => "10", "transaction" => id},
         %{"transaction" => %{"id" => id}} = accepted
       ),
       do: [accepted]

  defp list_accepted_refund(_, _), do: []

  defp recover(id, listener) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn -> PaystackRefundDispatch.reconcile(id, listener) end)
    end)
    |> Task.await()
  end

  defp assert_signed_receipts(intent_id, refund, listener, before_fetch) do
    now = System.system_time(:second)
    key = :crypto.strong_rand_bytes(32)
    mode = {:v1, [key]}

    sign = fn body ->
      timestamp = Integer.to_string(now)
      hash = :crypto.mac(:hmac, :sha512, key, [timestamp, ".", body])
      ["t=#{timestamp},v1=local:#{Base.encode16(hash, case: :lower)}"]
    end

    processed = Jason.encode!(%{event: "refund.processed", data: refund})

    pending =
      Jason.encode!(%{event: "refund.pending", data: Map.put(refund, "status", "pending")})

    wrong_amount =
      Jason.encode!(%{event: "refund.processed", data: Map.update!(refund, "amount", &(&1 + 1))})

    assert {:error, :unauthenticated} =
             HostedPaymentEvidence.ingest_paystack_refund_fixture(
               processed,
               sign.(pending),
               mode,
               now
             )

    assert {:error, :unsupported} =
             HostedPaymentEvidence.ingest_paystack_refund_fixture(
               wrong_amount,
               sign.(wrong_amount),
               mode,
               now
             )

    for body <- [processed, processed, pending] do
      assert :ok =
               HostedPaymentEvidence.ingest_paystack_refund_fixture(body, sign.(body), mode, now)
    end

    receipts = refund_receipts(intent_id, :webhook)

    assert Enum.sort(Enum.map(receipts, & &1.status)) == [:pending, :processed]
    assert Enum.map(receipts, & &1.provider_refund_id) |> Enum.uniq() == [refund["id"]]
    assert %{state: :unresolved} = Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

    failed = Jason.encode!(%{event: "refund.failed", data: Map.put(refund, "status", "failed")})

    parent = self()
    header = sign.(failed)

    callback = fn ->
      result =
        Sandbox.unboxed_run(Repo, fn ->
          HostedPaymentEvidence.ingest_paystack_refund_fixture(failed, header, mode, now)
        end)

      send(parent, {:conflicting_receipt, result})
    end

    Agent.update(before_fetch, fn _ -> callback end)

    assert {:unresolved, :conflicting_signed_evidence} = recover(intent_id, listener)
    assert_received {:conflicting_receipt, :ok}

    assert Enum.sort(Enum.map(refund_receipts(intent_id, :webhook), & &1.status)) ==
             [:failed, :pending, :processed]

    assert [%{status: :processed}] = refund_receipts(intent_id, :reconciliation)
  end

  defp refund_receipts(intent_id, source) do
    PaystackRefundReceipt
    |> Ash.Query.filter(intent_id == ^intent_id and source == ^source)
    |> Ash.read!(authorize?: false)
  end

  defp contend(operation) do
    parent = self()

    tasks = [start_contender(parent, operation), start_contender(parent, operation)]

    assert_receive {:ready, first, first_backend}, 2_000
    assert_receive {:ready, second, second_backend}, 2_000
    refute first_backend == second_backend
    send(first, :contend)
    send(second, :contend)
    Task.await_many(tasks)
  end

  defp start_contender(parent, operation) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn -> await_contender_start(parent, operation) end)
    end)
  end

  defp await_contender_start(parent, operation) do
    [[backend]] = Repo.query!("SELECT pg_backend_pid()").rows
    send(parent, {:ready, self(), backend})

    receive do
      :contend -> operation.()
    after
      2_000 -> flunk("refund contender did not receive the start signal")
    end
  end

  defp intent_attributes(source) do
    source =
      Map.put(source, :reference, Base.encode16(:crypto.strong_rand_bytes(16), case: :lower))

    assert {:ok, body} = PaystackCheckout.refund_request_body(source)

    attrs =
      Map.merge(source, %{
        authority_digest: :crypto.hash(:sha256, "synthetic proof authorization"),
        request_digest: :crypto.hash(:sha256, body)
      })

    {:ok, attrs, body}
  end

  defp record(attrs) do
    Ash.create(PaystackRefundIntent, attrs, action: :record_obligation, authorize?: false)
  end

  defp refute_source(credentials, id, component) do
    assert {:error, :refund_source_unavailable} = lookup(credentials, id, component)
  end

  defp lookup(credentials, id, component) do
    assert {:ok, {:lookup, result}} =
             Ash.transact(Purchase, fn ->
               {:lookup, PaystackRefundSource.locked(credentials, id, component)}
             end)

    result
  end
end
