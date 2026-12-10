if Mix.env() == :test do
  defmodule NewYou.Commerce.PaystackListEvidence do
    @moduledoc false
    require Ash.Query

    def normalize(window, row) do
      case normalize_row(window, row) do
        {:ok, payload} -> {:ok, Map.put(payload, :in_window, in_window?(window, row))}
        error -> error
      end
    end

    defp in_window?(window, row) when is_map(row) do
      key = if window.feed == :dispute, do: "createdAt", else: "created_at"

      with value when is_binary(value) <- row[key],
           {:ok, at, _} <- DateTime.from_iso8601(value) do
        DateTime.compare(at, window.from_at) != :lt and
          DateTime.compare(at, window.until_at) == :lt
      else
        _ -> false
      end
    end

    defp in_window?(_, _), do: false

    defp normalize_row(%{source: :paystack_list, feed: :dispute}, row) do
      case NewYou.Commerce.PaystackDisputeObservation.api_read(row) do
        {:ok, evidence} ->
          {:ok,
           %{
             provider_object_id: evidence.dispute_id,
             transaction_id: evidence.transaction_id,
             reference: evidence.reference,
             transaction_amount_minor: evidence.transaction_amount_minor,
             transaction_currency: evidence.transaction_currency,
             refund_amount_minor: evidence.refund_amount_minor,
             dispute_currency: evidence.dispute_currency,
             provider_status: evidence.provider_status,
             resolution: evidence.resolution
           }}

        _ ->
          :error
      end
    end

    defp normalize_row(
           %{source: :paystack_list, feed: :refund},
           %{
             "id" => id,
             "transaction" => transaction,
             "domain" => "test"
           } = row
         ) do
      transaction = if is_map(transaction), do: transaction["id"], else: transaction

      with {:ok, id} <- NewYou.Commerce.PaystackPaymentObservation.lossless_id(id),
           {:ok, transaction_id} <-
             NewYou.Commerce.PaystackPaymentObservation.lossless_id(transaction) do
        payload = %{provider_object_id: id, transaction_id: transaction_id}

        payload = refund_details(row, transaction_id, payload)

        {:ok, payload}
      else
        _ -> :error
      end
    end

    defp normalize_row(
           %{source: :paystack_list, feed: :payment},
           %{
             "id" => id,
             "domain" => "test",
             "reference" => reference
           } = row
         )
         when is_binary(reference) do
      with {:ok, id} <- NewYou.Commerce.PaystackPaymentObservation.lossless_id(id),
           true <- Regex.match?(~r/\A(?:excess-)?[0-9a-f]{32}\z/, reference) do
        payload = %{provider_object_id: id, reference: reference}

        payload =
          case NewYou.Commerce.PaystackPaymentObservation.normalize(row) do
            %{outcome: :succeeded, amount_minor: amount, currency: currency} ->
              Map.merge(payload, %{amount_minor: amount, currency: currency, outcome: :succeeded})

            _ ->
              payload
          end

        {:ok, payload}
      else
        _ -> :error
      end
    end

    defp normalize_row(%{source: :paystack_list}, %{"id" => id, "domain" => "test"}) do
      case NewYou.Commerce.PaystackPaymentObservation.lossless_id(id) do
        {:ok, id} -> {:ok, %{provider_object_id: id}}
        _ -> :error
      end
    end

    defp normalize_row(_, _), do: :error

    defp refund_details(
           %{"reference" => reference, "amount" => amount, "currency" => "ZAR", "status" => _} =
             row,
           transaction_id,
           payload
         )
         when is_binary(reference) and is_integer(amount) and amount > 0 do
      expected = %{
        reference: reference,
        transaction_id: transaction_id,
        amount_minor: amount,
        currency: "ZAR"
      }

      case NewYou.Commerce.PaystackRefundObservation.qualify(row, expected) do
        {:ok, %{status: outcome}} ->
          Map.merge(payload, %{
            reference: reference,
            amount_minor: amount,
            currency: "ZAR",
            status: outcome
          })

        _ ->
          payload
      end
    end

    defp refund_details(_, _, payload), do: payload

    def apply(%{source: :paystack_list}, %{payload: %{"in_window" => false}}),
      do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list}, %{payload: payload})
        when not is_map_key(payload, "in_window"), do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list, feed: :payment}, %{
          payload: %{
            "provider_object_id" => transaction_id,
            "reference" => reference,
            "amount_minor" => amount,
            "currency" => currency,
            "outcome" => "succeeded"
          }
        }) do
      alias NewYou.Commerce.{HostedPaymentReceipt, VerifiedPayment}

      with {:ok, payment} <-
             VerifiedPayment
             |> Ash.Query.filter(provider_transaction_id == ^transaction_id)
             |> Ash.read_one(authorize?: false),
           %VerifiedPayment{provider_receipt_id: receipt_id} when not is_nil(receipt_id) <-
             payment,
           {:ok,
            %HostedPaymentReceipt{
              provider: :paystack,
              integration: :voelgoedwinkel,
              environment: :test,
              state: :qualified,
              outcome: :succeeded,
              transaction_id: ^transaction_id,
              reference: ^reference,
              amount_minor: ^amount,
              currency: ^currency
            }} <- Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false) do
        {:ok, :resolved}
      else
        _ -> schedule_payment_recovery(reference, amount, currency)
      end
    end

    def apply(%{source: :paystack_list, feed: :payment}, %{
          payload: %{"provider_object_id" => transaction_id, "reference" => reference} = payload
        })
        when not is_map_key(payload, "amount_minor") do
      alias NewYou.Commerce.{HostedPaymentReceipt, VerifiedPayment}

      with {:ok, %VerifiedPayment{provider_receipt_id: receipt_id}} when not is_nil(receipt_id) <-
             VerifiedPayment
             |> Ash.Query.filter(provider_transaction_id == ^transaction_id)
             |> Ash.read_one(authorize?: false),
           {:ok,
            %HostedPaymentReceipt{
              provider: :paystack,
              integration: :voelgoedwinkel,
              environment: :test,
              state: :qualified,
              outcome: :succeeded,
              transaction_id: ^transaction_id,
              reference: ^reference
            }} <-
             Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false) do
        {:ok, :resolved}
      else
        _ -> {:ok, :awaiting_source}
      end
    end

    def apply(%{source: :paystack_list, feed: :dispute}, %{
          payload: %{"provider_status" => "unknown"}
        }),
        do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list, feed: :dispute}, %{
          payload: %{"resolution" => "unknown"}
        }),
        do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list, feed: :dispute}, %{payload: payload}) do
      %{
        "provider_object_id" => _,
        "transaction_id" => transaction_id,
        "reference" => _,
        "transaction_amount_minor" => amount,
        "transaction_currency" => currency,
        "refund_amount_minor" => refund,
        "dispute_currency" => dispute_currency,
        "provider_status" => status,
        "resolution" => resolution
      } = payload

      with :contested <-
             NewYou.Commerce.PaystackDisputeCase.classify(
               status,
               resolution,
               refund,
               amount,
               dispute_currency,
               currency
             ),
           {:ok, %NewYou.Commerce.VerifiedPayment{id: payment_id}} <-
             NewYou.Commerce.VerifiedPayment
             |> Ash.Query.filter(provider_transaction_id == ^transaction_id)
             |> Ash.read_one(authorize?: false) do
        matching_dispute_receipt(payment_id, payload)
      else
        :unresolved -> {:ok, :awaiting_source}
        {:ok, nil} -> {:ok, :awaiting_source}
        error -> error
      end
    end

    def apply(%{source: :paystack_list, feed: :refund}, %{
          payload: %{
            "provider_object_id" => provider_id,
            "transaction_id" => transaction_id,
            "reference" => reference,
            "amount_minor" => amount,
            "currency" => currency,
            "status" => "processed"
          }
        }) do
      alias NewYou.Commerce.{FixtureRefund, PaystackRefundIntent, PaystackRefundReceipt}

      with {:ok,
            %PaystackRefundIntent{
              id: intent_id,
              payment_id: payment_id,
              transaction_id: ^transaction_id,
              amount_minor: ^amount,
              currency: ^currency
            }} <-
             PaystackRefundIntent
             |> Ash.Query.filter(reference == ^reference)
             |> Ash.read_one(authorize?: false),
           {:ok,
            %FixtureRefund{
              payment_id: ^payment_id,
              state: :processed,
              paystack_processed_receipt_id: receipt_id
            }}
           when not is_nil(receipt_id) <-
             FixtureRefund
             |> Ash.Query.filter(reference == ^reference)
             |> Ash.read_one(authorize?: false),
           {:ok,
            %PaystackRefundReceipt{
              intent_id: ^intent_id,
              provider_refund_id: ^provider_id,
              source: :reconciliation,
              status: :processed
            }} <-
             Ash.get(PaystackRefundReceipt, receipt_id, authorize?: false) do
        {:ok, :resolved}
      else
        _ -> {:ok, :awaiting_source}
      end
    end

    def apply(%{source: :paystack_list}, _observation),
      do: {:ok, :awaiting_source}

    defp matching_dispute_receipt(payment_id, payload) do
      %{
        "provider_object_id" => dispute_id,
        "transaction_id" => transaction_id,
        "reference" => reference,
        "transaction_amount_minor" => amount,
        "transaction_currency" => currency,
        "refund_amount_minor" => refund,
        "dispute_currency" => dispute_currency,
        "provider_status" => status
      } = payload

      query =
        NewYou.Commerce.PaystackDisputeReceipt
        |> Ash.Query.filter(
          payment_id == ^payment_id and integration == :voelgoedwinkel and environment == :test and
            state == :qualified and dispute_id == ^dispute_id
        )
        |> filter_dispute_details(transaction_id, reference, amount, currency, status)
        |> filter_refund_amount(refund)
        |> filter_dispute_currency(dispute_currency)
        |> Ash.Query.filter(is_nil(resolution))

      case Ash.exists(query, authorize?: false) do
        {:ok, true} -> {:ok, :resolved}
        {:ok, false} -> {:ok, :awaiting_source}
        error -> error
      end
    end

    defp filter_dispute_details(query, transaction_id, reference, amount, currency, status) do
      Ash.Query.filter(
        query,
        transaction_id == ^transaction_id and reference == ^reference and
          transaction_amount_minor == ^amount and transaction_currency == ^currency and
          provider_status == ^status
      )
    end

    defp schedule_payment_recovery(reference, amount, currency) do
      alias NewYou.Commerce.{HostedDispatch, VerifiedPayment}

      with {:ok, %HostedDispatch{} = dispatch} <-
             HostedDispatch
             |> Ash.Query.filter(
               provider == :paystack and integration == :voelgoedwinkel and
                 environment == :test and reference == ^reference and not is_nil(claim_id)
             )
             |> Ash.Query.lock(:for_update)
             |> Ash.read_one(authorize?: false),
           {:ok, %{purchase: %{id: purchase_id, amount_minor: ^amount, currency: ^currency}}} <-
             Ash.load(dispatch, :purchase, authorize?: false),
           {:ok, false} <-
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^purchase_id)
             |> Ash.exists(authorize?: false) do
        schedule_dispatch(dispatch)
      else
        {:ok, nil} -> {:ok, :awaiting_source}
        {:ok, true} -> {:ok, :awaiting_source}
        _ -> {:ok, :awaiting_source}
      end
    end

    defp schedule_dispatch(%{verify_after: nil, verify_round: 0} = dispatch) do
      case Ash.update(dispatch, %{verify_after: DateTime.utc_now()},
             action: :schedule_list_recovery,
             authorize?: false
           ) do
        {:ok, _} -> {:ok, :awaiting_source}
        error -> error
      end
    end

    defp schedule_dispatch(_), do: {:ok, :awaiting_source}

    defp filter_refund_amount(query, nil),
      do: Ash.Query.filter(query, is_nil(refund_amount_minor))

    defp filter_refund_amount(query, value),
      do: Ash.Query.filter(query, refund_amount_minor == ^value)

    defp filter_dispute_currency(query, nil),
      do: Ash.Query.filter(query, is_nil(dispute_currency))

    defp filter_dispute_currency(query, value),
      do: Ash.Query.filter(query, dispute_currency == ^value)
  end
end
