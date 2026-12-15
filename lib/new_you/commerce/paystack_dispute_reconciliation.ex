if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackDisputeReconciliation do
    @moduledoc false

    alias Ecto.Adapters.SQL.Sandbox

    alias NewYou.Commerce.{
      PaystackCheckout,
      PaystackDisputeCase,
      PaystackDisputeEvidence,
      Purchase,
      VerifiedPayment
    }

    alias NewYou.Repo
    require Ash.Query

    @unavailable {:error, :dispute_reconciliation_unavailable}

    if Mix.env() == :test do
      @doc false
      def admit_known(payment_id, dispute_id)
          when is_binary(payment_id) and is_binary(dispute_id) do
        if Ash.DataLayer.in_transaction?(Purchase),
          do: admit_known_locked(payment_id, dispute_id),
          else: admit_known_authorized(payment_id, dispute_id)
      end

      def admit_known(_, _), do: @unavailable
    else
      @doc false
      def admit_known(payment_id, dispute_id)
          when is_binary(payment_id) and is_binary(dispute_id) do
        if System.get_env("NEW_YOU_PAYSTACK_TEST_KNOWN_DISPUTE_SCOPE") ==
             payment_id <> ":" <> dispute_id,
           do: admit_known_authorized(payment_id, dispute_id),
           else: @unavailable
      end

      def admit_known(_, _), do: @unavailable
    end

    defp admit_known_authorized(payment_id, dispute_id)
         when is_binary(payment_id) and is_binary(dispute_id) do
      case Ash.DataLayer.in_transaction?(Purchase) do
        true -> @unavailable
        false -> admit_known_transaction(payment_id, dispute_id)
      end
    end

    defp admit_known_authorized(_, _), do: @unavailable

    @doc false
    def preflight_read(id, build_request) when is_binary(id) and is_function(build_request, 2) do
      with {:ok, %PaystackDisputeCase{} = current} <-
             Ash.get(PaystackDisputeCase, id, authorize?: false),
           round = current.read_round + 1,
           true <- round in 1..6,
           request when is_struct(request, Req.Request) <-
             build_request.(current.dispute_id, round),
           {:ok, reservation} <- reserve(id, round) do
        {:ok, reservation, request}
      else
        _ -> @unavailable
      end
    end

    def preflight_read(_, _), do: @unavailable

    defp admit_known_transaction(payment_id, dispute_id) do
      case transact(fn -> admit_known_locked(payment_id, dispute_id) end) do
        {:ok, {:ok, id}} -> {:ok, id}
        _ -> @unavailable
      end
    end

    defp admit_known_locked(payment_id, dispute_id) do
      with {:ok, %VerifiedPayment{purchase_id: purchase_id}} <-
             Ash.get(VerifiedPayment, payment_id, authorize?: false),
           {:ok, %Purchase{}} <- lock_purchase(purchase_id),
           {:ok, %PaystackDisputeCase{payment_id: ^payment_id, id: id}} <-
             Ash.create(PaystackDisputeCase, %{payment_id: payment_id, dispute_id: dispute_id},
               action: :bind_known,
               authorize?: false
             ) do
        {:ok, id}
      else
        _ -> @unavailable
      end
    end

    if Mix.env() == :dev do
      @doc false
      def read_due(id) when is_binary(id) do
        with ^id <- System.get_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_ID"),
             true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?(),
             {:ok, settings} <- NewYou.Commerce.PaystackTestIntegration.reconciliation_settings(),
             {:ok, %PaystackDisputeCase{} = current} <-
               Ash.get(PaystackDisputeCase, id, authorize?: false),
             true <-
               NewYou.Commerce.PaystackTestIntegration.dispute_read_authorized?(
                 current.dispute_id,
                 current.read_round + 1
               ),
             {:ok, reservation, request} <-
               preflight_read(id, fn dispute_id, round ->
                 PaystackCheckout.build_paystack_dispute_read(dispute_id, round, settings)
               end),
             {:ok, envelope, raw} <- provider_read(request),
             :ok <-
               PaystackDisputeEvidence.receive_read(id, reservation.read_token, raw, envelope) do
          :ok
        else
          _ -> @unavailable
        end
      end

      def read_due(_), do: @unavailable

      defp provider_read(request) do
        with {_request, %{status: status, body: raw}} when status in 200..299 and is_binary(raw) <-
               Req.Request.run_request(request),
             {:ok, %{"status" => true, "data" => _} = envelope} <- Jason.decode(raw) do
          {:ok, envelope, raw}
        else
          _ -> @unavailable
        end
      end
    end

    if Mix.env() == :test do
      # The TEST worker can use only an explicitly bound loopback listener.
      # The child process receives the same ephemeral certificate and port
      # through its test-only environment; ordinary scheduled work stays closed.
      def read_due(id) when is_binary(id) do
        with ^id <- System.get_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_ID"),
             port_text when is_binary(port_text) <-
               System.get_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_PORT"),
             {port, ""} when port in 1..65_535 <- Integer.parse(port_text),
             certificate when is_binary(certificate) <-
               System.get_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_CERTIFICATE"),
             {:ok, certificate} <- Base.decode64(certificate) do
          read_due(id, %{port: port, certificate: certificate})
        else
          _ -> @unavailable
        end
      end

      def read_due(_), do: @unavailable

      @doc false
      def read_due(id, %{port: port, certificate: certificate} = listener)
          when is_binary(id) and port in 1..65_535 and is_binary(certificate) do
        with {:ok, reservation, request} <-
               preflight_read(id, fn dispute_id, _round ->
                 PaystackCheckout.build_dispute_read(dispute_id, listener)
               end),
             {_request, %{status: status, body: raw}} when status in 200..299 and is_binary(raw) <-
               Req.Request.run_request(request),
             {:ok, %{"status" => true, "data" => _} = envelope} <- Jason.decode(raw),
             :ok <-
               PaystackDisputeEvidence.receive_read(id, reservation.read_token, raw, envelope) do
          :ok
        else
          _ -> @unavailable
        end
      end

      def read_due(_, _), do: @unavailable

      def deliver(id) when is_binary(id), do: deliver_effect(id)
      def deliver(_), do: @unavailable
    end

    if Mix.env() == :dev do
      def deliver(id) when is_binary(id), do: deliver_effect(id)
      def deliver(_), do: @unavailable
    end

    defp deliver_effect(id) do
      case Ash.get(PaystackDisputeCase, id, authorize?: false) do
        {:ok, %{effect_version: version, acknowledged_version: version}} -> :ok
        {:ok, %PaystackDisputeCase{}} -> deliver_pending_effect(id)
        _ -> @unavailable
      end
    end

    defp deliver_pending_effect(id) do
      with :ok <-
             NewYou.Commerce.PaystackRefundDispatch.reconcile_retained_processed_for_dispute(id),
           {:ok, version} <- NewYou.Entitlements.apply_paystack_dispute(id),
           :ok <- right_committed_checkpoint(),
           {:ok, :ok} <- transact(fn -> acknowledge_effect(id, version) end) do
        :ok
      else
        _ -> @unavailable
      end
    end

    if Mix.env() == :test do
      defp right_committed_checkpoint do
        :telemetry.execute([:new_you, :commerce, :paystack_dispute, :right_committed], %{}, %{})
      end
    else
      defp right_committed_checkpoint, do: :ok
    end

    defp acknowledge_effect(id, version) do
      with {:ok, %PaystackDisputeCase{} = current} <-
             PaystackDisputeCase
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           {:ok, _} <-
             Ash.update(current, %{version: version}, action: :acknowledge, authorize?: false) do
        :ok
      else
        _ -> {:error, :stale}
      end
    end

    defp reserve(id, expected_round) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, {:ok, reservation}} <-
             transact(fn -> reserve_locked(id, expected_round) end),
           true <- independently_reserved?(reservation),
           :ok <- reservation_committed_checkpoint() do
        {:ok, reservation}
      else
        _ -> @unavailable
      end
    end

    defp reserve_locked(id, expected_round) do
      with {:ok, %PaystackDisputeCase{} = dispute} <-
             Ash.get(PaystackDisputeCase, id, authorize?: false),
           {:ok, %VerifiedPayment{} = payment} <-
             Ash.get(VerifiedPayment, dispute.payment_id, authorize?: false),
           {:ok, %Purchase{}} <- lock_purchase(payment.purchase_id),
           {:ok, %PaystackDisputeCase{} = current} <-
             PaystackDisputeCase
             |> Ash.Query.filter(id == ^id)
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           true <- current.read_round + 1 == expected_round,
           {:ok, reserved} <- Ash.update(current, %{}, action: :reserve_read, authorize?: false),
           true <- is_binary(reserved.read_token) do
        {:ok,
         %{
           dispute_id: reserved.dispute_id,
           payment_id: payment.id,
           transaction_id: payment.provider_transaction_id,
           read_round: reserved.read_round,
           read_token: reserved.read_token
         }}
      else
        _ -> @unavailable
      end
    end

    defp lock_purchase(id) do
      Purchase
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end

    defp independently_reserved?(%{read_token: token, payment_id: payment_id}) do
      result =
        independently(fn ->
          PaystackDisputeCase
          |> Ash.Query.filter(payment_id == ^payment_id and read_token == ^token)
          |> Ash.exists(authorize?: false)
        end)

      result == {:ok, true}
    end

    if Mix.env() == :test do
      defp reservation_committed_checkpoint do
        :telemetry.execute(
          [:new_you, :commerce, :paystack_dispute, :reservation_committed],
          %{},
          %{}
        )

        :ok
      end

      defp independently(fun) do
        Task.async(fn -> independently_test(fun) end)
        |> Task.await(2_000)
      rescue
        _ -> :error
      end

      defp independently_test(fun) do
        Sandbox.unboxed_run(Repo, fn -> Repo.without_query_telemetry(fun) end)
      end
    else
      defp reservation_committed_checkpoint, do: :ok

      defp independently(fun) do
        Repo.without_query_telemetry(fun)
      rescue
        _ -> :error
      end
    end

    defp transact(fun), do: Repo.without_query_telemetry(fn -> Ash.transact(Purchase, fun) end)
  end
end
