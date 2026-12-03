defmodule NewYou.Commerce.PaystackCheckout do
  @moduledoc false

  # Initialize remains private to HostedCheckout. Fixture builders are TEST-only.
  if Mix.env() in [:dev, :test] do
    @response_limit 16_384
    @known_codes ~w(duplicate_reference transaction_not_found invalid_params)

    @doc false
    def refund_request_body(%{
          transaction_id: transaction,
          reference: reference,
          amount_minor: amount,
          currency: "ZAR"
        })
        when is_binary(transaction) and is_binary(reference) and is_integer(amount) and
               amount > 0 and amount <= 9_223_372_036_854_775_807 do
      if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, transaction) and
           Regex.match?(~r/\A[0-9a-f]{32}\z/, reference) do
        Jason.encode(
          Jason.OrderedObject.new(
            transaction: transaction,
            reference: reference,
            amount: amount,
            currency: "ZAR"
          )
        )
      else
        {:error, :invalid_refund_request}
      end
    end

    def refund_request_body(_), do: {:error, :invalid_refund_request}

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
        {options, collect} = transport_options(connect_options, 3_000)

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

    defp claimed_refund_request(
           %{state: :unresolved, claim_id: claim, request_digest: digest} = intent,
           origin,
           key,
           connection_options
         )
         when is_binary(claim) do
      with {:ok, body} <- refund_request_body(intent),
           true <- :crypto.hash(:sha256, body) == digest do
        {options, collect} = transport_options(connection_options, 3_000)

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

    if Mix.env() == :dev do
      def approved_refund_settings(id) when is_binary(id) do
        with ^id <- System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_REFUND_ID"),
             true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?(),
             {:ok, settings} <- NewYou.Commerce.PaystackTestIntegration.reconciliation_settings() do
          {:ok, settings}
        else
          _ -> {:error, :refund_dispatch_unavailable}
        end
      end

      def approved_refund_settings(_), do: {:error, :refund_dispatch_unavailable}

      def build_paystack_test_refund(%NewYou.Commerce.PaystackRefundIntent{id: id} = intent) do
        with {:ok, settings} <- approved_refund_settings(id) do
          claimed_refund_request(intent, "https://api.paystack.co", settings.restricted_key,
            transport_opts: [verify: :verify_peer]
          )
        end
      end

      def read_paystack_test_refund(id, lookup) do
        with {:ok, settings} <- approved_refund_settings(id) do
          read_refund(lookup, "https://api.paystack.co", settings.restricted_key,
            transport_opts: [verify: :verify_peer]
          )
        end
      end

      @doc false
      def verify_paystack_test(reference, settings, gate) do
        with %NewYou.Commerce.PaystackTestIntegration{listener: :paystack} <- settings,
             {:ok, ^settings} <-
               NewYou.Commerce.PaystackTestIntegration.reconciliation_settings(),
             true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?(),
             true <- reference =~ ~r/\A[0-9a-f]{32}\z/,
             true <- NewYou.Commerce.PaystackVerifyGate.ready?(gate) do
          {transport, collect} =
            transport_options([transport_opts: [verify: :verify_peer]], 3_000)

          Req.Request.new(
            method: :get,
            url: "https://api.paystack.co/transaction/verify/" <> reference,
            headers: [{"authorization", "Bearer " <> settings.restricted_key}],
            options: transport
          )
          |> Req.Steps.attach()
          |> Map.replace!(:into, collect)
          |> Req.Request.run_request()
          |> elem(1)
        end
      end
    end

    if Mix.env() == :test do
      @fixture_origin "https://checkout.paystack.invalid/"
      @fixture_key "rk_test_fixture_well218"
      @doc false
      def fixture_url(code), do: @fixture_origin <> code

      def build_claimed_refund_fixture(
            %NewYou.Commerce.PaystackRefundIntent{} = intent,
            %{port: port, certificate: certificate} = listener
          )
          when port in 1..65_535 and is_binary(certificate) do
        {origin, options} = loopback_connection(listener)
        claimed_refund_request(intent, origin, @fixture_key, options)
      end

      def read_claimed_refund_fixture(lookup, listener) do
        {origin, options} = loopback_connection(listener)
        read_refund(lookup, origin, @fixture_key, options)
      end

      def build_verify(reference, %{port: port, certificate: certificate} = listener)
          when is_binary(reference) and port in 1..65_535 and is_binary(certificate) do
        loopback_request(:get, listener, "/transaction/verify/" <> reference, [])
      end

      def build_refund(refund, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        payload = %{
          transaction: refund.transaction_id,
          reference: refund.reference,
          amount: refund.amount_minor,
          currency: refund.currency
        }

        loopback_request(:post, listener, "/refund", json: payload)
      end

      @doc false
      def build_refund_read(reference, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        loopback_request(:get, listener, "/refund/" <> reference, [])
      end

      def build_refund_lookup({:id, id}, %{port: port, certificate: certificate} = listener)
          when is_binary(id) and port in 1..65_535 and is_binary(certificate) do
        if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, id) do
          loopback_request(:get, listener, "/refund/" <> id, [])
        else
          {:error, :invalid_refund_id}
        end
      end

      def build_refund_lookup(
            {filter, value, page, per_page},
            %{port: port, certificate: certificate} = listener
          )
          when filter in [:reference, :transaction] and is_binary(value) and
                 is_integer(page) and page > 0 and per_page in 1..50 and
                 port in 1..65_535 and is_binary(certificate) do
        params = [{filter, value}, {:page, page}, {:perPage, per_page}]
        loopback_request(:get, listener, "/refund", params: params)
      end

      @doc false
      def build_dispute_read(dispute_id, %{port: port, certificate: certificate} = listener)
          when is_binary(dispute_id) and port in 1..65_535 and is_binary(certificate) do
        loopback_request(:get, listener, "/__test/dispute/" <> dispute_id, [])
      end

      defp loopback_request(method, listener, path, options) do
        # A bare request bypasses Req global defaults. HTTP/1 also excludes
        # Finch's transparent retry on a draining HTTP/2 pool.
        {origin, connect_options} = loopback_connection(listener)

        {transport, collect} = transport_options(connect_options, 500)

        Req.Request.new(
          method: method,
          url: origin <> path,
          headers: [{"authorization", "Bearer " <> @fixture_key}],
          options: options ++ transport
        )
        |> Req.Steps.attach()
        |> Map.replace!(:into, collect)
      end

      @doc false
      def loopback_connection(port) when port in 1..65_535,
        do: {"http://127.0.0.1:#{port}", []}

      def loopback_connection(%{port: port, certificate: certificate}) do
        # Authenticate the pinned peer on the same connection before sending HTTP.
        # A closed or reassigned port must never receive a payment reference.
        tls_options = [
          verify: :verify_peer,
          cacerts: [certificate],
          verify_fun: {&verify_listener/4, certificate},
          reuse_sessions: false,
          session_tickets: :disabled
        ]

        {"https://127.0.0.1:#{port}", [transport_opts: tls_options]}
      end

      defp verify_listener(_, pin, {:bad_cert, :selfsigned_peer}, pin), do: {:valid, pin}
      defp verify_listener(_, _, {:bad_cert, _} = reason, _), do: {:fail, reason}
      defp verify_listener(_, _, {:extension, _}, pin), do: {:unknown, pin}
      defp verify_listener(_, _, :valid, pin), do: {:valid, pin}
      defp verify_listener(_, pin, :valid_peer, pin), do: {:valid, pin}
      defp verify_listener(_, _, :valid_peer, _), do: {:fail, :unexpected_fixture_certificate}
    end

    @doc false
    def transport_options(connect_options, timeout) do
      connect_options = [timeout: timeout, protocols: [:http1]] ++ connect_options

      # Finch otherwise inherits SSLKEYLOGFILE at pool creation. An explicit
      # empty value overrides that fallback and normalizes to no key log.
      finch_options =
        %{connect_options: connect_options}
        |> Req.Finch.pool_options()
        |> Keyword.update!(:conn_opts, &Keyword.put(&1, :ssl_key_log_file, ""))

      {[
         retry: false,
         redirect: false,
         raw: true,
         finch: finch_options,
         pool_timeout: timeout,
         receive_timeout: timeout,
         request_timeout: 2 * timeout
       ], &collect_body/2}
    end

    defp collect_body({:data, chunk}, {request, response}) do
      if byte_size(response.body) + byte_size(chunk) <= @response_limit do
        {:cont, {request, %{response | body: response.body <> chunk}}}
      else
        {:halt, {request, %{response | body: :oversized}}}
      end
    end

    # Adapt Store's typed envelope and match the exact request reference.
    if Mix.env() == :test do
      def decode(response, reference), do: decode(response, reference, :local_fixture)
    end

    def decode(%Req.Response{status: status, body: body}, reference, integration)
        when is_binary(body) do
      case Jason.decode(body) do
        {:ok, %{"status" => true, "data" => data}} when status in [200, 201] ->
          decode_checkout(data, reference, status, integration)

        {:ok, %{"status" => false, "code" => code}} when code in @known_codes ->
          {:unresolved, status, code}

        _ ->
          {:unresolved, status, :unrecognized_response}
      end
    end

    def decode(%Req.Response{status: status, body: :oversized}, _, _),
      do: {:unresolved, status, :oversized_response}

    def decode(%{reason: reason}, _, _) when reason in [:timeout, :request_timeout],
      do: {:unresolved, nil, :timeout}

    def decode(_, _, _), do: {:unresolved, nil, :transport_error}

    defp decode_checkout(data, reference, status, integration) do
      case data do
        %{"reference" => ^reference, "access_code" => code, "authorization_url" => url}
        when is_binary(code) ->
          if code =~ ~r/\A[A-Za-z0-9_-]{1,128}\z/ and valid_capability?(integration, url, code),
            do: {{:ok, capability_value(integration, url, code)}, status, :initialized},
            else: {:unresolved, status, :invalid_capability}

        _ ->
          {:unresolved, status, :invalid_binding}
      end
    end

    if Mix.env() == :test do
      defp valid_capability?(:local_fixture, url, code), do: url == fixture_url(code)
    end

    defp valid_capability?(:voelgoedwinkel, url, code),
      do: url == "https://checkout.paystack.com/" <> code

    if Mix.env() == :test do
      defp capability_value(:local_fixture, _, code), do: code
    end

    defp capability_value(:voelgoedwinkel, url, _), do: url
  end
end
