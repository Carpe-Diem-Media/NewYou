if Mix.env() == :test do
  defmodule NewYou.Commerce.PaystackListEvidence do
    @moduledoc false
    require Ash.Query

    alias NewYou.Commerce.{
      HostedPaymentReceipt,
      PaymentConsequence,
      PaystackDisputeCase,
      PaystackDisputeReceipt,
      PaystackDisputeReconciliation,
      PaystackExcessBinding,
      PaystackRefundIntent,
      Purchase,
      VerifiedPayment
    }

    def normalize(window, row) do
      case normalize_row(window, row) do
        {:ok, payload} -> {:ok, window_membership(window, row, payload)}
        error -> error
      end
    end

    defp window_membership(window, row, payload) when is_map(row) do
      case creation_instant(window.feed, row) do
        {:ok, at, _} ->
          classify_instant(window, at, payload)

        _ ->
          Map.put(payload, :in_window, false)
      end
    end

    defp window_membership(_, _, payload), do: Map.put(payload, :in_window, false)

    defp classify_instant(window, at, payload) do
      payload = Map.put(payload, :in_window, false)

      case DateTime.compare(at, window.until_at) do
        :lt ->
          Map.put(payload, :in_window, DateTime.compare(at, window.from_at) != :lt)

        :eq ->
          if eligible_overlap?(window.feed, payload),
            do: Map.put(payload, :upper_boundary_overlap, true),
            else: payload

        :gt ->
          payload
      end
    end

    # A complete, noncontradictory row at the inclusive provider endpoint
    # belongs to the next half-open window. This does not qualify any owner effect.
    defp eligible_overlap?(:payment, %{contradictory: false, outcome: outcome})
         when outcome in [:pending, :succeeded],
         do: true

    defp eligible_overlap?(:refund, %{status: status})
         when status in [:pending, :processing, :processed],
         do: true

    defp eligible_overlap?(_, _), do: false

    defp creation_instant(feed, %{"created_at" => snake, "createdAt" => camel})
         when feed in [:payment, :refund] do
      with {:ok, first, _} = result <- parse_list_instant(snake),
           {:ok, second, _} <- parse_list_instant(camel),
           :eq <- DateTime.compare(first, second) do
        result
      else
        _ -> :error
      end
    end

    defp creation_instant(:refund, %{"createdAt" => value}), do: parse_list_instant(value)

    defp creation_instant(feed, row) when feed in [:payment, :refund],
      do: parse_list_instant(row["created_at"])

    defp creation_instant(:dispute, row), do: parse_instant(row["createdAt"])
    defp creation_instant(_, row), do: parse_instant(row["created_at"])

    # DateTime truncates finer fractions, which could make contradictory aliases agree.
    defp parse_list_instant(value) when is_binary(value) do
      if Regex.match?(~r/[.,][0-9]{7}/, value), do: :error, else: parse_instant(value)
    end

    defp parse_list_instant(_), do: :error

    defp parse_instant(value) when is_binary(value), do: DateTime.from_iso8601(value)
    defp parse_instant(_), do: :error

    defp normalize_row(%{source: :paystack_list, feed: :dispute}, row) do
      case NewYou.Commerce.PaystackDisputeObservation.api_read(row) do
        {:ok, evidence} ->
          {:ok,
           %{
             provider_object_id: evidence.dispute_id,
             transaction_id: evidence.transaction_id,
             reference: safe_reference(evidence.reference),
             due_at: safe_deadline(evidence.due_at),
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
        payload =
          %{provider_object_id: id, reference: reference}
          |> retain_amount(:amount_minor, row["amount"])
          |> retain_amount(:requested_amount, row["requested_amount"])
          |> Map.put(:contradictory, contradictory_payment?(row))

        {:ok, retain_payment_outcome(payload, row)}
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

    defp safe_reference(reference) do
      if Regex.match?(~r/\A(?:excess-)?[0-9a-f]{32}\z/, reference), do: reference
    end

    defp safe_deadline(nil), do: nil

    defp safe_deadline(value) do
      case DateTime.from_iso8601(value) do
        {:ok, deadline, _} -> DateTime.to_iso8601(deadline)
        _ -> "invalid"
      end
    end

    defp retain_amount(payload, key, amount)
         when is_integer(amount) and amount in 1..9_223_372_036_854_775_807,
         do: Map.put(payload, key, amount)

    defp retain_amount(payload, _, _), do: payload

    defp retain_payment_outcome(payload, row) do
      case NewYou.Commerce.PaystackPaymentObservation.normalize(row) do
        %{outcome: :succeeded, amount_minor: amount, currency: currency} ->
          Map.merge(payload, %{amount_minor: amount, currency: currency, outcome: :succeeded})

        %{outcome: outcome}
        when outcome in [
               :failed,
               :abandoned,
               :pending,
               :inconsistent_response,
               :amount_mismatch,
               :scope_mismatch
             ] ->
          Map.put(payload, :outcome, outcome)

        _ ->
          if row["status"] == "reversed",
            do: Map.put(payload, :outcome, :reversed),
            else: payload
      end
    end

    defp contradictory_payment?(row) do
      amount = row["amount"]
      requested = row["requested_amount"]

      invalid_present?(row, "currency", &(&1 == "ZAR")) or
        invalid_present?(row, "channel", &(&1 == "card")) or
        invalid_present?(row, "amount", &(is_integer(&1) and &1 in 1..9_223_372_036_854_775_807)) or
        invalid_present?(
          row,
          "requested_amount",
          &(is_integer(&1) and &1 in 1..9_223_372_036_854_775_807)
        ) or
        (is_integer(amount) and is_integer(requested) and amount != requested)
    end

    defp invalid_present?(row, key, valid?) do
      Map.has_key?(row, key) and not valid?.(row[key])
    end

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

      if Regex.match?(~r/\A[A-Za-z0-9_-]{8,64}\z/, reference) and
           amount <= 9_223_372_036_854_775_807 do
        payload =
          Map.merge(payload, %{reference: reference, amount_minor: amount, currency: "ZAR"})

        case NewYou.Commerce.PaystackRefundObservation.qualify(row, expected) do
          {:ok, %{status: outcome}} -> Map.put(payload, :status, outcome)
          _ -> payload
        end
      else
        payload
      end
    end

    defp refund_details(_, _, payload), do: payload

    def apply(%{source: :paystack_list}, %{payload: %{"in_window" => false}}),
      do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list}, %{payload: payload})
        when not is_map_key(payload, "in_window"), do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list, feed: :payment}, %{payload: %{"contradictory" => true}}),
      do: {:ok, :contradictory_evidence}

    def apply(%{source: :paystack_list, feed: :payment}, %{payload: %{"outcome" => outcome}})
        when outcome in ~w(failed abandoned inconsistent_response amount_mismatch scope_mismatch reversed),
        do: {:ok, :contradictory_evidence}

    def apply(%{source: :paystack_list, feed: :payment} = window, %{
          payload: %{"provider_object_id" => transaction_id, "reference" => reference} = payload
        }) do
      with {:ok, %VerifiedPayment{id: payment_id, provider_receipt_id: receipt_id}}
           when not is_nil(receipt_id) <-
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
              transaction_id: ^transaction_id
            } = receipt} <- Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false) do
        payment_evidence_disposition(payment_id, receipt, reference, payload)
      else
        _ ->
          cond do
            payload["outcome"] == "pending" -> {:ok, :owner_unresolved}
            Map.get(window, :recheck_only) -> {:ok, :awaiting_source}
            true -> recover_payment(payload)
          end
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

    def apply(%{source: :paystack_list, feed: :dispute} = window, %{payload: payload}) do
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

      with true <-
             status == "resolved" or
               PaystackDisputeCase.classify(
                 status,
                 resolution,
                 refund,
                 amount,
                 dispute_currency,
                 currency
               ) == :contested,
           {:ok,
            %VerifiedPayment{
              id: payment_id,
              purchase_id: purchase_id,
              provider_receipt_id: receipt_id
            }} <-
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
              amount_minor: ^amount,
              currency: ^currency
            } = receipt} <- Ash.get(HostedPaymentReceipt, receipt_id, authorize?: false),
           true <- receipt.reference == payload["reference"] do
        dispute_disposition(
          purchase_id,
          payment_id,
          payload,
          Map.get(window, :recheck_only, false)
        )
      else
        {:error, %Ash.Error.Query.NotFound{}} -> {:ok, :awaiting_source}
        _ -> {:ok, :awaiting_source}
      end
    end

    # Unknown List status is omitted from retained evidence. Only the
    # qualified owner receipt and acknowledgement can resolve that observation.
    def apply(%{source: :paystack_list, feed: :refund} = window, %{
          payload:
            %{
              "provider_object_id" => provider_id,
              "transaction_id" => transaction_id,
              "reference" => reference,
              "amount_minor" => amount,
              "currency" => currency
            } = payload
        })
        when not is_map_key(payload, "status") or
               :erlang.map_get("status", payload) in ~w(pending processing processed) do
      alias NewYou.Commerce.{FixtureRefund, PaystackRefundReceipt}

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
              paystack_processed_receipt_id: receipt_id,
              allocation: allocation,
              acknowledged_at: acknowledged_at
            }}
           when not is_nil(receipt_id) <-
             FixtureRefund
             |> Ash.Query.filter(reference == ^reference)
             |> Ash.read_one(authorize?: false),
           {:ok,
            %PaystackRefundReceipt{
              intent_id: ^intent_id,
              provider_refund_id: settled_provider_id,
              source: :reconciliation,
              status: :processed
            }} <-
             Ash.get(PaystackRefundReceipt, receipt_id, authorize?: false) do
        cond do
          settled_provider_id != provider_id -> {:ok, :contradictory_evidence}
          allocation == :excess or not is_nil(acknowledged_at) -> {:ok, :resolved}
          true -> {:ok, :owner_unresolved}
        end
      else
        _ ->
          if Map.get(window, :recheck_only),
            do: {:ok, :awaiting_source},
            else: recover_refund(reference, transaction_id, amount, currency)
      end
    end

    def apply(%{source: :paystack_list, feed: :refund, recheck_only: true}, _),
      do: {:ok, :awaiting_source}

    def apply(%{source: :paystack_list, feed: :refund}, %{
          payload: %{
            "reference" => reference,
            "transaction_id" => transaction_id,
            "amount_minor" => amount,
            "currency" => currency
          }
        }),
        do: recover_refund(reference, transaction_id, amount, currency)

    def apply(%{source: :paystack_list}, _observation),
      do: {:ok, :awaiting_source}

    defp recover_refund(reference, transaction_id, amount, currency) do
      result =
        PaystackRefundIntent
        |> Ash.Query.filter(
          reference == ^reference and transaction_id == ^transaction_id and
            amount_minor == ^amount and currency == ^currency and state == :unresolved
        )
        |> Ash.Query.filter(
          not is_nil(claim_id) and not is_nil(fixture_port) and reconcile_round < 6
        )
        |> Ash.read_one(authorize?: false)

      resume_refund_read(result)
    end

    defp resume_refund_read({:ok, %PaystackRefundIntent{reconcile_after: nil} = intent}) do
      case Ash.update(intent, %{}, action: :resume_discovered_read, authorize?: false) do
        {:ok, _} -> {:ok, :owner_unresolved}
        error -> error
      end
    end

    defp resume_refund_read({:ok, %PaystackRefundIntent{}}), do: {:ok, :owner_unresolved}
    defp resume_refund_read({:ok, nil}), do: {:ok, :awaiting_source}
    defp resume_refund_read(error), do: error

    # The caller still has to present the existing operation-specific
    # loopback Verify authorization. A List row alone confers none.
    def excess_recovery(%{
          payload: %{
            "in_window" => true,
            "outcome" => "succeeded",
            "contradictory" => false,
            "reference" => "excess-" <> _ = reference,
            "amount_minor" => amount
          }
        }) do
      PaystackExcessBinding
      |> Ash.Query.filter(reference == ^reference and not is_nil(initialize_operation_id))
      |> Ash.Query.load(primary_payment: :purchase)
      |> Ash.read_one(authorize?: false)
      |> case do
        {:ok, %{id: id, primary_payment: %{purchase: %{amount_minor: ^amount, currency: "ZAR"}}}} ->
          {:ok, id}

        _ ->
          :unavailable
      end
    end

    def excess_recovery(_), do: :unavailable

    defp payment_evidence_disposition(payment_id, receipt, reference, payload) do
      cond do
        receipt.reference != reference or
          Map.get(payload, "amount_minor", receipt.amount_minor) != receipt.amount_minor or
            Map.get(payload, "requested_amount", receipt.amount_minor) != receipt.amount_minor ->
          {:ok, :contradictory_evidence}

        payload["outcome"] == "pending" and not is_map_key(payload, "amount_minor") ->
          {:ok, :awaiting_source}

        true ->
          payment_disposition(payment_id)
      end
    end

    defp payment_disposition(payment_id) do
      case PaymentConsequence
           |> Ash.Query.filter(payment_id == ^payment_id and is_nil(fulfilled_at))
           |> Ash.exists(authorize?: false) do
        {:ok, true} -> {:ok, :owner_unresolved}
        {:ok, false} -> {:ok, :resolved}
        error -> error
      end
    end

    defp dispute_disposition(purchase_id, payment_id, payload, recheck_only?) do
      Ash.transact(Purchase, fn ->
        # The owner locks the purchase before changing evidence and the case.
        # Hold both locks through observation classification in the scanner transaction.
        purchase =
          Purchase
          |> Ash.Query.filter(id == ^purchase_id)
          |> Ash.Query.lock(:for_update)

        case Ash.read_one(purchase, authorize?: false) do
          {:ok, %Purchase{}} -> matching_dispute_receipt(payment_id, payload, recheck_only?)
          {:ok, nil} -> {:ok, :awaiting_source}
          error -> error
        end
      end)
      |> case do
        {:ok, result} -> result
        error -> error
      end
    end

    defp matching_dispute_receipt(payment_id, payload, recheck_only?) do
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

      receipts =
        Ash.Query.filter(
          PaystackDisputeReceipt,
          payment_id == ^payment_id and integration == :voelgoedwinkel and environment == :test and
            dispute_id == ^dispute_id
        )

      source =
        receipts
        |> Ash.Query.filter(state == :qualified)
        |> filter_dispute_source(transaction_id, reference, amount, currency)

      observation =
        source
        |> Ash.Query.filter(provider_status == ^status)
        |> filter_refund_amount(refund)
        |> filter_dispute_currency(dispute_currency)
        |> filter_resolution(payload["resolution"])

      current =
        Ash.Query.filter(
          source,
          provider_status == "resolved" and
            not is_nil(resolution) and resolution != "unknown" and
            refund_amount_minor == ^amount and dispute_currency == ^currency
        )

      pending = Ash.Query.filter(receipts, state == :pending)

      current_dispute_disposition(
        payment_id,
        dispute_id,
        status,
        observation,
        current,
        pending,
        recheck_only?
      )
    end

    defp current_dispute_disposition(
           payment_id,
           dispute_id,
           status,
           observation,
           terminal,
           pending,
           recheck_only?
         ) do
      query =
        PaystackDisputeCase
        |> Ash.Query.filter(payment_id == ^payment_id and dispute_id == ^dispute_id)
        |> Ash.Query.lock(:for_update)

      case Ash.read_one(query, authorize?: false) do
        {:ok, %PaystackDisputeCase{last_receipt_id: id} = current} when not is_nil(id) ->
          match_current_dispute(current, status, observation, terminal, pending)

        {:ok, nil} when not recheck_only? ->
          case PaystackDisputeReconciliation.admit_known(payment_id, dispute_id) do
            {:ok, _} -> {:ok, :owner_unresolved}
            _ -> {:ok, :awaiting_source}
          end

        {:ok, _} ->
          {:ok, :owner_unresolved}

        error ->
          error
      end
    end

    defp match_current_dispute(
           %{state: state, effect_version: version, acknowledged_version: version} = current,
           status,
           observation,
           terminal,
           pending
         )
         when state in [:contested, :restored, :lost] do
      with {:ok, false} <- Ash.exists(pending, authorize?: false),
           {:ok, true} <- matching_current_or_historical?(current, status, observation, terminal) do
        {:ok, :resolved}
      else
        {:ok, _} -> {:ok, :owner_unresolved}
        error -> error
      end
    end

    defp match_current_dispute(_, _, _, _, _), do: {:ok, :owner_unresolved}

    defp matching_current_or_historical?(%{state: :contested}, "resolved", _, _), do: {:ok, false}

    defp matching_current_or_historical?(
           %{state: state, last_receipt_id: id, reconcile_version: version},
           status,
           observation,
           terminal
         )
         when state in [:restored, :lost] and status != "resolved" do
      with {:ok, true} <- Ash.exists(Ash.Query.filter(terminal, id == ^id), authorize?: false) do
        observation
        |> Ash.Query.filter(applied_version < ^version and id != ^id)
        |> Ash.exists(authorize?: false)
      end
    end

    defp matching_current_or_historical?(%{last_receipt_id: id}, _, observation, _) do
      Ash.exists(Ash.Query.filter(observation, id == ^id), authorize?: false)
    end

    defp filter_resolution(query, nil), do: Ash.Query.filter(query, is_nil(resolution))
    defp filter_resolution(query, value), do: Ash.Query.filter(query, resolution == ^value)

    defp filter_dispute_source(query, transaction_id, reference, amount, currency) do
      Ash.Query.filter(
        query,
        transaction_id == ^transaction_id and reference == ^reference and
          transaction_amount_minor == ^amount and transaction_currency == ^currency
      )
    end

    defp recover_payment(%{
           "outcome" => "succeeded",
           "reference" => reference,
           "amount_minor" => amount,
           "currency" => currency
         }),
         do: schedule_payment_recovery(reference, amount, currency)

    defp recover_payment(_), do: {:ok, :awaiting_source}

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
