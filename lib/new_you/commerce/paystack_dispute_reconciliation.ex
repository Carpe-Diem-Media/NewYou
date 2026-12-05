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
             {:ok, reservation} <- reserve(id),
             {:ok, envelope, raw} <-
               provider_read(reservation.dispute_id, reservation.read_round, settings),
             :ok <-
               PaystackDisputeEvidence.receive_read(id, reservation.read_token, raw, envelope) do
          :ok
        else
          _ -> @unavailable
        end
      end

      def read_due(_), do: @unavailable

      defp provider_read(dispute_id, round, settings) do
        with {:ok, request} when is_struct(request, Req.Request) <-
               PaystackCheckout.build_paystack_dispute_read(dispute_id, round, settings),
             {_request, %{status: status, body: raw}} when status in 200..299 and is_binary(raw) <-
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
        with {:ok, reservation} <- reserve(id),
             request when is_struct(request, Req.Request) <-
               PaystackCheckout.build_dispute_read(reservation.dispute_id, listener),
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
           {:ok, :ok} <-
             Repo.without_query_telemetry(fn ->
               Ash.transact(Purchase, fn -> acknowledge_effect(id, version) end)
             end) do
        :ok
      else
        _ -> @unavailable
      end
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

    defp reserve(id) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, {:ok, reservation}} <-
             Repo.without_query_telemetry(fn ->
               Ash.transact(Purchase, fn -> reserve_locked(id) end)
             end),
           true <- independently_reserved?(reservation) do
        {:ok, reservation}
      else
        _ -> @unavailable
      end
    end

    defp reserve_locked(id) do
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

    defp independently(fun) do
      if Mix.env() == :test do
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn -> Repo.without_query_telemetry(fun) end)
        end)
        |> Task.await(2_000)
      else
        Repo.without_query_telemetry(fun)
      end
    rescue
      _ -> :error
    end
  end
end
