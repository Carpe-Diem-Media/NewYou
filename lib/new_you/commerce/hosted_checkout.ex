defmodule NewYou.Commerce.HostedCheckout do
  @moduledoc """
  Commerce's non-production checkout boundary. It binds the accepted purchase
  and commits one dispatch claim before Hosted Redirect Initialize. Genuine
  Paystack TEST checkout is restricted to standalone Plan.
  A committed claim never expires into permission to send again.
  Initialize requests are built and executed privately after the committed-claim check.
  """

  @derive {Inspect, only: [:status]}
  defstruct [:attempt_id, :reference, :status, :authorization_url]

  @type t :: %__MODULE__{
          attempt_id: Ecto.UUID.t(),
          reference: String.t(),
          status: :prepared | :ambiguous | :retained,
          authorization_url: String.t() | nil
        }
  @type scope :: %{
          provider: :paystack,
          integration: :local_fixture | :voelgoedwinkel,
          environment: :test,
          channel: :card
        }
  @type result :: {:ok, t()} | {:error, :checkout_unavailable | :provider_disabled}
  @type listener :: %{port: :inet.port_number(), certificate: binary()}

  @spec prepare(map(), NewYou.Commerce.OfferAdmission.snapshot(), scope()) :: result()
  @spec initialize(map(), NewYou.Commerce.OfferAdmission.snapshot(), scope()) :: result()
  @spec initialize(
          map(),
          NewYou.Commerce.OfferAdmission.snapshot(),
          scope(),
          pos_integer() | listener()
        ) ::
          result()
  @spec recover(map(), NewYou.Commerce.OfferAdmission.snapshot(), scope()) :: result()

  if Mix.env() in [:dev, :test] do
    alias NewYou.Commerce.{
      AssessmentAdmissions,
      HostedDispatch,
      OfferAdmission,
      PaystackCampaignTransport,
      PaystackCheckout,
      PaystackExcess,
      PaystackExcessBinding,
      PaystackTestIntegration,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.{Identity, Repo}

    require Ash.Query

    @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
    @provider_scope %{@scope | integration: :voelgoedwinkel}
    @checkout_scopes if(Mix.env() == :test,
                       do: [@scope, @provider_scope],
                       else: [@provider_scope]
                     )

    @doc """
    Persist the reference for this exact accepted snapshot as its current payer.
    Replay returns the same binding without a provider URL. This operation performs no HTTP.
    """
    def prepare(credentials, snapshot, scope) when scope in @checkout_scopes do
      with {:ok, settings} <- checkout_settings(scope, snapshot) do
        with_source(credentials, snapshot, scope, settings, fn
          nil, digest ->
            bind(snapshot.attempt_id, digest, scope, settings)

          attempt, _ ->
            outcome(attempt, settings)
        end)
        |> release_checkout(:primary)
      end
    end

    def prepare(_, _, _), do: {:error, :checkout_unavailable}

    defp bind(attempt_id, digest, scope, settings) do
      attrs =
        Map.merge(scope, %{
          attempt_id: attempt_id,
          reference: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
          source_digest: digest
        })

      with {:ok, attempt} <- Ash.create(HostedDispatch, attrs, action: :bind, authorize?: false),
           do: outcome(attempt, settings)
    end

    @doc """
    Initialize the configured South African TEST integration for the current payer's exact
    prepared purchase. Only the winning dispatch can release the retained provider
    URL after a fresh authority check. Replay returns status without another request.
    """
    def initialize(credentials, snapshot, scope) when scope == @provider_scope do
      with {:ok, settings} <- checkout_settings(scope, snapshot),
           true <- PaystackTestIntegration.transport_observers_safe?() do
        schedule =
          if settings.listener == :paystack,
            do: %{verify_after: DateTime.add(DateTime.utc_now(), 30)},
            else: %{}

        dispatch(credentials, snapshot, scope, schedule, settings, fn attempt ->
          send_to_provider(attempt, snapshot.terms, settings)
        end)
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    def initialize(_, _, _), do: {:error, :checkout_unavailable}

    @doc """
    Initialize the exact approved secondary TEST collection once. The accepted
    purchase supplies the terms. Only the winner may release the retained URL
    under current approval. Ambiguous results also require current authority.
    Replay returns the original status without sending.
    """
    @spec initialize_excess(Ecto.UUID.t(), Ecto.UUID.t()) :: result()
    def initialize_excess(binding_id, operation_id) do
      with {:ok, ^binding_id} <- Ecto.UUID.cast(binding_id),
           {:ok, ^operation_id} <- Ecto.UUID.cast(operation_id),
           {:ok, settings} <-
             PaystackTestIntegration.excess_initialize_settings(binding_id, operation_id),
           true <- PaystackTestIntegration.transport_observers_safe?(),
           false <- Ash.DataLayer.in_transaction?(Purchase) do
        Repo.without_query_telemetry(fn ->
          dispatch_excess(binding_id, operation_id, settings)
        end)
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp dispatch_excess(id, operation, settings) do
      case Ash.transact(Purchase, fn -> claim_excess(id, operation, settings) end) do
        {:ok, {:dispatch, binding, payload}} ->
          checkpoint(:claim_committed)
          initialize_claimed_excess(binding, payload, operation, settings)

        {:ok, {:replay, binding}} ->
          {:ok, excess_outcome(binding, settings)}

        _ ->
          {:error, :checkout_unavailable}
      end
    end

    defp claim_excess(id, operation, settings) do
      with {:ok, binding, purchase} <- PaystackExcess.initialize_source_locked(id),
           {:ok, ^settings} <- PaystackTestIntegration.excess_initialize_settings(id, operation) do
        {digest, payload} = excess_request(binding, purchase, settings)
        claim_excess_binding(binding, operation, digest, payload)
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp excess_request(binding, purchase, settings) do
      terms = Map.take(purchase, [:amount_minor, :currency])

      payload =
        terms
        |> initialize_payload(binding.reference, settings.email)
        |> Map.update!(:amount, &Integer.to_string/1)

      digest =
        HostedDispatch.source_digest({
          :paystack_secondary_initialize_v1,
          @provider_scope,
          purchase.id,
          binding.primary_payment_id,
          payload
        })

      {digest, payload}
    end

    defp claim_excess_binding(
           %{initialize_operation_id: operation, initialize_digest: digest} = binding,
           operation,
           digest,
           _payload
         ),
         do: {:replay, binding}

    defp claim_excess_binding(
           %{initialize_operation_id: nil} = binding,
           operation,
           digest,
           payload
         ) do
      with {:ok, false} <- PaystackExcess.secondary_observed?(binding.reference),
           {:ok, claimed} <-
             Ash.update(binding, %{initialize_operation_id: operation, initialize_digest: digest},
               action: :claim_initialize,
               authorize?: false
             ) do
        {:dispatch, claimed, payload}
      end
    end

    defp claim_excess_binding(_, _, _, _), do: {:error, :checkout_unavailable}

    defp initialize_claimed_excess(binding, payload, operation, settings) do
      id = binding.id
      digest = binding.initialize_digest

      with true <-
             observe_independent_commit(fn -> excess_commit_visible?(id, operation, digest) end),
           {:ok, {:ok, false}} <-
             Ash.transact(Purchase, fn -> excess_still_dispatchable?(binding) end),
           {:ok, ^settings} <- PaystackTestIntegration.excess_initialize_settings(id, operation),
           true <- PaystackTestIntegration.transport_observers_safe?() do
        request =
          payload
          |> provider_initialize_request(settings)
          |> PaystackCampaignTransport.attach(:secondary_initialize)

        with {:ok, url} <- initialize_request(request, binding.reference, :voelgoedwinkel, nil),
             encrypted <- PaystackTestIntegration.seal(binding, url, settings.capability_key),
             {:ok, retained} <-
               Ash.update(
                 binding,
                 %{operation_id: operation, digest: digest, initialize_capability: encrypted},
                 action: :retain_initialize,
                 authorize?: false
               ) do
          finish_excess(retained, settings, :winner)
        else
          _ -> finish_excess(binding, settings, :status)
        end
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp excess_still_dispatchable?(expected) do
      with {:ok, current, _} <- PaystackExcess.initialize_source_locked(expected.id),
           true <- current.initialize_operation_id == expected.initialize_operation_id,
           true <- current.initialize_digest == expected.initialize_digest,
           true <- is_nil(current.initialize_capability) do
        PaystackExcess.secondary_observed?(current.reference)
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp excess_commit_visible?(id, operation, digest) do
      read_committed(fn ->
        Repo.without_query_telemetry(fn ->
          match?(
            {:ok,
             %PaystackExcessBinding{
               initialize_operation_id: ^operation,
               initialize_digest: ^digest
             }},
            Ash.get(PaystackExcessBinding, id, authorize?: false, error?: false, timeout: 1_000)
          )
        end)
      end)
    rescue
      _ -> false
    end

    defp finish_excess(expected, settings, mode) do
      operation = expected.initialize_operation_id
      digest = expected.initialize_digest

      Ash.transact(Purchase, fn ->
        with {:ok, current, purchase} <- PaystackExcess.initialize_source_locked(expected.id),
             ^operation <- current.initialize_operation_id,
             ^digest <- current.initialize_digest,
             {^digest, _} <- excess_request(current, purchase, settings),
             true <- eligible_excess_result?(mode, current, expected),
             {:ok, ^settings} <-
               PaystackTestIntegration.excess_initialize_settings(current.id, operation) do
          excess_outcome(current, settings, mode)
        else
          _ -> {:error, :checkout_unavailable}
        end
      end)
      |> case do
        {:ok, %__MODULE__{}} = result -> release_checkout(result, :secondary)
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp eligible_excess_result?(:status, _, _), do: true

    defp eligible_excess_result?(:winner, current, retained) do
      current.initialize_capability == retained.initialize_capability and
        PaystackExcess.secondary_observed?(current.reference) == {:ok, false}
    end

    defp excess_outcome(binding, settings, mode \\ :status) do
      {status, url} =
        case PaystackTestIntegration.unseal(binding, settings.capability_key) do
          {:ok, url} -> {:retained, url}
          :error -> {:ambiguous, nil}
        end

      %__MODULE__{
        attempt_id: binding.initialize_operation_id,
        reference: binding.reference,
        status: status,
        authorization_url: if(mode == :winner, do: url)
      }
    end

    if Mix.env() == :test do
      @doc """
      Admit one dispatch for the prepared snapshot and local fixture listener.
      Requires a current payer and a top-level transaction boundary. Once claimed,
      further submissions return the stored outcome without another request.
      A port with a pinned listener certificate schedules Verify. The original
      integer port form supports the existing initialize-only fixture.
      """
      def initialize(credentials, snapshot, scope, listener) when scope == @scope do
        case listener_schedule(listener) do
          {:ok, fields} ->
            dispatch(credentials, snapshot, scope, fields, nil, fn attempt ->
              send_fixture(attempt, snapshot.terms, listener)
            end)

          _ ->
            {:error, :checkout_unavailable}
        end
      end

      def initialize(_, _, _, _), do: {:error, :checkout_unavailable}
    else
      def initialize(_, _, _, _), do: {:error, :provider_disabled}
    end

    defp dispatch(credentials, snapshot, scope, fields, settings, send_once) do
      # Ash.transact can join the caller's transaction. In that case this
      # function could otherwise get an acknowledgement before a real COMMIT.
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, {:dispatch, attempt}} <-
             with_source(credentials, snapshot, scope, settings, fn attempt, _ ->
               claim(attempt, fields, settings)
             end),
           true <- committed_claim?(attempt),
           :ok <- checkpoint(:claim_committed),
           {:ok, ^settings} <- checkout_settings(scope, snapshot) do
        send_once.(attempt)
        release_primary(attempt, credentials, snapshot, scope, settings)
      else
        {:ok, %__MODULE__{}} = replay -> release_checkout(replay, :primary)
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp release_primary(attempt, credentials, snapshot, scope, settings) do
      claim_id = attempt.claim_id
      reference = attempt.reference

      with_source(credentials, snapshot, scope, settings, fn
        %HostedDispatch{claim_id: ^claim_id, reference: ^reference} = current, _ ->
          outcome(current, settings, :winner)

        _, _ ->
          {:error, :checkout_unavailable}
      end)
      |> release_checkout(:primary)
    end

    if Mix.env() == :test do
      defp listener_schedule(%{port: port, certificate: certificate})
           when port in 1..65_535 and is_binary(certificate) and byte_size(certificate) in 1..8192 do
        {:ok,
         %{
           fixture_port: port,
           fixture_certificate: certificate,
           verify_after: DateTime.utc_now()
         }}
      end

      defp listener_schedule(port) when port in 1..65_535, do: {:ok, %{}}
      defp listener_schedule(_), do: {:error, :invalid_listener}
    end

    @doc """
    Recover the original reference and any retained fixture capability as the
    currently authorized payer. An inconclusive claim stays ambiguous.
    """
    def recover(credentials, snapshot, scope) when scope in @checkout_scopes do
      with {:ok, settings} <- checkout_settings(scope, snapshot) do
        with_source(credentials, snapshot, scope, settings, fn
          nil, _ -> {:error, :checkout_unavailable}
          attempt, _ -> outcome(attempt, settings)
        end)
        |> release_checkout(:primary)
      end
    end

    def recover(_, _, _), do: {:error, :checkout_unavailable}

    defp release_checkout({:ok, %{authorization_url: url} = checkout} = result, source)
         when is_binary(url) do
      case PaystackCampaignTransport.reserve_hosted_completion(source) do
        :ok -> result
        _ -> {:ok, %{checkout | authorization_url: nil}}
      end
    end

    defp release_checkout(result, _source), do: result

    if Mix.env() == :test do
      defp checkout_settings(@scope, _), do: {:ok, nil}
    end

    defp checkout_settings(@provider_scope, %{attempt_id: id}),
      do: PaystackTestIntegration.settings(id)

    defp checkout_settings(_, _), do: {:error, :checkout_unavailable}

    defp with_source(credentials, %{purchase_id: id} = snapshot, scope, settings, operation) do
      # Approval can change while the purchase lock is contended.
      authorized = fn attempt, digest ->
        case checkout_settings(scope, snapshot) do
          {:ok, ^settings} -> operation.(attempt, digest)
          _ -> {:error, :checkout_unavailable}
        end
      end

      with {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, result} <- transact_source(credentials, id, snapshot, scope, authorized) do
        {:ok, result}
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    defp with_source(_, _, _, _, _), do: {:error, :checkout_unavailable}

    if Mix.env() == :test do
      defp lock_checkpoint(stage), do: checkpoint(stage)
    else
      defp lock_checkpoint(_stage), do: :ok
    end

    defp transact_source(credentials, id, snapshot, scope, operation) do
      Repo.without_query_telemetry(fn ->
        Ash.transact(Purchase, fn ->
          lock_checkpoint(:purchase_wait)
          locked_source(credentials, id, snapshot, scope, operation)
        end)
        |> tap(fn _ -> lock_checkpoint(:purchase_released) end)
      end)
    end

    defp locked_source(credentials, id, snapshot, scope, operation) do
      with {:ok, %Purchase{payer_id: payer_id, attempt_id: attempt_id} = purchase} <-
             Purchase
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           :ok <- lock_checkpoint(:purchase_acquired),
           {:ok, %{account_id: ^payer_id}} <- Identity.authorize_canonical_session(credentials),
           :ok <- OfferAdmission.current_parties_privacy(purchase),
           %{terms: %{product: product}} = accepted <- OfferAdmission.bound_snapshot(purchase),
           true <- product_allowed?(scope, product),
           :ok <- AssessmentAdmissions.check_payable(purchase, product),
           true <- development_source_allowed?(purchase, accepted),
           true <- snapshot === accepted,
           {:ok, false} <-
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^id)
             |> Ash.exists(authorize?: false),
           {:ok, attempt} <- Ash.get(HostedDispatch, attempt_id, authorize?: false, error?: false),
           digest <- HostedDispatch.source_digest(accepted),
           true <-
             is_nil(attempt) or
               (attempt.source_digest == digest and Map.take(attempt, Map.keys(scope)) == scope) do
        operation.(attempt, digest)
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    if Mix.env() == :test do
      defp product_allowed?(@scope, product), do: product in [:assessment, :plan, :bundle]
    end

    defp product_allowed?(@provider_scope, :plan), do: true
    defp product_allowed?(_, _), do: false

    if Mix.env() == :dev do
      defp development_source_allowed?(
             %{payer_id: id, recipient_id: id, operation_id: operation},
             %{terms: %{offer_id: offer, amount_minor: 39_900, currency: "ZAR"}}
           ) do
        match?(
          {:ok, %{"payer_id" => ^id, "operation_id" => ^operation, "offer_id" => ^offer}},
          NewYou.LocalConfig.paystack_development_plan()
        )
      end

      defp development_source_allowed?(_, _), do: false
    else
      defp development_source_allowed?(_, _), do: true
    end

    defp claim(nil, _, _), do: {:error, :checkout_unavailable}

    # The purchase lock is shared with existing synthetic payment application.
    # The guarded write consumes this attempt's only dispatch epoch.
    defp claim(%HostedDispatch{claim_id: nil} = attempt, fields, _) do
      with {:ok, claimed} <-
             Ash.update(
               attempt,
               Map.put(fields, :claim_id, Ash.UUID.generate()),
               action: :claim,
               authorize?: false
             ) do
        checkpoint(:claim_written)
        {:dispatch, claimed}
      end
    end

    defp claim(attempt, _, settings), do: outcome(attempt, settings)

    # SQL Sandbox can wrap an explicit transaction in a savepoint without
    # marking the caller in_transaction?. A separate unboxed read of the exact
    # claim is required before the TEST transport is allowed to write.
    defp committed_claim?(%HostedDispatch{
           attempt_id: id,
           claim_id: claim_id,
           reference: reference
         }) do
      observe_independent_commit(fn -> observe_commit(id, claim_id, reference) end)
    end

    defp observe_independent_commit(read) do
      observer = Task.async(read)

      case Task.yield(observer, 2_000) do
        {:ok, visible?} ->
          visible?

        nil ->
          Task.shutdown(observer, :brutal_kill)
          false
      end
    end

    defp observe_commit(id, claim_id, reference) do
      read_committed(fn ->
        Repo.without_query_telemetry(fn ->
          match?(
            {:ok, %HostedDispatch{claim_id: ^claim_id, reference: ^reference}},
            Ash.get(HostedDispatch, id, authorize?: false, error?: false, timeout: 1_000)
          )
        end)
      end)
    rescue
      _ -> false
    end

    if Mix.env() == :test do
      defp read_committed(read), do: Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, read)
    else
      # The DEV Task checks out from the regular pool. It never shares a caller transaction.
      defp read_committed(read), do: read.()
    end

    if Mix.env() == :test do
      defp send_fixture(attempt, terms, port) do
        with {:ok, code} <- initialize_fixture(terms, attempt.reference, port),
             {:ok, _} <-
               Ash.update(
                 attempt,
                 %{expected_claim_id: attempt.claim_id, fixture_code: code},
                 action: :retain,
                 authorize?: false
               ) do
          checkpoint(:capability_committed)
        end
      end
    end

    defp send_to_provider(attempt, terms, settings) do
      with true <- PaystackTestIntegration.transport_observers_safe?(),
           request <-
             terms
             |> provider_initialize_request(attempt.reference, settings)
             |> PaystackCampaignTransport.attach(:primary_initialize),
           {:ok, url} <-
             initialize_request(request, attempt.reference, attempt.integration, attempt),
           encrypted <- PaystackTestIntegration.seal(attempt, url, settings.capability_key),
           :ok <- checkpoint(:provider_capability_encrypted),
           {:ok, _} <-
             Repo.without_query_telemetry(fn ->
               Ash.update(
                 attempt,
                 %{expected_claim_id: attempt.claim_id, provider_capability: encrypted},
                 action: :retain_provider_capability,
                 authorize?: false
               )
             end) do
        checkpoint(:capability_committed)
      end
    end

    if Mix.env() == :test do
      defp initialize_fixture(terms, reference, port) do
        payload = initialize_payload(terms, reference, "checkout-fixture@example.com")

        request =
          initialize_post(
            PaystackCheckout.loopback_connection(port),
            [{"authorization", "Bearer rk_test_fixture_well218"}],
            [json: payload],
            500
          )

        initialize_request(request, reference, :local_fixture, nil)
      end
    end

    defp provider_initialize_request(terms, reference, settings) do
      payload = initialize_payload(terms, reference, settings.email)
      provider_initialize_request(payload, settings)
    end

    defp provider_initialize_request(payload, settings) do
      settings.listener
      |> provider_connection()
      |> initialize_post([], [], 6_000)
      |> Req.Request.prepend_request_steps(
        paystack_payload: fn request ->
          # Materialize credentials and the payload only after the final observer check.
          unless PaystackTestIntegration.transport_observers_safe?(),
            do: raise("Paystack transport telemetry is unavailable")

          request
          |> Req.Request.put_header("authorization", "Bearer " <> settings.restricted_key)
          |> Req.Request.merge_options(json: payload)
        end
      )
    end

    if Mix.env() == :test do
      defp provider_connection(%{port: _, certificate: _} = listener),
        do: PaystackCheckout.loopback_connection(listener)
    else
      defp provider_connection(:paystack),
        do: {"https://api.paystack.co", [transport_opts: [verify: :verify_peer]]}
    end

    defp initialize_payload(%{amount_minor: amount, currency: "ZAR"}, reference, email)
         when is_integer(amount) and amount > 0 and is_binary(reference) do
      %{amount: amount, currency: "ZAR", reference: reference, email: email, channels: ["card"]}
    end

    defp initialize_post({origin, connect_options}, headers, options, timeout) do
      {transport, collect} = PaystackCheckout.transport_options(connect_options, timeout)

      Req.Request.new(
        method: :post,
        url: origin <> "/transaction/initialize",
        headers: headers,
        options: options ++ transport
      )
      |> Req.Steps.attach()
      |> Map.replace!(:into, collect)
    end

    defp initialize_request(request, reference, integration, attempt) do
      started_at = System.monotonic_time()
      checkpoint(:initialize_attempted)

      response = request_once(request)

      {result, http_status, classification} =
        PaystackCheckout.decode(response, reference, integration)

      case retain_initialize_failure(attempt, result, response, classification) do
        :ok -> :ok
        :error -> emit_initialize_diagnostic_failure()
      end

      :telemetry.execute(
        [:new_you, :commerce, :hosted_checkout, :http],
        %{duration: System.monotonic_time() - started_at},
        %{http_status: http_status, classification: classification}
      )

      result
    end

    defp retain_initialize_failure(%HostedDispatch{} = attempt, :unresolved, response, reason) do
      diagnostic = NewYou.Commerce.PaystackResponse.initialize_failure(response, reason)

      result =
        Repo.without_query_telemetry(fn ->
          Ash.update(
            attempt,
            %{expected_claim_id: attempt.claim_id, initialize_diagnostic: diagnostic},
            action: :retain_initialize_failure,
            authorize?: false
          )
        end)

      case result do
        {:ok, _} -> :ok
        {:error, _} -> :error
      end
    rescue
      _ -> :error
    end

    defp retain_initialize_failure(_, _, _, _), do: :ok

    defp emit_initialize_diagnostic_failure do
      :telemetry.execute(
        [:new_you, :commerce, :hosted_checkout, :initialize_diagnostic],
        %{count: 1},
        %{outcome: :persistence_failed}
      )
    end

    defp request_once(request) do
      {_request, result} = Req.Request.run_request(request)
      result
    rescue
      _ -> :request_unavailable
    end

    defp outcome(attempt, settings, mode \\ :status) do
      {status, url} =
        case attempt do
          %{claim_id: nil} ->
            {:prepared, nil}

          %{integration: :voelgoedwinkel} ->
            case PaystackTestIntegration.unseal(attempt, settings.capability_key) do
              {:ok, url} -> {:retained, if(mode == :winner, do: url)}
              :error -> {:ambiguous, nil}
            end

          _ ->
            fixture_outcome(attempt)
        end

      %__MODULE__{
        attempt_id: attempt.attempt_id,
        reference: attempt.reference,
        status: status,
        authorization_url: url
      }
    end

    if Mix.env() == :test do
      defp fixture_outcome(%{integration: :local_fixture, fixture_code: code})
           when is_binary(code),
           do: {:retained, PaystackCheckout.fixture_url(code)}
    end

    defp fixture_outcome(_), do: {:ambiguous, nil}

    defp checkpoint(stage) do
      :telemetry.execute([:new_you, :commerce, :hosted_checkout, :checkpoint], %{count: 1}, %{
        stage: stage
      })
    end
  else
    @doc "Disabled outside DEV and TEST. Acquires no attempt or reference."
    def prepare(_, _, _), do: {:error, :provider_disabled}
    @doc "Disabled outside DEV and TEST. Performs no HTTP."
    def initialize(_, _, _), do: {:error, :provider_disabled}
    @doc "Disabled outside DEV and TEST. Performs no HTTP."
    def initialize(_, _, _, _), do: {:error, :provider_disabled}
    @doc "Disabled outside DEV and TEST. Performs no HTTP."
    def initialize_excess(_, _), do: {:error, :provider_disabled}
    @doc "Disabled outside DEV and TEST. Returns no fixture capability."
    def recover(_, _, _), do: {:error, :provider_disabled}
  end
end
