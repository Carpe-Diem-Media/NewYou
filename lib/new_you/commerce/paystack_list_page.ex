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
      page(Jason.decode(body), position)
    end

    def decode(_, _), do: {:error, :invalid_page}

    defp page(decoded, position) do
      page = position + 1

      with {:ok, %{"status" => true, "data" => rows, "meta" => metadata}} <- decoded,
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

    # A compatibility probe has no durable unresolved queue. A row the scanner
    # could quarantine (including an ID-only projection) cannot pass here.
    @doc false
    def compatibility(response, window) do
      case compatibility_page(response) do
        {:ok, rows, :terminal} when window.feed == :refund ->
          refund_counts(window, rows)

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

    defp compatibility_page(%Req.Response{status: 200, body: body}) when is_binary(body) do
      case Jason.decode(body, objects: :ordered_objects) do
        {:ok, object} -> page({:ok, unique_members(object)}, 0)
        {:error, _} -> {:error, :invalid_page}
      end
    catch
      :duplicate_member -> {:error, :invalid_page}
    end

    defp compatibility_page(response), do: decode(response, 0)

    # Preserve every member until uniqueness is checked, including nested refund identities.
    defp unique_members(%Jason.OrderedObject{values: pairs}) do
      object = Map.new(pairs, fn {key, value} -> {key, unique_members(value)} end)
      if map_size(object) != length(pairs), do: throw(:duplicate_member)
      object
    end

    defp unique_members(list) when is_list(list), do: Enum.map(list, &unique_members/1)
    defp unique_members(value), do: value

    defp refund_counts(window, rows) do
      refunds =
        for row <- rows,
            {:ok, %{in_window: true, status: _} = refund} <-
              [NewYou.Commerce.PaystackListRow.normalize(window, row)],
            do: refund

      count = length(rows)

      if length(Enum.uniq_by(refunds, & &1.provider_object_id)) == count and
           length(Enum.uniq_by(refunds, &String.downcase(&1.reference, :ascii))) == count do
        {:ok, Enum.frequencies_by(refunds, & &1.status)}
      else
        {:error, :invalid_page}
      end
    end

    defp compatible?(window, row) do
      case NewYou.Commerce.PaystackListRow.normalize(window, row) do
        {:ok, %{in_window: true, contradictory: false, outcome: :succeeded}} ->
          true

        {:ok, %{in_window: true, outcome: :reversed, contradictory: false, amount_minor: _}} ->
          row["channel"] == "card" and row["currency"] == "ZAR"

        _ ->
          false
      end
    end

    defp result([], _, _, _), do: {:empty, :terminal}
    defp result(rows, page, pages, _position) when page >= pages, do: {:ok, rows, :terminal}
    defp result(rows, _, _, position), do: {:ok, rows, position + 1}
  end
end
