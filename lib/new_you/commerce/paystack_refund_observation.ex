defmodule NewYou.Commerce.PaystackRefundObservation do
  @moduledoc false

  @outcomes %{
    "pending" => :pending,
    "processing" => :processing,
    "needs-attention" => :needs_attention,
    "failed" => :failed,
    "processed" => :processed
  }

  def fetch(response, expected) do
    case envelope(response) do
      {:ok, %{"data" => data}} -> qualify(data, expected)
      {:ok, _} -> {:unresolved, :unqualified_refund}
      error -> error
    end
  end

  def qualify(
        %{
          "id" => id,
          "reference" => reference,
          "transaction" => transaction,
          "domain" => "test",
          "currency" => "ZAR",
          "amount" => amount,
          "status" => status
        },
        %{reference: reference, transaction_id: source_id, amount_minor: amount, currency: "ZAR"}
      )
      when is_integer(amount) and amount > 0 and is_binary(reference) do
    with true <- Regex.match?(~r/\A[A-Za-z0-9_-]{8,64}\z/, reference),
         {:ok, ^source_id} <- transaction_id(transaction),
         {:ok, refund_id} <- identifier(id),
         {:ok, outcome} <- Map.fetch(@outcomes, status) do
      {:ok,
       %{
         provider_refund_id: refund_id,
         transaction_id: source_id,
         reference: reference,
         status: outcome,
         amount_minor: amount,
         currency: "ZAR"
       }}
    else
      _ -> {:unresolved, :unqualified_refund}
    end
  end

  def qualify(_, _), do: {:unresolved, :unqualified_refund}

  # The caller must finish paginating both filters before corroborating a refund.
  def reconcile(
        [reference_row],
        source_rows,
        fetched,
        %{reference: reference, transaction_id: source_id} = expected
      )
      when is_list(source_rows) do
    with true <- Enum.all?(source_rows, &source_row?(&1, source_id)),
         [source_row] <- Enum.filter(source_rows, &(&1["reference"] == reference)),
         {:ok, %{provider_refund_id: id}} <- qualify(reference_row, expected),
         {:ok, %{provider_refund_id: ^id}} <- qualify(source_row, expected),
         {:ok, %{provider_refund_id: ^id} = observation} <- fetch(fetched, expected) do
      {:ok, observation}
    else
      _ -> {:unresolved, :uncorroborated_refund}
    end
  end

  def reconcile(_, _, _, _), do: {:unresolved, :uncorroborated_refund}

  defp source_row?(%{"domain" => "test", "transaction" => transaction}, source_id),
    do: transaction_id(transaction) == {:ok, source_id}

  defp source_row?(_, _), do: false

  def page(response, page, per_page)
      when is_integer(page) and page > 0 and is_integer(per_page) and per_page > 0 do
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
      {:ok, rows, if(page < pages, do: page + 1)}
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
