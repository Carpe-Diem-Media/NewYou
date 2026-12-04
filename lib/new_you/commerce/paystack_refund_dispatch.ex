if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackRefundDispatch do
    @moduledoc false

    alias NewYou.Commerce.{
      PaystackCheckout,
      PaystackRefundIntent,
      PaystackRefundObservation,
      PaystackRefundReceipt,
      PaystackRefundSource,
      Purchase
    }

    alias NewYou.Repo

    require Ash.Query

    if Mix.env() == :test, do: @unavailable({:error, :refund_dispatch_unavailable})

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

      def reconcile_manual(id) do
        with {:ok, _} <- approved_refund_settings(id) do
          reconcile_claim(id, &read_approved_refund(id, &1))
        end
      end

      defp read_approved_refund(id, lookup) do
        with {:ok, settings} <- approved_refund_settings(id) do
          read_refund(lookup, @origin, settings.restricted_key, @tls_options)
        end
      end
    end

    if Mix.env() == :test do
      @fixture_key "rk_test_fixture_well218"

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
          reconcile_claim(id, &read_refund(&1, origin, @fixture_key, options))
        else
          _ -> {:unresolved, :uncorroborated_refund}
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
            with {:ok, reserved} <-
                   Ash.update(intent, %{}, action: :reserve_reconciliation, authorize?: false) do
              reserved
            end

          {:ok, nil} ->
            :not_due

          error ->
            error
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

      defp run_bounded_read(intent, deadline) do
        Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
          {origin, options} =
            PaystackCheckout.loopback_connection(%{
              port: intent.fixture_port,
              certificate: intent.fixture_certificate
            })

          reconcile_claim(intent.id, &bounded_lookup(&1, origin, options, deadline))
        end)
      end

      defp bounded_lookup(lookup, origin, options, deadline) do
        if System.monotonic_time(:millisecond) + @request_safety_margin_ms < deadline do
          read_refund(lookup, origin, @fixture_key, options)
        end
      end
    end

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

    defp read_refund(lookup, origin, key, connect_options) do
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
        |> Req.Request.run_request()
        |> elem(1)
      end
    end

    if Mix.env() == :test do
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
           :ok <- settle_if_approved(source, current, evidence, conflict?) do
        {:observed, conflict?}
      else
        # A competing correction withholds settlement. Retain the observation.
        {:blocked, :competing_dispute} = blocked -> blocked
        _ -> {:error, :refund_evidence_unavailable}
      end
    end

    if Mix.env() == :test do
      defp settle_if_approved(source, intent, %{status: :processed, id: id}, false) do
        case NewYou.Commerce.FixtureRefunds.approved_paystack_refund_locked(source) do
          {:ok, _, _} ->
            with :ok <- NewYou.Commerce.FixtureRefunds.settle_approved_paystack_locked(id),
                 {:ok, _} <-
                   Ash.update(intent, %{}, action: :complete_reconciliation, authorize?: false) do
              :ok
            end

          _ ->
            :ok
        end
      end
    end

    defp settle_if_approved(_, _, _, _), do: :ok

    defp conflict?(id, %{provider_refund_id: provider_id, status: observed}) do
      PaystackRefundReceipt
      |> Ash.Query.filter(intent_id == ^id)
      |> Ash.Query.filter(
        provider_refund_id != ^provider_id or
          (status in [:processed, :failed] and status != ^observed)
      )
      |> Ash.exists(authorize?: false)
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
          after_commit(decision, build_request)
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

      defp dispatch_scope_clear?(source, intent) do
        case NewYou.Commerce.FixtureRefunds.approved_paystack_refund_locked(source) do
          {:ok, refund, binding} ->
            refund.state == :owed and refund.reference == intent.reference and
              binding == intent.authority_digest and
              NewYou.Commerce.FixtureDisputes.refund_clear?(source.payment_id) == {:ok, true}

          _ ->
            false
        end
      end

      defp claim(%PaystackRefundIntent{claim_id: nil, state: :owed} = intent, listener) do
        with {:ok, claimed} <-
               Ash.update(
                 intent,
                 %{
                   claim_id: Ash.UUID.generate(),
                   fixture_port: listener.port,
                   fixture_certificate: listener.certificate,
                   reconcile_after: DateTime.utc_now()
                 },
                 action: :claim,
                 authorize?: false
               ) do
          {:claimed, claimed}
        end
      end

      defp claim(%PaystackRefundIntent{} = intent, _), do: {:existing, intent}

      defp after_commit({:existing, intent}, _build_request), do: {:ok, intent}

      defp after_commit({:claimed, intent}, build_request) do
        with {:ok, committed} <- independently_committed(intent),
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
end
