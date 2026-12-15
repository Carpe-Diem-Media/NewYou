defmodule NewYou.Commerce.HostedPaymentEvidence do
  @moduledoc false

  if Mix.env() in [:dev, :test] do
    alias NewYou.Commerce

    alias NewYou.Commerce.{
      HostedDispatch,
      HostedPaymentReceipt,
      PaystackCampaignTransport,
      PaystackCheckout,
      PaystackExcess,
      PaystackExcessVerifyClaim,
      PaystackPaymentObservation,
      PaystackResponse,
      PaystackVerifyGate,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.Repo

    require Ash.Query

    @body_limit 8_192
    @excess_verify_scope "NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_VERIFY"

    if Mix.env() == :test do
      @synthetic_dispute_integration 259
      @max_amount_minor 9_223_372_036_854_775_807

      @spec ingest(binary(), [binary()]) ::
              :ok | {:error, :unauthenticated | :unsupported | :unavailable}
      def ingest(raw, [signature]) when byte_size(raw) <= @body_limit do
        key = Application.get_env(:new_you, :fixture_webhook_key)

        with true <- is_binary(key) and byte_size(key) >= 32,
             {:ok, decoded} when byte_size(decoded) == 64 <-
               Base.decode16(signature, case: :lower),
             true <- Plug.Crypto.secure_compare(decoded, :crypto.mac(:hmac, :sha512, key, raw)) do
          result = persist_webhook(raw)
          emit(:receipt, if(result == :ok, do: :accepted, else: elem(result, 1)))
          result
        else
          _ -> rejected()
        end
      end

      def ingest(_, _), do: rejected()

      @doc false
      @spec ingest_paystack_dispute_fixture(binary(), [binary()]) ::
              :ok | {:error, :unauthenticated | :unsupported | :unavailable}
      def ingest_paystack_dispute_fixture(raw, [signature]) when byte_size(raw) <= @body_limit do
        key = Application.get_env(:new_you, :fixture_webhook_key)

        with true <- is_binary(key) and byte_size(key) >= 32,
             {:ok, decoded} when byte_size(decoded) == 64 <-
               Base.decode16(signature, case: :lower),
             true <- Plug.Crypto.secure_compare(decoded, :crypto.mac(:hmac, :sha512, key, raw)),
             {:ok, %{"event" => event} = envelope} <- Jason.decode(raw),
             true <- map_size(envelope) == 2,
             true <-
               event in [
                 "charge.dispute.create",
                 "charge.dispute.remind",
                 "charge.dispute.resolve"
               ] do
          result = NewYou.Commerce.PaystackDisputeEvidence.receive_webhook(raw, envelope)
          emit(:receipt, if(result == :ok, do: :accepted, else: elem(result, 1)))
          result
        else
          _ -> rejected()
        end
      end

      def ingest_paystack_dispute_fixture(_, _), do: rejected()

      @doc false
      def ingest_paystack_test(raw, signatures, []) when byte_size(raw) <= @body_limit do
        with <<_::256>> = key <- Application.get_env(:new_you, :fixture_webhook_key),
             true <-
               PaystackPaymentObservation.authenticated?(
                 raw,
                 signatures,
                 [],
                 {:v1, [key]},
                 System.system_time(:second)
               ) do
          NewYou.Commerce.PaystackDisputeEvidence.receive_authenticated(
            raw,
            @synthetic_dispute_integration
          )
        else
          _ -> rejected()
        end
      end

      def ingest_paystack_test(_, _, _), do: rejected()

      defp rejected do
        emit(:receipt, :unauthenticated)
        {:error, :unauthenticated}
      end

      defp persist_webhook(raw) do
        case Jason.decode(raw) do
          {:ok, %{"event" => event, "data" => data} = envelope}
          when event in ["charge.success", "charge.pending", "charge.excess"] and
                 map_size(envelope) == 2 ->
            record_webhook(raw, data, event)

          {:ok, %{"event" => "refund." <> _ = event, "data" => data} = envelope}
          when map_size(envelope) == 2 ->
            NewYou.Commerce.FixtureRefundEvidence.receive_webhook(raw, event, data)

          {:ok, %{"event" => "fixture.dispute", "data" => data} = envelope}
          when map_size(envelope) == 2 ->
            NewYou.Commerce.FixtureDisputeEvidence.receive_webhook(raw, data)

          _ ->
            {:error, :unsupported}
        end
      end

      defp record_webhook(raw, data, event) do
        case normalize(data) do
          %{reference: _} = observation ->
            outcome = event_outcome(event, observation.outcome)

            Repo.without_query_telemetry(fn ->
              commit_webhook(raw, %{observation | outcome: outcome})
            end)

          _ ->
            {:error, :unsupported}
        end
      end

      defp event_outcome("charge.success", :pending), do: :invalid_event
      defp event_outcome("charge.pending", :succeeded), do: :invalid_event
      defp event_outcome("charge.excess", :succeeded), do: :excess
      defp event_outcome("charge.excess", :pending), do: :invalid_event
      defp event_outcome(_, outcome), do: outcome
    end

    if Mix.env() == :dev do
      @doc """
      Authenticate an exact raw Paystack TEST notification and acknowledge only after
      the durable receipt is independently visible. No business outcome is accepted
      from an unauthenticated payload.
      """
      @spec ingest_paystack_test(binary(), [binary()], [binary()]) ::
              :ok | {:error, :unauthenticated | :unsupported | :unavailable}
      def ingest_paystack_test(raw, new_headers, legacy_headers)
          when byte_size(raw) <= @body_limit do
        result =
          with {:ok, settings} <- NewYou.Commerce.PaystackTestIntegration.webhook_settings(),
               true <-
                 PaystackPaymentObservation.authenticated?(
                   raw,
                   new_headers,
                   legacy_headers,
                   settings,
                   System.system_time(:second)
                 ) do
            persist_paystack_webhook(raw, settings)
          else
            _ -> {:error, :unauthenticated}
          end

        emit(:receipt, if(result == :ok, do: :accepted, else: elem(result, 1)))
        result
      end

      def ingest_paystack_test(_, _, _), do: {:error, :unauthenticated}

      defp persist_paystack_webhook(raw, settings) do
        case Jason.decode(raw) do
          {:ok, event} -> persist_paystack_event(raw, event, settings)
          _ -> {:error, :unsupported}
        end
      end

      defp persist_paystack_event(raw, %{"event" => "refund." <> _} = event, {:v1, _}) do
        case Integer.parse(System.get_env("NEW_YOU_PAYSTACK_TEST_WEBHOOK_INTEGRATION_ID", "")) do
          {integration, ""} when integration > 0 ->
            receive_authenticated_refund(
              raw,
              event,
              &qualify_provider_refund(&1, &2, integration)
            )

          _ ->
            {:error, :unavailable}
        end
      end

      defp persist_paystack_event(_, %{"event" => "refund." <> _}, _),
        do: {:error, :unauthenticated}

      defp persist_paystack_event(_, %{"event" => "charge.dispute." <> _}, _),
        do: {:error, :unsupported}

      defp persist_paystack_event(raw, event, _) do
        with {:ok, observation} <- paystack_webhook_observation(event) do
          Repo.without_query_telemetry(fn -> commit_webhook(raw, observation) end)
        end
      end

      defp paystack_webhook_observation(%{"event" => "charge.success", "data" => data})
           when is_map(data) do
        observation = PaystackPaymentObservation.normalize(data)

        outcome =
          if observation.outcome == :pending, do: :invalid_event, else: observation.outcome

        {:ok, %{observation | outcome: outcome}}
      end

      defp paystack_webhook_observation(%{
             "event" => "charge." <> kind,
             "data" => %{"domain" => "test", "reference" => reference}
           })
           when kind != "dispute" and byte_size(kind) in 1..64 and
                  is_binary(reference) and byte_size(reference) == 32 do
        # Only direct charge events enter this adapter. The unknown event
        # can identify a reference but cannot supply financial evidence.
        if kind =~ ~r/\A[a-z][a-z0-9_]*\z/ and reference =~ ~r/\A[0-9a-f]{32}\z/ do
          {:ok, %{reference: reference, outcome: :unknown}}
        else
          {:error, :unsupported}
        end
      end

      defp paystack_webhook_observation(_), do: {:error, :unsupported}
    end

    alias NewYou.Commerce.{
      FixtureRefund,
      PaystackRefundIntent,
      PaystackRefundObservation,
      PaystackRefundReceipt,
      PaystackRefundUnresolvedObservation
    }

    if Mix.env() == :test do
      def ingest_paystack_refund_fixture(
            raw,
            headers,
            mode,
            now,
            qualify \\ &PaystackRefundObservation.qualify/2
          )

      def ingest_paystack_refund_fixture(raw, headers, {:v1, _} = settings, now, qualify)
          when is_binary(raw) and byte_size(raw) <= @body_limit do
        if PaystackPaymentObservation.authenticated?(raw, headers, [], settings, now) do
          case Jason.decode(raw) do
            {:ok, event} -> receive_authenticated_refund(raw, event, qualify)
            _ -> {:error, :unsupported}
          end
        else
          {:error, :unauthenticated}
        end
      end
    end

    defp receive_authenticated_refund(
           raw,
           %{
             "event" => "refund." <> status,
             "data" => %{"status" => status, "reference" => ref} = data
           },
           qualify
         )
         when is_binary(ref) and byte_size(ref) == 32 do
      Repo.without_query_telemetry(fn ->
        persist_signed_refund(raw, ref, data, qualify)
      end)
    end

    defp receive_authenticated_refund(_, _, _), do: {:error, :unsupported}

    defp persist_signed_refund(raw, reference, data, qualify) do
      with false <- Ash.DataLayer.in_transaction?(PaystackRefundReceipt),
           {:ok, receipt}
           when is_struct(receipt, PaystackRefundReceipt) or
                  is_struct(receipt, PaystackRefundUnresolvedObservation) <-
             Ash.transact(PaystackRefundIntent, fn ->
               record_locked_refund(raw, reference, data, qualify)
             end),
           true <- committed_refund_receipt?(receipt) do
        :ok
      else
        {:ok, :unsupported} -> {:error, :unsupported}
        _ -> {:error, :unavailable}
      end
    end

    defp record_locked_refund(raw, reference, data, qualify) do
      with {:ok, %PaystackRefundIntent{claim_id: claim} = intent} when is_binary(claim) <-
             PaystackRefundIntent
             |> Ash.Query.filter(reference == ^reference)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           qualification <- qualify.(data, intent) do
        attributes = %{intent_id: intent.id, digest: :crypto.hash(:sha256, raw)}

        result = persist_refund_qualification(qualification, attributes, intent)

        case result do
          {:ok, receipt} -> receipt
          other -> other
        end
      else
        {:error, _} = error -> error
        _ -> :unsupported
      end
    end

    defp persist_refund_qualification({:ok, observation}, attributes, _intent) do
      Ash.create(
        PaystackRefundReceipt,
        Map.merge(attributes, %{
          provider_refund_id: observation.provider_refund_id,
          status: observation.status
        }),
        action: :receive_evidence,
        authorize?: false
      )
    end

    defp persist_refund_qualification(
           {:unresolved, {:unknown_status, %{provider_refund_id: id}}},
           attributes,
           _intent
         ),
         do: retain_unknown_refund(attributes, id)

    defp persist_refund_qualification(
           {:unresolved, {:unknown_conflicting_id, %{provider_refund_id: id}}},
           attributes,
           intent
         ) do
      case owed_excess_refund?(intent) do
        {:ok, true} -> retain_unknown_refund(attributes, id)
        {:ok, false} -> :unsupported
        {:error, _} = error -> error
      end
    end

    defp persist_refund_qualification(_, _, _), do: :unsupported

    defp retain_unknown_refund(attributes, provider_refund_id) do
      Ash.create(
        PaystackRefundUnresolvedObservation,
        Map.put(attributes, :provider_refund_id, provider_refund_id),
        action: :receive_evidence,
        authorize?: false
      )
    end

    # Settlement takes the purchase lock before the intent lock. The intent
    # lock already held here serializes this read without reversing that order.
    defp owed_excess_refund?(intent) do
      FixtureRefund
      |> Ash.Query.filter(
        payment_id == ^intent.payment_id and purchase_id == ^intent.purchase_id and
          allocation == :excess and state == :owed
      )
      |> Ash.exists(authorize?: false)
    end

    @doc false
    def qualify_provider_refund(
          data,
          %PaystackRefundIntent{
            allocation: :excess,
            purchase_id: purchase_id,
            transaction_id: transaction
          } = intent,
          integration
        ) do
      with {:ok,
            %VerifiedPayment{
              purchase_id: ^purchase_id,
              collection_kind: :excess,
              provider_transaction_id: ^transaction,
              provider_receipt_id: receipt_id
            }} <- Ash.get(VerifiedPayment, intent.payment_id, authorize?: false),
           {:ok,
            %HostedPaymentReceipt{
              provider: :paystack,
              integration: :voelgoedwinkel,
              environment: :test,
              source: :verify,
              state: :qualified,
              classification: :excess_recorded,
              transaction_id: ^transaction,
              reference: reference,
              requested_reference: reference
            }}
           when is_binary(reference) <-
             Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false),
           {:ok, receipts} <-
             PaystackRefundReceipt
             |> Ash.Query.filter(intent_id == ^intent.id and source == :reconciliation)
             |> Ash.Query.select([:provider_refund_id])
             |> Ash.read(authorize?: false),
           refund_ids when length(refund_ids) <= 1 <-
             receipts |> Enum.map(& &1.provider_refund_id) |> Enum.uniq() do
        expected =
          Map.merge(intent, %{
            transaction_reference: reference,
            provider_integration: integration,
            provider_refund_id: List.first(refund_ids)
          })

        PaystackRefundObservation.qualify_webhook(data, expected)
      else
        _ -> {:unresolved, :unqualified_refund}
      end
    end

    def qualify_provider_refund(_, _, _), do: {:unresolved, :unqualified_refund}

    defp committed_refund_receipt?(%resource{id: id})
         when resource in [PaystackRefundReceipt, PaystackRefundUnresolvedObservation] do
      independently_visible?(fn ->
        match?({:ok, %{id: ^id}}, Ash.get(resource, id, authorize?: false, timeout: 1_000))
      end)
    end

    defp committed_refund_receipt?(_), do: false

    defp commit_webhook(raw, observation) do
      with false <- Ash.DataLayer.in_transaction?(HostedPaymentReceipt),
           {:ok, receipt} <- record(:webhook, raw, nil, observation),
           true <- committed_receipt?(receipt.id) do
        emit(:receipt_checkpoint, :committed)
        :ok
      else
        _ -> {:error, :unavailable}
      end
    end

    # SQL Sandbox can return a row still inside its implicit outer transaction.
    # Require independent visibility before acknowledging even a duplicate.
    defp committed_receipt?(id) do
      independently_visible?(fn ->
        match?(
          {:ok, %HostedPaymentReceipt{}},
          Ash.get(HostedPaymentReceipt, id, authorize?: false, error?: false, timeout: 1_000)
        )
      end)
    end

    defp independently_visible?(read) do
      observer = Task.async(fn -> observe_commit(read) end)

      case Task.yield(observer, 2_000) do
        {:ok, visible?} ->
          visible?

        nil ->
          Task.shutdown(observer, :brutal_kill)
          false
      end
    end

    defp observe_commit(read) do
      if Mix.env() == :test do
        Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn -> Repo.without_query_telemetry(read) end)
      else
        Repo.without_query_telemetry(read)
      end
    rescue
      _ -> false
    end

    @spec verify_due(Ecto.UUID.t()) :: :ok | {:error, :unavailable}
    def verify_due(id), do: Repo.without_query_telemetry(fn -> run_due_verify(id) end)

    if Mix.env() == :test do
      @doc false
      def verify_provider_list_due(id, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        Repo.without_query_telemetry(fn ->
          with false <- Ash.DataLayer.in_transaction?(HostedDispatch),
               {:ok, gate} <- PaystackVerifyGate.acquire() do
            verify_provider_list_reservation(id, listener, gate)
          else
            :paused -> :ok
            _ -> {:error, :unavailable}
          end
        end)
      end

      defp verify_provider_list_reservation(id, listener, gate) do
        with {:ok, {:ok, %HostedDispatch{} = attempt}} <-
               Ash.transact(HostedDispatch, fn -> reserve_provider_list_verify(id) end),
             true <- committed_verify_reservation?(attempt),
             true <- PaystackVerifyGate.ready?(gate) do
          observe_provider_list_verify(attempt, listener, gate)
        else
          _ ->
            PaystackVerifyGate.complete(gate, 0)
            {:error, :unavailable}
        end
      end

      defp observe_provider_list_verify(attempt, listener, gate) do
        started_at = System.monotonic_time()

        response =
          attempt.reference
          |> PaystackCheckout.build_verify(listener)
          |> Req.Request.run_request()
          |> elem(1)

        {raw, observation, delay} = observe_paystack_response(response)
        finished = PaystackVerifyGate.complete(gate, delay)
        emit_verify_read(started_at, delay, observation)

        with :ok <- finished,
             {:ok, receipt} <-
               record(:verify, raw, attempt.reference, observation, :voelgoedwinkel),
             :ok <- apply_verify_receipt(receipt.id) do
          retain_verify_reason(attempt, receipt.id, observation)
        end
      end

      defp reserve_provider_list_verify(id) do
        now = DateTime.utc_now()

        with {:ok, %HostedDispatch{} = attempt} <-
               HostedDispatch
               |> Ash.Query.filter(
                 attempt_id == ^id and integration == :voelgoedwinkel and
                   environment == :test and not is_nil(claim_id) and verify_after <= ^now
               )
               |> Ash.Query.lock(:for_update)
               |> Ash.read_one(authorize?: false) do
          round = next_round(attempt)
          delay = min(30 * Integer.pow(2, round - 1), 900)

          Ash.update(attempt, %{verify_round: round, verify_after: DateTime.add(now, delay)},
            action: :defer_verify,
            authorize?: false
          )
        end
      end
    end

    if Mix.env() == :dev do
      @doc false
      def verify_excess(binding_id, operation_id) do
        case NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          {:ok, settings} ->
            verify_excess_once(binding_id, operation_id, &send_dev_excess_verify(&1, settings))

          _ ->
            {:error, :unavailable}
        end
      end

      defp send_dev_excess_verify(reference, settings) do
        with {:ok, ^settings} <-
               NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          send_excess_verify(reference, "https://api.paystack.co", settings.restricted_key,
            transport_opts: [verify: :verify_peer]
          )
        end
      end
    else
      @doc false
      def verify_excess(binding_id, operation_id, %{port: port, certificate: cert} = listener)
          when port in 1..65_535 and is_binary(cert) do
        {origin, options} = PaystackCheckout.loopback_connection(listener)

        verify_excess_once(binding_id, operation_id, fn reference ->
          send_excess_verify(reference, origin, "rk_test_fixture_well218", options)
        end)
      end
    end

    defp verify_excess_once(binding_id, operation_id, send) do
      with {:ok, ^binding_id} <- Ecto.UUID.cast(binding_id),
           {:ok, ^operation_id} <- Ecto.UUID.cast(operation_id),
           true <- excess_verify_approved?(binding_id, operation_id),
           false <- Ash.DataLayer.in_transaction?(Purchase) do
        Repo.without_query_telemetry(fn ->
          acquire_excess_gate(binding_id, operation_id, send)
        end)
      else
        _ -> {:error, :unavailable}
      end
    end

    defp acquire_excess_gate(binding_id, operation_id, send) do
      case PaystackVerifyGate.acquire() do
        {:ok, gate} -> observe_excess_claim(binding_id, operation_id, gate, send)
        _ -> {:error, :unavailable}
      end
    end

    defp observe_excess_claim(binding_id, operation_id, gate, send) do
      with {:ok, {:ok, reference}} <-
             Ash.transact(Purchase, fn ->
               PaystackExcess.reserve_verify(binding_id, operation_id)
             end),
           true <- excess_claim_visible?(binding_id, operation_id),
           {:ok, {:ok, ^reference}} <-
             Ash.transact(Purchase, fn -> PaystackExcess.verify_reference_locked(binding_id) end),
           true <- excess_verify_approved?(binding_id, operation_id),
           true <- PaystackVerifyGate.ready?(gate) do
        {raw, observation, delay} = reference |> send.() |> observe_paystack_response()

        with :ok <- PaystackVerifyGate.complete(gate, delay),
             {:ok, receipt} <- record_excess(raw, reference, observation, operation_id) do
          Commerce.apply_paystack_excess_evidence(receipt.id)
        else
          _ -> {:error, :unavailable}
        end
      else
        _ ->
          PaystackVerifyGate.complete(gate, 0)
          {:error, :unavailable}
      end
    end

    defp excess_verify_approved?(binding_id, operation_id) do
      System.get_env(@excess_verify_scope) == binding_id <> ":" <> operation_id and
        NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?()
    end

    defp excess_claim_visible?(binding_id, operation_id) do
      independently_visible?(fn ->
        match?(
          {:ok, %PaystackExcessVerifyClaim{binding_id: ^binding_id}},
          Ash.get(PaystackExcessVerifyClaim, operation_id, authorize?: false, timeout: 1_000)
        )
      end)
    end

    defp send_excess_verify(reference, origin, key, connection_options) do
      if Regex.match?(~r/\Aexcess-[0-9a-f]{32}\z/, reference) do
        {transport, collect} = PaystackCheckout.transport_options(connection_options, 3_000)

        Req.Request.new(
          method: :get,
          url: origin <> "/transaction/verify/" <> reference,
          headers: [{"authorization", "Bearer " <> key}],
          options: transport
        )
        |> Req.Steps.attach()
        |> Map.replace!(:into, collect)
        |> PaystackCampaignTransport.attach(:secondary_verify)
        |> Req.Request.run_request()
        |> elem(1)
      end
    rescue
      _ -> nil
    end

    defp run_due_verify(id) do
      with true <- verify_enabled?(id),
           false <- Ash.DataLayer.in_transaction?(HostedDispatch) do
        admit_verify(id)
      else
        _ -> {:error, :unavailable}
      end
    end

    if Mix.env() == :test do
      defp verify_enabled?(_), do: true
      defp admit_verify(id), do: reserve_and_verify(id, nil)
      defp finish_read(attempt, _gate, delay), do: respect_retry_after(attempt, delay)
    else
      defp verify_enabled?(id) do
        match?({:ok, _}, Ecto.UUID.cast(id)) and
          match?({:ok, _}, NewYou.Commerce.PaystackTestIntegration.reconciliation_settings())
      end

      defp admit_verify(id) do
        case PaystackVerifyGate.acquire() do
          {:ok, gate} -> reserve_and_verify(id, gate)
          :paused -> :ok
          {:error, _} -> {:error, :unavailable}
        end
      end

      defp finish_read(attempt, gate, delay) do
        with :ok <- PaystackVerifyGate.complete(gate, delay), do: {:ok, attempt}
      end
    end

    defp reserve_and_verify(id, gate) do
      case Ash.transact(HostedDispatch, fn -> reserve_verify(id) end) do
        {:ok, %HostedDispatch{} = attempt} ->
          if Mix.env() == :test, do: emit(:verify_checkpoint, :reservation_released)
          verify_committed_reservation(attempt, gate)

        {:ok, :not_due} ->
          with {:ok, nil} <- finish_read(nil, gate, 0), do: :ok

        {:error, _} ->
          finish_read(nil, gate, 0)
          {:error, :unavailable}
      end
    end

    # An Ash transaction can release a savepoint in the implicit Sandbox transaction.
    # Confirm the exact reservation from a separate connection before sending HTTP.
    defp verify_committed_reservation(attempt, gate) do
      if committed_verify_reservation?(attempt) do
        verify(attempt, gate)
      else
        finish_read(attempt, gate, 0)
        {:error, :unavailable}
      end
    end

    defp committed_verify_reservation?(%HostedDispatch{
           attempt_id: id,
           verify_after: due,
           verify_round: round
         }) do
      DateTime.after?(due, DateTime.utc_now()) and
        independently_visible?(fn ->
          match?(
            {:ok, %HostedDispatch{verify_after: ^due, verify_round: ^round}},
            Ash.get(HostedDispatch, id, authorize?: false, error?: false, timeout: 1_000)
          )
        end) and DateTime.after?(due, DateTime.utc_now())
    end

    defp reserve_verify(id) do
      now = DateTime.utc_now()

      eligible =
        if Mix.env() == :test do
          Ash.Query.filter(
            HostedDispatch,
            integration == :local_fixture and not is_nil(fixture_certificate)
          )
        else
          Ash.Query.filter(
            HostedDispatch,
            integration == :voelgoedwinkel and not is_nil(claim_id)
          )
        end

      if Mix.env() == :test, do: emit(:verify_checkpoint, :reservation_wait)

      case eligible
           |> due_for_verify(now)
           |> Ash.Query.filter(attempt_id == ^id)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false) do
        {:ok, %HostedDispatch{} = attempt} ->
          if Mix.env() == :test, do: emit(:verify_checkpoint, :reservation_acquired)
          reserve_unsettled_verify(attempt)

        {:ok, nil} ->
          :not_due

        error ->
          error
      end
    end

    if Mix.env() == :dev do
      defp due_for_verify(query, now) do
        Ash.Query.filter(
          query,
          verify_after <= ^now or (is_nil(verify_after) and verify_round == 0)
        )
      end

      # Older claims could be committed while reconciliation was disabled.
      # A nil schedule at round zero can also mean an early webhook closed it.
      defp reserve_unsettled_verify(%HostedDispatch{verify_after: nil, attempt_id: id} = attempt) do
        case NewYou.Commerce.VerifiedPayment
             |> Ash.Query.filter(purchase.attempt_id == ^id and collection_kind == :primary)
             |> Ash.exists(authorize?: false) do
          {:ok, false} -> defer_verify(attempt, DateTime.utc_now())
          {:ok, true} -> :not_due
          error -> error
        end
      end
    else
      defp due_for_verify(query, now), do: Ash.Query.filter(query, verify_after <= ^now)
    end

    defp reserve_unsettled_verify(attempt), do: defer_verify(attempt, DateTime.utc_now())

    defp defer_verify(attempt, now) do
      round = next_round(attempt)
      delay = min(30 * Integer.pow(2, round - 1), 900)

      case Ash.update(attempt, %{verify_round: round, verify_after: DateTime.add(now, delay)},
             action: if(Mix.env() == :test, do: :reserve_fixture_verify, else: :defer_verify),
             authorize?: false
           ) do
        {:ok, reserved} -> reserved
        error -> error
      end
    end

    # The last round reserves the existing 900-second cooldown before the
    # next burst. Keeping that due time on the attempt survives process loss.
    defp next_round(%{integration: :voelgoedwinkel, verify_round: 6}), do: 1
    defp next_round(%{verify_round: round}), do: min(round + 1, 6)

    defp verify(attempt, gate) do
      started_at = System.monotonic_time()
      {raw, observation, retry_after} = observe(attempt, gate)

      # Publish a 429 fence before emitting events or processing evidence.
      # If persistence fails, the shared lease remains unavailable until it expires.
      finished = finish_read(attempt, gate, retry_after)

      emit_verify_read(started_at, retry_after, observation)

      with {:ok, reservation} <- finished,
           {:ok, receipt} <- record(:verify, raw, attempt.reference, observation),
           :ok <- apply_verify_receipt(receipt.id) do
        retain_verify_reason(reservation, receipt.id, observation)
      else
        _ -> {:error, :unavailable}
      end
    end

    defp emit_verify_read(started_at, retry_after, observation) do
      :telemetry.execute(
        [:new_you, :commerce, evidence_event(), :verify],
        %{duration: System.monotonic_time() - started_at, retry_after: retry_after},
        %{outcome: observation.outcome}
      )
    end

    defp apply_verify_receipt(id) do
      emit(:verify_checkpoint, :evidence_committed)
      Commerce.apply_hosted_payment_evidence(id)
    end

    # The receipt is immutable and can be reused. The reason belongs to the
    # current reservation, even when it observes an already classified receipt.
    if Mix.env() == :test do
      defp retain_verify_reason(attempt, receipt_id, observation),
        do: read_and_retain(attempt, receipt_id, observation)
    else
      defp retain_verify_reason(attempt, receipt_id, %{outcome: outcome} = observation)
           when outcome in [:failed, :abandoned],
           do: read_and_retain(attempt, receipt_id, observation)

      defp retain_verify_reason(_, _, _), do: :ok
    end

    defp read_and_retain(attempt, receipt_id, observation) do
      case Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false) do
        {:ok, receipt} -> retain_observation(attempt, receipt, observation)
        _ -> {:error, :unavailable}
      end
    end

    if Mix.env() == :test do
      defp retain_observation(attempt, receipt, observation) do
        reason =
          case receipt do
            %{state: :unresolved, classification: reason}
            when reason in [:timeout, :rate_limited, :unavailable, :api_error] ->
              :verification_unavailable

            _ ->
              qualified_verify_reason(receipt, observation) || :awaiting_payment_evidence
          end

        update_verify_reason(attempt, reason)
      end
    else
      defp retain_observation(attempt, receipt, observation),
        do: update_verify_reason(attempt, qualified_verify_reason(receipt, observation))

      defp update_verify_reason(_, nil), do: :ok
    end

    defp update_verify_reason(attempt, reason) do
      case Ash.update(
             attempt,
             %{reservation_due: attempt.verify_after, latest_verify_reason: reason},
             action: :retain_verify_reason,
             authorize?: false
           ) do
        {:ok, _} -> :ok
        {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> :ok
        _ -> {:error, :unavailable}
      end
    end

    @doc false
    @spec qualified_verify_reason(map(), map()) ::
            :payment_failed | :insufficient_funds | :checkout_abandoned | nil
    def qualified_verify_reason(
          %{state: :unresolved, classification: :failed},
          %{outcome: :failed} = obs
        ) do
      failure_reason(Map.get(obs, :diagnostic))
    end

    def qualified_verify_reason(%{state: :unresolved, classification: :insufficient_funds}, _),
      do: :insufficient_funds

    def qualified_verify_reason(%{state: :unresolved, classification: :abandoned}, %{
          outcome: :abandoned
        }),
        do: :checkout_abandoned

    def qualified_verify_reason(_, _), do: nil

    defp failure_reason(diagnostic) do
      case diagnostic do
        %{"processor_class" => "insufficient_funds", "gateway" => gateway}
        when gateway in ["absent", "insufficient_funds"] ->
          :insufficient_funds

        %{"processor_class" => "absent", "gateway" => "insufficient_funds"} ->
          :insufficient_funds

        _ ->
          :payment_failed
      end
    end

    if Mix.env() == :test do
      defp respect_retry_after(attempt, 0), do: {:ok, attempt}

      defp respect_retry_after(attempt, delay) do
        until = DateTime.add(DateTime.utc_now(), delay)

        case Ash.update(attempt, %{retry_after: until, reservation_due: attempt.verify_after},
               action: :respect_retry_after,
               authorize?: false
             ) do
          {:ok, updated} ->
            {:ok, updated}

          {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} ->
            {:ok, attempt}

          _ ->
            {:error, :unavailable}
        end
      end
    end

    defp observe_paystack_response(%Req.Response{status: status, body: body} = response) do
      envelope = PaystackResponse.decode_envelope(body)
      diagnostic = PaystackResponse.http(status, envelope)
      {observation, delay} = classify_verify(status, envelope, response)
      diagnostic = Map.merge(diagnostic, Map.get(observation, :diagnostic, %{}))

      {evidence_bytes(status, body, diagnostic), Map.put(observation, :diagnostic, diagnostic),
       delay}
    end

    defp observe_paystack_response(error) do
      diagnostic = PaystackResponse.transport(error)
      outcome = if diagnostic["transport"] == "timeout", do: :timeout, else: :unavailable
      {:erlang.term_to_binary(diagnostic), %{outcome: outcome, diagnostic: diagnostic}, 0}
    end

    defp classify_verify(200, %{"status" => true, "data" => data}, _),
      do: {PaystackPaymentObservation.normalize(data), 0}

    defp classify_verify(200, %{"status" => false}, _), do: {%{outcome: :api_error}, 0}
    defp classify_verify(200, _, _), do: {%{outcome: :unknown}, 0}
    defp classify_verify(404, _, _), do: {%{outcome: :not_found}, 0}

    defp classify_verify(429, _, response),
      do:
        {%{outcome: :rate_limited},
         PaystackPaymentObservation.verify_retry_delay(response, DateTime.utc_now())}

    defp classify_verify(_, _, _), do: {%{outcome: :unavailable}, 0}

    defp evidence_bytes(200, body, _) when is_binary(body), do: body
    defp evidence_bytes(_, body, diagnostic), do: :erlang.term_to_binary({diagnostic, body})

    if Mix.env() == :dev do
      defp observe(attempt, gate) do
        response = verify_request(attempt, gate)
        observe_paystack_response(response)
      rescue
        _ -> observe_paystack_response(nil)
      end
    else
      defp observe(attempt, gate) do
        response = verify_request(attempt, gate)

        case response do
          %Req.Response{status: 200, body: body} when is_binary(body) ->
            observation =
              case Jason.decode(body) do
                {:ok, %{"status" => true, "data" => data}} -> normalize_fixture_verify(data)
                _ -> %{outcome: :unknown}
              end

            {body, observation, 0}

          %Req.Response{status: 429} = response ->
            {"rate_limited", %{outcome: :rate_limited}, retry_delay(response)}

          %Req.Response{status: 404} ->
            {"not_found", %{outcome: :not_found}, 0}

          %{reason: reason} when reason in [:timeout, :request_timeout] ->
            {"timeout", %{outcome: :timeout}, 0}

          _ ->
            {"unavailable", %{outcome: :unavailable}, 0}
        end
      rescue
        _ -> {"unavailable", %{outcome: :unavailable}, 0}
      end
    end

    if Mix.env() == :test do
      defp verify_request(attempt, _gate) do
        attempt.reference
        |> PaystackCheckout.build_verify(%{
          port: attempt.fixture_port,
          certificate: attempt.fixture_certificate
        })
        |> Req.Request.run_request()
        |> elem(1)
      end
    else
      defp verify_request(attempt, gate) do
        with {:ok, %{listener: :paystack} = settings} <-
               NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          PaystackCheckout.verify_paystack_test(attempt.reference, settings, gate)
        end
      end
    end

    if Mix.env() == :test do
      defp retry_delay(response) do
        with [header] <- Req.Response.get_header(response, "retry-after"),
             true <- byte_size(header) <= 10,
             {seconds, ""} <- Integer.parse(header) do
          max(60, min(seconds, 900))
        else
          _ -> 60
        end
      end
    end

    if Mix.env() == :test do
      defp normalize_fixture_verify(%{"status" => "failed"} = data) do
        base = Map.drop(data, ["response_code", "gateway_response_code"])

        case normalize(base) do
          %{outcome: :failed} = observation ->
            case failure_reason(NewYou.Commerce.PaystackResponse.transaction(data)) do
              :insufficient_funds -> %{observation | outcome: :insufficient_funds}
              :payment_failed -> observation
            end

          observation ->
            observation
        end
      end

      defp normalize_fixture_verify(data), do: normalize(data)

      @doc false
      def normalize_discovery(data), do: normalize(data)

      defp normalize(
             %{
               "reference" => reference,
               "id" => id,
               "amount" => amount,
               "currency" => currency,
               "status" => status,
               "provider" => provider,
               "integration" => integration,
               "environment" => environment
             } = data
           )
           when map_size(data) == 8 and is_binary(reference) and byte_size(reference) == 32 and
                  is_integer(amount) and amount in 1..@max_amount_minor and is_binary(currency) and
                  byte_size(currency) == 3 do
        with true <- reference =~ ~r/\A[0-9a-f]{32}\z/,
             true <- currency =~ ~r/\A[A-Z]{3}\z/,
             {:ok, transaction_id} <- lossless_id(id) do
          %{
            reference: reference,
            transaction_id: transaction_id,
            amount_minor: amount,
            currency: currency,
            outcome: outcome(provider, integration, environment, status)
          }
        else
          _ -> %{outcome: :unknown}
        end
      end

      defp normalize(_), do: %{outcome: :unknown}

      defp outcome("paystack", "local_fixture", "test", status) do
        case status do
          "success" -> :succeeded
          "pending" -> :pending
          "failed" -> :failed
          "abandoned" -> :abandoned
          _ -> :unknown
        end
      end

      defp outcome(_, _, _, _), do: :scope_mismatch
    end

    @doc false
    defdelegate lossless_id(id), to: PaystackPaymentObservation

    defp record(source, raw, requested_reference, observation) do
      integration = if Mix.env() == :dev, do: :voelgoedwinkel, else: :local_fixture
      record(source, raw, requested_reference, observation, integration)
    end

    defp record(source, raw, requested_reference, observation, integration) do
      attrs =
        Map.merge(observation, %{
          source: source,
          integration: integration,
          digest: :crypto.hash(:sha256, raw),
          requested_reference: requested_reference
        })

      Ash.create(HostedPaymentReceipt, attrs, action: :receive_evidence, authorize?: false)
    end

    defp record_excess(raw, reference, observation, operation_id) do
      Ash.create(
        HostedPaymentReceipt,
        Map.merge(observation, %{
          digest: :crypto.hash(:sha256, raw),
          requested_reference: reference,
          excess_verify_operation_id: operation_id
        }),
        action: :receive_excess_verify,
        authorize?: false
      )
    end

    defp evidence_event,
      do: if(Mix.env() == :dev, do: :paystack_test_payment, else: :fixture_payment)

    defp emit(event, outcome) do
      :telemetry.execute([:new_you, :commerce, evidence_event(), event], %{count: 1}, %{
        outcome: outcome
      })
    end
  else
    @doc false
    def verify_due(_), do: {:error, :provider_disabled}
  end
end
