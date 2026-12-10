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
        if rows == [],
          do: {:empty, :terminal},
          else: {:ok, rows, if(page >= pages, do: :terminal, else: position + 1)}
      else
        _ -> {:error, :invalid_page}
      end
    end

    def decode(_, _), do: {:error, :invalid_page}
  end
end
