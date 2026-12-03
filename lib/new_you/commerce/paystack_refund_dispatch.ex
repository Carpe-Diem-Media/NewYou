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

    @unavailable {:error, :refund_dispatch_unavailable}

    if Mix.env() == :dev do
      def dispatch(credentials, id) do
        with {:ok, _} <- PaystackCheckout.approved_refund_settings(id) do
          dispatch_once(credentials, id, &PaystackCheckout.build_paystack_test_refund/1)
        end
      end
    end

    if Mix.env() == :test do
      def dispatch(credentials, id, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        dispatch_once(
          credentials,
          id,
          &PaystackCheckout.build_claimed_refund_fixture(&1, listener)
        )
      end

      def reconcile(id, %{port: port, certificate: certificate} = listener)
          when port in 1..65_535 and is_binary(certificate) do
        reconcile_claim(id, &PaystackCheckout.read_claimed_refund_fixture(&1, listener))
      end
    end

    if Mix.env() == :dev do
      def reconcile(id) do
        with {:ok, _} <- PaystackCheckout.approved_refund_settings(id) do
          reconcile_claim(id, &PaystackCheckout.read_paystack_test_refund(id, &1))
        end
      end
    end

    @refund_page_size 10
    @refund_page_limit 3

    defp reconcile_claim(id, read) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, %PaystackRefundIntent{state: :unresolved, claim_id: claim} = intent}
           when is_binary(claim) <- Ash.get(PaystackRefundIntent, id, authorize?: false),
           {:ok, [reference_row] = reference_rows} <-
             list_refunds(read, :reference, intent.reference),
           {:ok, %{provider_refund_id: provider_id}} <-
             PaystackRefundObservation.qualify(reference_row, intent),
           {:ok, source_rows} <- list_refunds(read, :transaction, intent.transaction_id),
           {:ok, observation} <-
             PaystackRefundObservation.reconcile(
               reference_rows,
               source_rows,
               read.({:id, provider_id}),
               intent
             ) do
        corroborate_signed_receipts(intent.id, observation)
      else
        {:unresolved, _} = unresolved -> unresolved
        _ -> {:unresolved, :uncorroborated_refund}
      end
    end

    defp corroborate_signed_receipts(
           id,
           %{provider_refund_id: provider_id, status: observed} = result
         ) do
      conflicts =
        Repo.without_query_telemetry(fn ->
          PaystackRefundReceipt
          |> Ash.Query.filter(intent_id == ^id)
          |> Ash.Query.filter(
            provider_refund_id != ^provider_id or
              (status in [:processed, :failed] and status != ^observed)
          )
          |> Ash.exists(authorize?: false)
        end)

      case conflicts do
        {:ok, false} -> {:ok, result}
        {:ok, true} -> {:unresolved, :conflicting_signed_evidence}
        _ -> {:unresolved, :signed_evidence_unavailable}
      end
    end

    defp list_refunds(read, filter, value) do
      PaystackRefundObservation.collect(
        fn page -> read.({filter, value, page, @refund_page_size}) end,
        @refund_page_size,
        @refund_page_limit
      )
    end

    defp dispatch_once(credentials, id, build_request) do
      with false <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, decision} <- Ash.transact(Purchase, fn -> claim_locked(credentials, id) end) do
        after_commit(decision, build_request)
      else
        _ -> @unavailable
      end
    end

    defp claim_locked(credentials, id) do
      with {:ok, %PaystackRefundIntent{payment_id: payment, allocation: allocation}} <-
             Ash.get(PaystackRefundIntent, id, authorize?: false),
           {:ok, source} <- PaystackRefundSource.locked(credentials, payment, allocation),
           {:ok, %PaystackRefundIntent{} = current} <-
             Ash.get(PaystackRefundIntent, id, authorize?: false),
           true <- Map.take(current, Map.keys(source)) == source do
        claim(current)
      else
        _ -> @unavailable
      end
    end

    defp claim(%PaystackRefundIntent{claim_id: nil, state: :owed} = intent) do
      with {:ok, claimed} <-
             Ash.update(intent, %{claim_id: Ash.UUID.generate()},
               action: :claim,
               authorize?: false
             ) do
        {:claimed, claimed}
      end
    end

    defp claim(%PaystackRefundIntent{} = intent), do: {:existing, intent}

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
