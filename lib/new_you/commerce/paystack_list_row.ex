if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackListRow do
    @moduledoc false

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
  end
end
