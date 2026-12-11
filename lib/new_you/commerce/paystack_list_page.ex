if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackListPage do
    @moduledoc false

    @page_size 20

    if Mix.env() == :test do
      @doc false
      def fetch(feed, from_at, until_at, position, listener) do
        with %Req.Request{} = request <-
               NewYou.Commerce.PaystackCheckout.build_list_page(
                 feed,
                 from_at,
                 until_at,
                 position,
                 listener
               ),
             {_, %Req.Response{} = response} <- Req.Request.run_request(request) do
          decode(response, position)
        else
          _ -> {:error, :unavailable}
        end
      end
    end

    @doc false
    def decode(%Req.Response{status: 429} = response, position)
        when is_integer(position) and position >= 0 do
      seconds =
        NewYou.Commerce.PaystackPaymentObservation.verify_retry_delay(
          response,
          DateTime.utc_now()
        )

      {:rate_limited, seconds}
    end

    def decode(%Req.Response{status: 200, body: body}, position)
        when is_binary(body) and is_integer(position) and position >= 0 do
      page = position + 1

      with {:ok, %{"status" => true, "data" => rows, "meta" => metadata}} <- Jason.decode(body),
           %{"page" => ^page, "perPage" => @page_size, "total" => total, "pageCount" => pages} <-
             metadata,
           true <- is_integer(total) and total >= 0 and is_integer(pages),
           true <- pages == div(total + @page_size - 1, @page_size) and page <= max(pages, 1),
           true <-
             is_list(rows) and length(rows) == min(@page_size, total - position * @page_size) do
        result(rows, page, pages, position)
      else
        _ -> {:error, :invalid_page}
      end
    end

    def decode(_, _), do: {:error, :invalid_page}

    # A compatibility probe has no durable unresolved queue. A row the scanner
    # could quarantine (including an ID-only projection) cannot pass here.
    @doc false
    def compatibility(response, window) do
      case decode(response, 0) do
        {:ok, rows, :terminal} ->
          if Enum.all?(rows, &compatible?(window, &1)),
            do: {:ok, length(rows)},
            else: {:error, :invalid_page}

        {:rate_limited, _} = limited ->
          limited

        _ ->
          {:error, :invalid_page}
      end
    end

    defp compatible?(window, row) do
      case NewYou.Commerce.PaystackListRow.normalize(window, row) do
        {:ok, %{in_window: true, contradictory: false, outcome: :succeeded}} ->
          true

        {:ok, %{in_window: true, outcome: :reversed, contradictory: false, amount_minor: _}} ->
          row["channel"] == "card" and row["currency"] == "ZAR"

        {:ok, %{in_window: true, status: :processed}} ->
          true

        _ ->
          false
      end
    end

    defp result([], _, _, _), do: {:empty, :terminal}
    defp result(rows, page, pages, _position) when page >= pages, do: {:ok, rows, :terminal}
    defp result(rows, _, _, position), do: {:ok, rows, position + 1}
  end
end
