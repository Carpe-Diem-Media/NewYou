if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackRefundDispatch do
    @moduledoc false

    alias NewYou.Commerce.{
      PaystackCheckout,
      PaystackCampaignTransport,
      FixtureDispute,
      PaystackExcess,
      PaystackRefundIntent,
      PaystackRefundObservation,
      PaystackRefundReceipt,
      PaystackRefundUnresolvedObservation,
      PaystackRefundSource,
      PaystackDisputeCase,
      PaystackDisputeFence,
      FixtureRefund,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.Repo

    require Ash.Query

    @unavailable {:error, :refund_dispatch_unavailable}

    if Mix.env() == :dev do
      defp approved_refund_settings(id) when is_binary(id) do
        with ^id <- System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_REFUND_ID"),
             true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?(),
             {:ok, settings} <- NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          {:ok, settings}
        else
          _ -> {:error, :refund_dispatch_unavailable}
        end
      end

      defp approved_refund_settings(_), do: {:error, :refund_dispatch_unavailable}

      @origin "https://api.paystack.co"
      @tls_options [transport_opts: [verify: :verify_peer]]
      @create_scope "NEW_YOU_PAYSTACK_TEST_APPROVED_REFUND_CREATE"
      @automatic_read_scope "NEW_YOU_PAYSTACK_TEST_APPROVED_REFUND_AUTOMATIC_READS"

      def dispatch_owned_excess(id, digest) when is_binary(id) and byte_size(digest) == 32 do
        with {:ok, _} <- approved_create_settings(id, digest) do
          fields =
            if operation_authorized?(@automatic_read_scope, id, digest),
              do: %{reconcile_after: DateTime.utc_now()},
              else: %{}

          dispatch_owner(id, digest, fields, &approved_create_request/1)
        end
      end

      def dispatch_owned_excess(_, _), do: @unavailable

      # The operation scope is separate from the owed-money decision. A manual
      # read authorization cannot admit a claim or enable Create.
      defp approved_operation_settings(operation, id, digest) do
        with true <- operation_authorized?(operation, id, digest),
             true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?(),
             {:ok, settings} <- NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          {:ok, settings}
        else
          _ -> @unavailable
        end
      end

      defp operation_authorized?(operation, id, digest) do
        scope = id <> ":" <> Base.encode16(digest, case: :lower)
        System.get_env(operation) == scope
      end

      defp approved_create_settings(id, digest),
        do: approved_operation_settings(@create_scope, id, digest)

      defp approved_create_request(intent) do
        with {:ok, settings} <- approved_create_settings(intent.id, intent.request_digest),
             {:ok, request} <-
               claimed_refund_request(intent, @origin, settings.restricted_key, @tls_options) do
          {:ok, PaystackCampaignTransport.attach(request, :refund_create)}
        end
      end

      def reconcile_manual(id) do
        with {:ok, _} <- approved_refund_settings(id),
             :ok <- PaystackCampaignTransport.open_round(:manual) do
          reconcile_claim(id, &read_approved_refund(id, &1))
        end
      end

      @doc false
      def reconcile_settlement_recovery(id, digest)
          when is_binary(id) and byte_size(digest) == 32 do
        scope = "NEW_YOU_PAYSTACK_TEST_APPROVED_SETTLEMENT_RECOVERY"

        with {:ok, settings} <- approved_operation_settings(scope, id, digest),
             {:ok,
              %PaystackRefundIntent{
                allocation: :excess,
                state: :unresolved,
                request_digest: ^digest,
                reference: reference,
                transaction_id: transaction,
                reconcile_round: 1
              }} <- Ash.get(PaystackRefundIntent, id, authorize?: false),
             {:ok, refund_id} <- prior_refund_id(id),
             :ok <- PaystackCampaignTransport.open_settlement_recovery() do
          operation = {:settlement_recovery, reference, transaction, refund_id}

          reconcile_claim(
            id,
            &read_refund(&1, @origin, settings.restricted_key, @tls_options, operation)
          )
        else
          _ -> @unavailable
        end
      end

      def reconcile_settlement_recovery(_, _), do: @unavailable

      defp prior_refund_id(id) do
        with {:ok, [%{provider_refund_id: refund_id} | _] = receipts} <-
               PaystackRefundReceipt
               |> Ash.Query.filter(intent_id == ^id and source == :reconciliation)
               |> Ash.read(authorize?: false),
             true <- Enum.all?(receipts, &(&1.provider_refund_id == refund_id)) do
          {:ok, refund_id}
        else
          _ -> @unavailable
        end
      end

      defp read_approved_refund(id, lookup) do
        with {:ok, settings} <- approved_refund_settings(id) do
          read_refund(lookup, @origin, settings.restricted_key, @tls_options, :manual)
        end
      end

      defp run_bounded_read(intent, deadline) do
        with :ok <- PaystackCampaignTransport.open_round(:scheduled) do
          result = reconcile_claim(intent.id, &read_scheduled_refund(intent, deadline, &1))
          PaystackCampaignTransport.finish_scheduled()
          result
        end
      end

      defp read_scheduled_refund(intent, deadline, lookup) do
        with true <- time_for_lookup?(deadline),
             {:ok, settings} <-
               approved_operation_settings(
                 @automatic_read_scope,
                 intent.id,
                 intent.request_digest
               ) do
          read_refund(lookup, @origin, settings.restricted_key, @tls_options, :scheduled)
        end
      end
    end

    if Mix.env() == :test do
      @fixture_key "rk_test_fixture_well218"

      def dispatch_owned_excess(id, digest, %{port: port, certificate: certificate} = listener)
          when is_binary(id) and byte_size(digest) == 32 and port in 1..65_535 and
                 is_binary(certificate) do
        {origin, options} = PaystackCheckout.loopback_connection(listener)

        fields = %{
          fixture_port: port,
          fixture_certificate: certificate,
          reconcile_after: DateTime.utc_now()
        }

        dispatch_owner(
          id,
          digest,
          fields,
          &claimed_refund_request(&1, origin, @fixture_key, options)
        )
      end

      def dispatch(credentials, id, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        {origin, options} = PaystackCheckout.loopback_connection(listener)

        dispatch_once(
          credentials,
          id,
          listener,
          &claimed_refund_request(&1, origin, @fixture_key, options)
        )
      end

      def reserve_approved(credentials, payment_id, allocation) do
        with false <- Ash.DataLayer.in_transaction?(Purchase),
             {:ok, {:ok, intent}} <-
               Ash.transact(Purchase, fn ->
                 admit_approved(credentials, payment_id, allocation)
               end) do
          {:ok, intent}
        else
          _ -> @unavailable
        end
      end

      defp admit_approved(credentials, payment_id, allocation) do
        with {:ok, source} <- PaystackRefundSource.locked(credentials, payment_id, allocation),
             {:ok, refund, authority} <-
               NewYou.Commerce.FixtureRefunds.approved_paystack_refund_locked(source),
             {:ok, body} <-
               PaystackCheckout.refund_request_body(Map.put(source, :reference, refund.reference)) do
          Ash.create(
            PaystackRefundIntent,
            Map.merge(source, %{
              reference: refund.reference,
              authority_digest: authority,
              request_digest: :crypto.hash(:sha256, body)
            }),
            action: :record_obligation,
            authorize?: false
          )
        end
      end

      def reconcile(id, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        with {:ok, id} <- Ecto.UUID.cast(id),
             {:ok, %{fixture_port: ^port, fixture_certificate: ^certificate}} <-
               Ash.get(PaystackRefundIntent, id, authorize?: false) do
          {origin, options} = PaystackCheckout.loopback_connection(listener)
          reconcile_claim(id, &read_refund(&1, origin, @fixture_key, options, nil))
        else
          _ -> {:unresolved, :uncorroborated_refund}
        end
      end

      defp run_bounded_read(intent, deadline) do
        {origin, options} =
          PaystackCheckout.loopback_connection(%{
            port: intent.fixture_port,
            certificate: intent.fixture_certificate
          })

        read = fn lookup ->
          if time_for_lookup?(deadline),
            do: read_refund(lookup, origin, @fixture_key, options, nil)
        end

        Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
          reconcile_claim(intent.id, read)
        end)
      end
    end

    defp dispatch_owner(id, digest, fields, build_request) do
      with {:ok, ^id} <- Ecto.UUID.cast(id),
           false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, decision} <-
             Ash.transact(Purchase, fn -> claim_owned_excess(id, digest, fields) end) do
        after_commit(decision, &owner_dispatch_clear?/1, build_request)
      else
        _ -> @unavailable
      end
    end

    defp claim_owned_excess(id, digest, fields) do
      with {:ok, %PaystackRefundIntent{allocation: :excess, request_digest: ^digest} = intent} <-
             Ash.get(PaystackRefundIntent, id, authorize?: false),
           {:ok, source, _} <- PaystackRefundSource.bound_locked(intent.payment_id, :excess),
           {:ok, current} <- Ash.get(PaystackRefundIntent, id, authorize?: false),
           true <- Map.take(current, Map.keys(source)) == source do
        claim_owned(current, fields)
      else
        _ -> @unavailable
      end
    end

    defp claim_owned(%PaystackRefundIntent{claim_id: id} = intent, _) when is_binary(id),
      do: {:existing, intent}

    defp claim_owned(%PaystackRefundIntent{} = intent, fields) do
      with true <- owner_dispatch_clear?(intent),
           {:ok, claimed} <-
             Ash.update(intent, Map.put(fields, :claim_id, Ash.UUID.generate()),
               action: :claim_owned_excess,
               authorize?: false
             ),
           :ok <- NewYou.Commerce.paystack_dispute_refresh_effect_locked(intent.payment_id) do
        {:claimed, claimed}
      else
        _ -> @unavailable
      end
    end

    # The next due time is at least 90 seconds away. Stop the read batch
    # within 60 seconds measured from before the reservation.
    @round_budget_ms 60_000
    @request_safety_margin_ms 12_000

    def read_due(id) do
      deadline = System.monotonic_time(:millisecond) + @round_budget_ms

      with false <- Ash.DataLayer.in_transaction?(PaystackRefundIntent),
           {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, reserved} <- Ash.transact(PaystackRefundIntent, fn -> reserve_read(id) end) do
        read_reserved(reserved, deadline)
      else
        _ -> {:error, "Refund reconciliation reservation unavailable"}
      end
    end

    defp reserve_read(id) do
      now = PaystackRefundIntent.recovery_now()

      case PaystackRefundIntent
           |> Ash.Query.filter(id == ^id and reconcile_after <= ^now and reconcile_round < 6)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok, %PaystackRefundIntent{} = intent} ->
          reserve_authorized_read(intent)

        {:ok, nil} ->
          :not_due

        error ->
          error
      end
    end

    if Mix.env() == :dev do
      defp reserve_authorized_read(intent) do
        campaign? = not is_nil(Application.get_env(:new_you, :campaign_binding))

        cond do
          not operation_authorized?(@automatic_read_scope, intent.id, intent.request_digest) ->
            with :ok <- close_schedule(intent), do: :not_due

          campaign? and intent.reconcile_round != 0 ->
            with :ok <- close_schedule(intent), do: :not_due

          PaystackCampaignTransport.scheduled_ready?() ->
            reserve_due_round(intent)

          true ->
            :not_due
        end
      end
    else
      defp reserve_authorized_read(intent), do: reserve_due_round(intent)
    end

    defp reserve_due_round(intent) do
      with {:ok, reserved} <-
             Ash.update(intent, %{}, action: :reserve_reconciliation, authorize?: false) do
        reserved
      end
    end

    defp read_reserved(:not_due, _), do: :ok

    defp read_reserved(%PaystackRefundIntent{} = intent, deadline) do
      :telemetry.execute([:new_you, :commerce, :paystack_refund, :read_reserved], %{count: 1})

      task = Task.async(fn -> run_bounded_read(intent, deadline) end)
      remaining = max(deadline - System.monotonic_time(:millisecond), 0)

      case Task.yield(task, remaining) do
        nil -> Task.shutdown(task, :brutal_kill)
        _ -> :ok
      end

      :ok
    end

    defp time_for_lookup?(deadline),
      do: System.monotonic_time(:millisecond) + @request_safety_margin_ms < deadline

    defp refund_lookup({:id, id}) when is_binary(id) do
      if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, id), do: {:ok, "/refund/" <> id, []}
    end

    defp refund_lookup({filter, value, page, per_page})
         when filter in [:reference, :transaction] and is_binary(value) and
                is_integer(page) and page > 0 and per_page in 1..50 do
      pattern = if filter == :reference, do: ~r/\A[0-9a-f]{32}\z/, else: ~r/\A[1-9][0-9]{0,19}\z/

      if Regex.match?(pattern, value) do
        {:ok, "/refund", [{filter, value}, {:page, page}, {:perPage, per_page}]}
      end
    end

    defp refund_lookup(_), do: nil

    defp read_refund(lookup, origin, key, connect_options, round) do
      with {:ok, path, query} <- refund_lookup(lookup) do
        {options, collect} = PaystackCheckout.transport_options(connect_options, 3_000)

        Req.Request.new(
          method: :get,
          url: origin <> path,
          headers: [{"authorization", "Bearer " <> key}],
          options: [params: query] ++ options
        )
        |> Req.Steps.attach()
        |> Map.replace!(:into, collect)
        |> PaystackCampaignTransport.attach(round)
        |> Req.Request.run_request()
        |> elem(1)
      end
    end

    defp claimed_refund_request(
           %{state: :unresolved, claim_id: claim, request_digest: digest} = intent,
           origin,
           key,
           connection_options
         )
         when is_binary(claim) do
      with {:ok, body} <- PaystackCheckout.refund_request_body(intent),
           true <- :crypto.hash(:sha256, body) == digest do
        {options, collect} = PaystackCheckout.transport_options(connection_options, 3_000)

        request =
          Req.Request.new(
            method: :post,
            url: origin <> "/refund",
            headers: [{"authorization", "Bearer " <> key}, {"content-type", "application/json"}],
            body: body,
            options: options
          )
          |> Req.Steps.attach()
          |> Map.replace!(:into, collect)

        {:ok, request}
      else
        _ -> {:error, :refund_dispatch_unavailable}
      end
    end

    @refund_page_size 10
    @refund_page_limit 3

    defp reconcile_claim(id, read) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %PaystackRefundIntent{state: :unresolved, claim_id: claim} = intent}
           when is_binary(claim) <- Ash.get(PaystackRefundIntent, id, authorize?: false),
           {:ok, [_] = reference_rows} <-
             list_refunds(read, :reference, intent.reference),
           {:ok, source_rows} <- list_refunds(read, :transaction, intent.transaction_id),
           {:ok, observation} <-
             PaystackRefundObservation.reconcile_with_fetch(
               reference_rows,
               source_rows,
               intent,
               &read.({:id, &1})
             ) do
        retain_reconciliation(intent, observation)
      else
        {:unresolved, _} = unresolved -> unresolved
        _ -> {:unresolved, :uncorroborated_refund}
      end
    end

    defp retain_reconciliation(intent, observation) do
      result =
        Repo.without_query_telemetry(fn ->
          Ash.transact(Purchase, fn -> retain_locked(intent, observation) end)
        end)

      case result do
        {:ok, {:blocked, reason}} -> {:unresolved, reason}
        {:ok, {:observed, true}} -> {:unresolved, :conflicting_signed_evidence}
        {:ok, {:observed, false}} -> {:ok, observation}
        _ -> {:unresolved, :signed_evidence_unavailable}
      end
    end

    defp retain_locked(intent, observation) do
      # Take the source lock before the intent. Signed intake only takes the intent.
      with {:ok, source, _} <-
             PaystackRefundSource.bound_locked(intent.payment_id, intent.allocation),
           {:ok, current} <-
             PaystackRefundIntent
             |> Ash.Query.filter(id == ^intent.id and claim_id == ^intent.claim_id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           %PaystackRefundIntent{} <- current,
           true <- Map.take(current, Map.keys(source)) == source,
           {:ok, conflict?} <- conflict?(current.id, observation),
           {:ok, evidence} <- record_observation(current.id, observation),
           {:ok, :clear} <- PaystackExcess.reconciliation_locked(source),
           :ok <- settle_if_approved(source, current, evidence, conflict?) do
        {:observed, conflict?}
      else
        {:ok, :collection_identity_unresolved} -> {:blocked, :collection_identity_unresolved}
        # A competing correction withholds settlement. Retain the observation.
        {:blocked, :competing_dispute} = blocked -> blocked
        _ -> {:error, :refund_evidence_unavailable}
      end
    end

    @doc false
    def reconcile_retained_processed_for_dispute(case_id) when is_binary(case_id) do
      if Ash.DataLayer.in_transaction?(Purchase) do
        {:error, :refund_dispatch_unavailable}
      else
        reconcile_retained_processed_transaction(case_id)
      end
    end

    def reconcile_retained_processed_for_dispute(_),
      do: {:error, :refund_dispatch_unavailable}

    defp reconcile_retained_processed_transaction(case_id) do
      case dispute_refund_transaction(fn -> reconcile_retained_processed_locked(case_id) end) do
        {:ok, :ok} -> :ok
        {:ok, {:error, reason}} when is_atom(reason) -> {:error, reason}
        _ -> {:error, :refund_dispatch_unavailable}
      end
    end

    defp dispute_refund_transaction(fun),
      do: Repo.without_query_telemetry(fn -> Ash.transact(Purchase, fun) end)

    defp reconcile_retained_processed_locked(case_id) do
      with {:ok, %PaystackDisputeCase{payment_id: payment_id}} <-
             Ash.get(PaystackDisputeCase, case_id, authorize?: false),
           {:ok, %VerifiedPayment{purchase_id: purchase_id}} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, %Purchase{}} <- lock_purchase(purchase_id),
           {:ok, %PaystackDisputeCase{state: :restored}} <-
             Ash.read_one(
               Ash.Query.filter(PaystackDisputeCase, id == ^case_id),
               authorize?: false
             ),
           {:ok, true} <- PaystackDisputeFence.refund_clear_locked?(payment_id) do
        settle_retained_processed_locked(payment_id)
      else
        {:ok, _other_state} -> :ok
        _ -> {:error, :refund_evidence_unavailable}
      end
    end

    defp lock_purchase(id) do
      Purchase
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    defp settle_retained_processed_locked(payment_id) do
      case PaystackRefundIntent
           |> Ash.Query.filter(
             payment_id == ^payment_id and state == :unresolved and not is_nil(claim_id)
           )
           |> Ash.Query.select([:id])
           |> Ash.read(authorize?: false) do
        {:ok, intents} -> Enum.reduce_while(intents, :ok, &settle_retained_one/2)
        _ -> {:error, :refund_evidence_unavailable}
      end
    end

    defp settle_retained_one(%{id: id}, :ok) do
      case settle_retained_processed_intent_locked(id) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end

    defp settle_retained_processed_intent_locked(id) do
      with {:ok, %PaystackRefundIntent{state: :unresolved, claim_id: claim} = intent}
           when is_binary(claim) <-
             PaystackRefundIntent
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           {:ok, source, _purchase} <-
             PaystackRefundSource.bound_locked(intent.payment_id, intent.allocation),
           true <- Map.take(intent, Map.keys(source)) == source,
           {:ok, receipts} <- processed_reconciliation_receipts(intent.id),
           [provider_refund_id] <- receipts |> Enum.map(& &1.provider_refund_id) |> Enum.uniq(),
           [%{id: receipt_id}] <-
             Enum.filter(receipts, &(&1.provider_refund_id == provider_refund_id)),
           {:ok, false} <-
             conflict?(intent.id, %{provider_refund_id: provider_refund_id, status: :processed}),
           {:ok, :clear} <- PaystackExcess.reconciliation_locked(source),
           :ok <-
             settle_if_approved(
               source,
               intent,
               %{status: :processed, id: receipt_id},
               false
             ) do
        :ok
      else
        {:ok, _} -> :ok
        {:error, _} = error -> error
        _ -> :ok
      end
    end

    defp processed_reconciliation_receipts(intent_id) do
      PaystackRefundReceipt
      |> Ash.Query.filter(
        intent_id == ^intent_id and source == :reconciliation and status == :processed
      )
      |> Ash.Query.select([:id, :provider_refund_id])
      |> Ash.read(authorize?: false)
    end

    defp settle_if_approved(
           %{allocation: :excess} = source,
           intent,
           %{status: :processed, id: id},
           false
         ) do
      with {:ok, %FixtureRefund{state: state}, _authority} <-
             PaystackExcess.owned_refund_locked(source),
           :ok <- settle_excess_once(state, source, id) do
        if state == :owed, do: close_schedule(intent), else: :ok
      end
    end

    if Mix.env() == :test do
      defp settle_if_approved(source, intent, %{status: :processed, id: id}, false) do
        case NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(source.payment_id) do
          {:ok, true} -> settle_test_approved(source, intent, id)
          {:ok, false} -> {:blocked, :competing_dispute}
          _ -> {:error, :dispute_fence_unavailable}
        end
      end
    end

    defp settle_if_approved(_, _, _, _), do: :ok

    if Mix.env() == :test do
      defp settle_test_approved(source, intent, id) do
        case NewYou.Commerce.FixtureRefunds.approved_paystack_refund_locked(source) do
          {:ok, %FixtureRefund{state: :owed}, _} ->
            with :ok <- NewYou.Commerce.FixtureRefunds.settle_approved_paystack_locked(id),
                 do: close_schedule(intent)

          _ ->
            :ok
        end
      end
    end

    defp settle_excess_once(:owed, source, evidence_id),
      do: PaystackExcess.settle_locked(source, evidence_id)

    defp settle_excess_once(:processed, _source, _evidence_id), do: :ok
    defp settle_excess_once(_, _source, _evidence_id), do: :ok

    defp close_schedule(intent) do
      with {:ok, _} <-
             Ash.update(intent, %{}, action: :complete_reconciliation, authorize?: false),
           do: NewYou.Commerce.paystack_dispute_refresh_effect_locked(intent.payment_id)
    end

    @doc "Check a committed processed receipt against all recorded observations for its intent."
    @spec committed_receipt_conflict?(Ecto.UUID.t(), Ecto.UUID.t()) ::
            {:ok, boolean() | :inconclusive} | {:error, :refund_dispatch_unavailable}
    def committed_receipt_conflict?(intent_id, receipt_id)
        when is_binary(intent_id) and is_binary(receipt_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok,
            %PaystackRefundReceipt{
              intent_id: ^intent_id,
              source: :reconciliation,
              status: :processed
            } = receipt} <- Ash.get(PaystackRefundReceipt, receipt_id, authorize?: false),
           {:ok, existing_conflict?} <- conflict?(intent_id, receipt),
           {:ok, later_observation} <- committed_nonterminal_observation(intent_id, receipt) do
        cond do
          existing_conflict? -> {:ok, true}
          later_observation == :conflicting -> {:ok, true}
          later_observation == :inconclusive -> {:ok, :inconclusive}
          true -> {:ok, false}
        end
      else
        _ -> @unavailable
      end
    end

    def committed_receipt_conflict?(_, _), do: @unavailable

    defp committed_nonterminal_observation(
           intent_id,
           %{
             provider_refund_id: provider_refund_id,
             received_at: %DateTime{} = received_at
           }
         ) do
      with {:ok, later?} <-
             nonterminal_observation_after?(intent_id, provider_refund_id, received_at),
           {:ok, equal_time?} <-
             nonterminal_observation_at?(intent_id, provider_refund_id, received_at),
           {:ok, possible_duplicate?} <-
             reconciliation_observation_before?(intent_id, provider_refund_id, received_at) do
        cond do
          later? -> {:ok, :conflicting}
          equal_time? or possible_duplicate? -> {:ok, :inconclusive}
          true -> {:ok, :consistent}
        end
      end
    end

    defp committed_nonterminal_observation(_, _), do: {:ok, :inconclusive}

    defp nonterminal_observation_after?(intent_id, provider_refund_id, received_at) do
      PaystackRefundReceipt
      |> Ash.Query.filter(
        intent_id == ^intent_id and provider_refund_id == ^provider_refund_id and
          status in [:pending, :processing, :needs_attention] and received_at > ^received_at
      )
      |> Ash.exists(authorize?: false)
    end

    defp nonterminal_observation_at?(intent_id, provider_refund_id, received_at) do
      PaystackRefundReceipt
      |> Ash.Query.filter(
        intent_id == ^intent_id and provider_refund_id == ^provider_refund_id and
          status in [:pending, :processing, :needs_attention] and received_at == ^received_at
      )
      |> Ash.exists(authorize?: false)
    end

    # Reconciliation upserts keep the original timestamp for a repeated digest.
    # A matching earlier reconciliation row therefore cannot prove that the
    # same observation was not evaluated again after the processed receipt.
    defp reconciliation_observation_before?(intent_id, provider_refund_id, received_at) do
      PaystackRefundReceipt
      |> Ash.Query.filter(
        intent_id == ^intent_id and source == :reconciliation and
          provider_refund_id == ^provider_refund_id and
          status in [:pending, :processing, :needs_attention] and received_at < ^received_at
      )
      |> Ash.exists(authorize?: false)
    end

    defp conflict?(id, %{provider_refund_id: provider_id, status: observed}) do
      with {:ok, qualified_conflict?} <-
             PaystackRefundReceipt
             |> Ash.Query.filter(intent_id == ^id)
             |> Ash.Query.filter(
               provider_refund_id != ^provider_id or
                 (status in [:processed, :failed] and status != ^observed)
             )
             |> Ash.exists(authorize?: false),
           {:ok, unresolved_conflict?} <-
             PaystackRefundUnresolvedObservation.conflicting_identity?(id, provider_id) do
        {:ok, qualified_conflict? or unresolved_conflict?}
      end
    end

    defp record_observation(id, observation) do
      %{provider_refund_id: provider_refund_id, status: status} = observation

      digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({:reconciliation, observation}, [:deterministic])
        )

      Ash.create(
        PaystackRefundReceipt,
        %{
          intent_id: id,
          digest: digest,
          source: :reconciliation,
          provider_refund_id: provider_refund_id,
          status: status
        },
        action: :receive_evidence,
        authorize?: false
      )
    end

    defp list_refunds(read, filter, value) do
      PaystackRefundObservation.collect(
        fn page -> read.({filter, value, page, @refund_page_size}) end,
        @refund_page_size,
        @refund_page_limit
      )
    end

    if Mix.env() == :test do
      defp dispatch_once(credentials, id, listener, build_request) do
        with false <- Ash.DataLayer.in_transaction?(Purchase),
             {:ok, id} <- Ecto.UUID.cast(id),
             {:ok, decision} <-
               Ash.transact(Purchase, fn -> claim_locked(credentials, id, listener) end) do
          after_commit(decision, &claim_scope_clear?/1, build_request)
        else
          _ -> @unavailable
        end
      end

      defp claim_locked(credentials, id, listener) do
        with {:ok, %PaystackRefundIntent{payment_id: payment, allocation: allocation}} <-
               Ash.get(PaystackRefundIntent, id, authorize?: false),
             {:ok, source} <- PaystackRefundSource.locked(credentials, payment, allocation),
             {:ok, %PaystackRefundIntent{} = current} <-
               Ash.get(PaystackRefundIntent, id, authorize?: false),
             true <- Map.take(current, Map.keys(source)) == source,
             true <- dispatch_scope_clear?(source, current) do
          claim(current, listener)
        else
          _ -> @unavailable
        end
      end

      defp dispatch_scope_clear?(_, %{claim_id: id}) when is_binary(id), do: true

      defp dispatch_scope_clear?(%{allocation: :excess}, intent),
        do: owner_dispatch_clear?(intent)

      defp dispatch_scope_clear?(source, intent) do
        case NewYou.Commerce.FixtureRefunds.approved_paystack_refund_locked(source) do
          {:ok, refund, binding} ->
            refund.state == :owed and refund.reference == intent.reference and
              binding == intent.authority_digest and
              NewYou.Commerce.FixtureDisputes.refund_clear?(source.payment_id) == {:ok, true} and
              NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(source.payment_id) ==
                {:ok, true}

          _ ->
            false
        end
      end

      defp claim(%PaystackRefundIntent{claim_id: nil, state: :owed} = intent, listener) do
        action = if intent.allocation == :excess, do: :claim_owned_excess, else: :claim

        with {:ok, claimed} <-
               Ash.update(
                 intent,
                 %{
                   claim_id: Ash.UUID.generate(),
                   fixture_port: listener.port,
                   fixture_certificate: listener.certificate,
                   reconcile_after: DateTime.utc_now()
                 },
                 action: action,
                 authorize?: false
               ),
             :ok <- NewYou.Commerce.paystack_dispute_refresh_effect_locked(intent.payment_id) do
          {:claimed, claimed}
        end
      end

      defp claim(%PaystackRefundIntent{} = intent, _), do: {:existing, intent}

      defp claim_scope_clear?(intent) do
        with {:ok, source, _} <-
               PaystackRefundSource.bound_locked(intent.payment_id, intent.allocation) do
          dispatch_scope_clear?(source, %{intent | claim_id: nil})
        end
      end
    end

    defp owner_dispatch_clear?(intent) do
      with {:ok, source, _} <- PaystackRefundSource.bound_locked(intent.payment_id, :excess),
           true <- Map.take(intent, Map.keys(source)) == source,
           {:ok, refund, binding} <- PaystackExcess.owned_refund_locked(source),
           true <- refund.state == :owed and refund.reference == intent.reference,
           true <- binding == intent.authority_digest,
           {:ok, :clear} <- PaystackExcess.reconciliation_locked(source),
           {:ok, true} <- FixtureDispute.refund_clear_locked?(source.payment_id),
           {:ok, true} <-
             NewYou.Commerce.PaystackDisputeFence.refund_clear_locked?(source.payment_id) do
        true
      else
        _ -> false
      end
    end

    defp after_commit({:existing, intent}, _source_clear?, _build_request), do: {:ok, intent}

    defp after_commit({:claimed, intent}, source_clear?, build_request) do
      with {:ok, committed} <- independently_committed(intent),
           {:ok, true} <- Ash.transact(Purchase, fn -> source_clear?.(committed) end),
           :ok <-
             :telemetry.execute([:new_you, :commerce, :paystack_refund, :dispatch_claimed], %{
               count: 1
             }),
           {:ok, request} <- build_request.(committed) do
        # Silence is ambiguous. Only qualified observations can advance the claim.
        _result = Req.Request.run_request(request)
        {:ok, committed}
      else
        _ -> @unavailable
      end
    end

    defp independently_committed(intent) do
      observer = Task.async(fn -> observe_claim(intent) end)

      case Task.yield(observer, 2_000) do
        {:ok, matching} ->
          matching

        nil ->
          Task.shutdown(observer, :brutal_kill)
          @unavailable
      end
    end

    defp observe_claim(intent) do
      if Mix.env() == :test do
        Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn -> read_claim(intent) end)
      else
        read_claim(intent)
      end
    rescue
      _ -> @unavailable
    end

    defp read_claim(%{id: id, claim_id: claim_id, request_digest: digest}) do
      Repo.without_query_telemetry(fn ->
        case Ash.get(PaystackRefundIntent, id, authorize?: false, timeout: 1_000) do
          {:ok, %{state: :unresolved, claim_id: ^claim_id, request_digest: ^digest}} = matching ->
            matching

          _ ->
            @unavailable
        end
      end)
    end
  end
end
