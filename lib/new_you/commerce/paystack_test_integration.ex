defmodule NewYou.Commerce.PaystackTestIntegration do
  @moduledoc false

  if Mix.env() in [:dev, :test] do
    alias NewYou.Commerce.{HostedDispatch, PaystackExcessBinding}
    alias Plug.Crypto.MessageEncryptor

    @derive {Inspect, only: []}
    defstruct [:attempt_id, :restricted_key, :email, :capability_key, :listener]

    def settings(attempt_id) when is_binary(attempt_id) do
      checkout_settings(attempt_id, configuration())
    end

    def settings(_), do: {:error, :checkout_unavailable}

    def excess_initialize_settings(binding_id, operation_id) do
      if System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_EXCESS_INITIALIZE") ==
           binding_id <> ":" <> operation_id do
        checkout_settings(operation_id, excess_configuration(operation_id))
      else
        {:error, :checkout_unavailable}
      end
    end

    defp checkout_settings(attempt_id, config) do
      with %{
             attempt_id: ^attempt_id,
             restricted_key: credential,
             email: email,
             capability_key: <<_::256>>
           } <- config,
           true <-
             is_binary(credential) and Regex.match?(~r/\Ark_test_[a-zA-Z0-9_-]+\z/, credential),
           {:ok, ^email} <- NewYou.Identity.Email.canonicalize(email) do
        {:ok, struct!(__MODULE__, config)}
      else
        _ -> {:error, :checkout_unavailable}
      end
    end

    def reconciliation_enabled?,
      do:
        Mix.env() == :dev and
          System.get_env("NEW_YOU_PAYSTACK_TEST_RECONCILIATION_ENABLED") == "true"

    if Mix.env() == :dev do
      # Initialize remains attempt-scoped. Reconciliation uses this integration's
      # TEST credential and a previously committed Commerce claim.
      def reconciliation_settings do
        key = System.get_env("NEW_YOU_PAYSTACK_TEST_RESTRICTED_KEY", "")

        if reconciliation_enabled?() and
             System.get_env("NEW_YOU_PAYSTACK_TEST_ENABLED") == "true" and
             key =~ ~r/\Ark_test_[a-zA-Z0-9_-]+\z/ do
          {:ok, %__MODULE__{restricted_key: key, listener: :paystack}}
        else
          :error
        end
      end

      @doc false
      def dispute_read_authorized?(dispute_id, round)
          when is_binary(dispute_id) and round in 1..6 do
        System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_DISPUTE_READ_SCOPE") ==
          dispute_id <> ":" <> Integer.to_string(round)
      end

      def dispute_read_authorized?(_, _), do: false

      def webhook_settings do
        case reconciliation_settings() do
          {:ok, _} -> webhook_mode(System.get_env("NEW_YOU_PAYSTACK_TEST_WEBHOOK_MODE"))
          :error -> :error
        end
      end

      defp webhook_mode("v1") do
        current = System.get_env("NEW_YOU_PAYSTACK_TEST_WEBHOOK_SIGNING_SECRET", "")
        previous = System.get_env("NEW_YOU_PAYSTACK_TEST_WEBHOOK_PREVIOUS_SECRET")
        keys = if is_nil(previous), do: [current], else: [current, previous]

        if Enum.all?(keys, &Regex.match?(~r/\Awhsec_[A-Za-z0-9_-]{16,128}\z/, &1)),
          do: {:ok, {:v1, keys}},
          else: :error
      end

      defp webhook_mode("legacy") do
        key = System.get_env("NEW_YOU_PAYSTACK_TEST_WEBHOOK_LEGACY_KEY", "")

        if key =~ ~r/\Ask_test_[A-Za-z0-9_-]{16,128}\z/,
          do: {:ok, {:legacy, key}},
          else: :error
      end

      defp webhook_mode(_), do: :error
    else
      def dispute_read_authorized?(_, _), do: false
    end

    # Finch can expose raw requests through telemetry and eagerly open the
    # ambient TLS key-log path when it initializes its default pool settings.
    def transport_observers_safe? do
      :telemetry.list_handlers([:finch]) == [] and
        String.trim(System.get_env("SSLKEYLOGFILE", "")) == ""
    end

    def seal(%HostedDispatch{} = attempt, url, key),
      do: MessageEncryptor.encrypt(url, capability_context(attempt), key, "")

    def seal(%PaystackExcessBinding{} = binding, url, key),
      do: MessageEncryptor.encrypt(url, capability_context(binding), key, "")

    def unseal(%HostedDispatch{provider_capability: ciphertext} = attempt, key)
        when is_binary(ciphertext),
        do: MessageEncryptor.decrypt(ciphertext, capability_context(attempt), key, "")

    def unseal(%PaystackExcessBinding{initialize_capability: ciphertext} = binding, key)
        when is_binary(ciphertext),
        do: MessageEncryptor.decrypt(ciphertext, capability_context(binding), key, "")

    def unseal(_, _), do: :error

    defp capability_context(%PaystackExcessBinding{} = binding) do
      :erlang.term_to_binary(
        {:paystack_excess_checkout_v1, binding.id, binding.reference,
         binding.initialize_operation_id, binding.initialize_digest},
        [:deterministic]
      )
    end

    defp capability_context(%HostedDispatch{} = attempt) do
      :erlang.term_to_binary(
        {:paystack_hosted_checkout_v1, attempt.integration, attempt.environment,
         attempt.attempt_id, attempt.claim_id, attempt.reference, attempt.source_digest},
        [:deterministic]
      )
    end

    if Mix.env() == :test do
      defp excess_configuration(_operation_id), do: configuration()

      defp configuration do
        case {System.get_env("NEW_YOU_PAYSTACK_TEST_ENABLED"),
              Application.get_env(:new_you, :paystack_test_checkout)} do
          {enabled, %{listener: %{port: port, certificate: certificate}} = fixture}
          when enabled != "true" and port in 1..65_535 and
                 is_binary(certificate) and byte_size(certificate) in 1..8192 ->
            fixture

          _ ->
            :disabled
        end
      end
    else
      defp configuration,
        do: development_configuration(System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_ATTEMPT_ID"))

      defp excess_configuration(operation_id), do: development_configuration(operation_id)

      defp development_configuration(attempt_id) do
        with "true" <- System.get_env("NEW_YOU_PAYSTACK_TEST_ENABLED"),
             {:ok, key} <-
               Base.decode64(System.get_env("NEW_YOU_PAYSTACK_TEST_CAPABILITY_KEY", "")) do
          %{
            attempt_id: attempt_id,
            restricted_key: System.get_env("NEW_YOU_PAYSTACK_TEST_RESTRICTED_KEY"),
            email: System.get_env("NEW_YOU_PAYSTACK_TEST_EMAIL"),
            capability_key: key,
            listener: :paystack
          }
        else
          _ -> :disabled
        end
      end
    end
  end
end
