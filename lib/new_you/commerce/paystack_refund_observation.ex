if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackRefundObservation do
    @moduledoc false

    alias NewYou.Commerce.PaystackPaymentObservation

    @event_limit 8_192
    @outcomes %{
      "pending" => :pending,
      "processing" => :processing,
      "needs-attention" => :needs_attention,
      "failed" => :failed,
      "processed" => :processed
    }

    def signed(raw, headers, {:v1, secrets} = mode, now, expected)
        when is_binary(raw) and byte_size(raw) <= @event_limit and is_list(secrets) and
               is_integer(now) do
      if PaystackPaymentObservation.authenticated?(raw, headers, [], mode, now) do
        case Jason.decode(raw) do
          {:ok, %{"event" => "refund." <> status, "data" => %{"status" => status} = data}} ->
            qualify(data, expected)

          _ ->
            {:unresolved, :event_status_mismatch}
        end
      else
        {:error, :unauthenticated}
      end
    end

    def signed(_, _, _, _, _), do: {:error, :unauthenticated}

    def fetch(response, expected) do
      case envelope(response) do
        {:ok, %{"data" => data}} -> qualify(data, expected)
        {:ok, _} -> {:unresolved, :unqualified_refund}
        error -> error
      end
    end

    def qualify(data, expected) do
      with {:ok, observation} <- qualify_source(data, expected),
           {:ok, outcome} <- Map.fetch(@outcomes, data["status"]) do
        {:ok, Map.put(observation, :status, outcome)}
      else
        _ -> {:unresolved, :unqualified_refund}
      end
    end

    defp qualify_source(
           %{
             "id" => id,
             "reference" => reference,
             "transaction" => transaction,
             "domain" => "test",
             "currency" => "ZAR",
             "amount" => amount,
             "status" => _status
           },
           %{
             reference: reference,
             transaction_id: source_id,
             amount_minor: amount,
             currency: "ZAR"
           }
         )
         when is_integer(amount) and amount > 0 and is_binary(reference) do
      with true <- Regex.match?(~r/\A[A-Za-z0-9_-]{8,64}\z/, reference),
           {:ok, ^source_id} <- transaction_id(transaction),
           {:ok, refund_id} <- identifier(id) do
        {:ok,
         %{
           provider_refund_id: refund_id,
           transaction_id: source_id,
           reference: reference,
           amount_minor: amount,
           currency: "ZAR"
         }}
      else
        _ -> {:unresolved, :unqualified_refund}
      end
    end

    defp qualify_source(_, _), do: {:unresolved, :unqualified_refund}

    # Signed refund events identify the originating payment by its merchant
    # transaction reference. List and Fetch still require a numeric transaction.
    # Without a corroborated refund ID, the signed receipt is evidence only.
    # Reconciliation compares it under the intent lock before settling.
    def qualify_webhook(
          %{
            "transaction_reference" => transaction_reference,
            "integration" => integration,
            "id" => id
          } = data,
          %{
            transaction_reference: transaction_reference,
            provider_integration: integration,
            provider_refund_id: refund_id,
            transaction_id: transaction_id
          } = expected
        )
        when is_binary(transaction_reference) and is_integer(integration) and integration > 0 do
      with {:ok, signed_id} <- identifier(id),
           true <- not Map.has_key?(data, "transaction"),
           {:ok, observation} <-
             qualify_source(Map.put(data, "transaction", transaction_id), expected),
           status when is_binary(status) and byte_size(status) > 0 <- data["status"] do
        classify_webhook_status(status, observation, signed_id, refund_id)
      else
        _ -> {:unresolved, :unqualified_refund}
      end
    end

    def qualify_webhook(_, _), do: {:unresolved, :unqualified_refund}

    defp classify_webhook_status(status, observation, signed_id, refund_id) do
      case Map.fetch(@outcomes, status) do
        {:ok, outcome} when is_nil(refund_id) or refund_id == signed_id ->
          {:ok, Map.put(observation, :status, outcome)}

        {:ok, _} ->
          {:unresolved, :unqualified_refund}

        :error when not is_nil(refund_id) and refund_id != signed_id ->
          {:unresolved, {:unknown_conflicting_id, %{provider_refund_id: signed_id}}}

        :error ->
          {:unresolved, {:unknown_status, %{provider_refund_id: signed_id}}}
      end
    end

    def reconcile(reference_rows, source_rows, fetched, expected) do
      reconcile_with_fetch(reference_rows, source_rows, expected, fn _ -> fetched end)
    end

    # A numeric Fetch is scoped by both complete Lists before performing I/O.
    def reconcile_with_fetch(
          [reference_row],
          source_rows,
          %{reference: reference, transaction_id: source_id} = expected,
          fetch_refund
        )
        when is_list(source_rows) do
      with true <- Enum.all?(source_rows, &source_row?(&1, source_id)),
           {:ok, _, _} <- collect_identities(source_rows, MapSet.new(), MapSet.new()),
           [source_row] <- Enum.filter(source_rows, &(&1["reference"] == reference)),
           {:ok, %{provider_refund_id: id, status: reference_status}} <-
             qualify(reference_row, expected),
           {:ok, %{provider_refund_id: ^id, status: source_status}} <-
             qualify(source_row, expected),
           true <- consistent_progress?(reference_status, source_status),
           {:ok, %{provider_refund_id: ^id, status: fetched_status} = observation} <-
             fetch(fetch_refund.(id), expected),
           true <- consistent_progress?(source_status, fetched_status) do
        {:ok, observation}
      else
        _ -> {:unresolved, :uncorroborated_refund}
      end
    end

    def reconcile_with_fetch(_, _, _, _), do: {:unresolved, :uncorroborated_refund}

    defp source_row?(%{"domain" => "test", "transaction" => transaction}, source_id),
      do: transaction_id(transaction) == {:ok, source_id}

    defp source_row?(_, _), do: false

    defp consistent_progress?(earlier, later) when earlier in [:failed, :processed],
      do: earlier == later

    defp consistent_progress?(_, _), do: true

    def collect(read_page, per_page, max_pages)
        when is_function(read_page, 1) and per_page in 1..50 and
               is_integer(max_pages) and max_pages > 0 do
      collect_pages(read_page, per_page, max_pages, 1, nil, {[], MapSet.new(), MapSet.new()})
    end

    defp collect_pages(read, per_page, max_pages, page, total, {chunks, ids, references}) do
      with {:ok, rows, next, observed_total, pages} <- page_data(read.(page), page, per_page),
           true <- is_nil(total) or total == observed_total,
           :ok <- within_limit(pages, max_pages),
           {:ok, ids, references} <- collect_identities(rows, ids, references) do
        chunks = [rows | chunks]

        case next do
          nil ->
            {:ok, chunks |> Enum.reverse() |> Enum.concat()}

          next ->
            collect_pages(
              read,
              per_page,
              max_pages,
              next,
              observed_total,
              {chunks, ids, references}
            )
        end
      else
        false -> {:unresolved, :pagination_changed}
        {:unresolved, _} = error -> error
      end
    end

    defp within_limit(pages, limit) when pages <= limit, do: :ok
    defp within_limit(_, _), do: {:unresolved, :collection_limit}

    defp collect_identities(rows, ids, references) do
      Enum.reduce_while(rows, {:ok, ids, references}, fn
        %{"id" => id, "reference" => reference}, {:ok, ids, references}
        when is_binary(reference) ->
          folded = String.downcase(reference, :ascii)

          with {:ok, id} <- identifier(id),
               true <- Regex.match?(~r/\A[A-Za-z0-9_-]{8,64}\z/, reference),
               false <- MapSet.member?(ids, id) or MapSet.member?(references, folded) do
            {:cont, {:ok, MapSet.put(ids, id), MapSet.put(references, folded)}}
          else
            _ -> {:halt, {:unresolved, :contradictory_identity}}
          end

        _, _ ->
          {:halt, {:unresolved, :contradictory_identity}}
      end)
    end

    def page(response, page, per_page)
        when is_integer(page) and page > 0 and is_integer(per_page) and per_page > 0 do
      with {:ok, rows, next, _, _} <- page_data(response, page, per_page),
           do: {:ok, rows, next}
    end

    defp page_data(response, page, per_page) do
      with {:ok,
            %{
              "data" => rows,
              "meta" => %{
                "page" => ^page,
                "perPage" => ^per_page,
                "total" => total,
                "pageCount" => pages
              }
            }} <- envelope(response),
           true <- is_list(rows) and is_integer(total) and total >= 0,
           true <- pages === div(total + per_page - 1, per_page),
           true <- page <= max(pages, 1),
           true <- length(rows) == min(per_page, total - (page - 1) * per_page) do
        {:ok, rows, if(page < pages, do: page + 1), total, pages}
      else
        {:unresolved, _} = error -> error
        _ -> {:unresolved, :invalid_page}
      end
    end

    defp envelope(%Req.Response{status: status, body: body}) when is_binary(body) do
      case Jason.decode(body) do
        {:ok, %{"status" => true} = data} when status in [200, 201, 202] ->
          {:ok, data}

        {:ok,
         %{"status" => false, "message" => "A refund for this transaction is already in progress"}}
        when status == 403 ->
          {:unresolved, :refund_in_progress}

        {:ok, %{"status" => false, "message" => "A refund with reference " <> detail}}
        when status == 409 ->
          if String.ends_with?(detail, " already exists"),
            do: {:unresolved, :duplicate_reference},
            else: {:unresolved, :unrecognized_response}

        _ ->
          {:unresolved, :unrecognized_response}
      end
    end

    defp envelope(%Req.Response{body: :oversized}), do: {:unresolved, :oversized_response}
    defp envelope(_), do: {:unresolved, :transport_error}

    defp transaction_id(%{"id" => id}), do: identifier(id)
    defp transaction_id(id), do: identifier(id)

    defp identifier(id) when is_integer(id) and id > 0 and id <= 18_446_744_073_709_551_615,
      do: {:ok, Integer.to_string(id)}

    defp identifier(id) when is_binary(id) and byte_size(id) in 1..20 do
      case Integer.parse(id) do
        {value, ""} ->
          case identifier(value) do
            {:ok, ^id} = result -> result
            _ -> :error
          end

        _ ->
          :error
      end
    end

    defp identifier(_), do: :error
  end
end
