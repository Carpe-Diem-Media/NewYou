if Mix.env() == :test do
  defmodule NewYou.Temperament.HistoryMetadata do
    @moduledoc """
    Bounded fixture-only neutral committed delivery metadata pagination.

    Inventory checks and exact source proofs use separate transactions. The
    final inventory/current-purpose observation does not claim a multi-source
    atomic snapshot. No cursor or retained Finance history grants access.
    """
    alias NewYou.{Identity, Repo}
    alias NewYou.Privacy.SyntheticSuppression
    alias NewYou.Temperament.{AssessmentDeliveryHistory, Attempts}
    require Ash.Query

    @denied {:error, :unavailable}
    @inventory_cap 128
    @page_cap 16
    @cursor_key :crypto.strong_rand_bytes(32)
    @inventory_fields [
      :id,
      :successful_at,
      :purchase_id,
      :right_id,
      :claim_id,
      :authority_receipt_digest
    ]

    def list(
          %{session_id: session, token: token} = credentials,
          %{limit: limit, cursor: cursor} = request
        )
        when map_size(request) == 2 and is_integer(limit) and limit in 1..@page_cap and
               is_binary(token) and byte_size(token) in 1..4096 do
      with false <- Repo.in_transaction?(),
           true <- uuid?(session),
           {:ok, decoded} <- decode_cursor(cursor),
           {:ok, %{owner: owner, rows: rows} = initial} <- inventory(credentials),
           binding <- keyed_digest({:session, owner, session}),
           digest <- keyed_digest({:inventory, rows}),
           {:ok, page, boundary, lookahead} <- page(rows, decoded, binding, digest, limit),
           :ok <- prove_sources(credentials, page, boundary, lookahead),
           {:ok, ^initial} <- inventory(credentials) do
        {:ok,
         %{
           deliveries: Enum.map(page, &projection/1),
           next_cursor: next_cursor(page, lookahead, binding, digest, limit)
         }}
      else
        _ -> @denied
      end
    end

    def list(_, _), do: @denied

    # Neither an inventory scan nor its Privacy/account locks survive into
    # ordered per-source delivery transactions. Only fixed metadata fields
    # are hydrated and an overflow is denied rather than truncated.
    defp inventory(credentials) do
      Repo.without_query_telemetry(fn ->
        Ash.transact(AssessmentDeliveryHistory, fn -> inventory_locked(credentials) end)
      end)
    end

    defp inventory_locked(credentials) do
      with {:ok, %{account_id: owner}} <- Identity.authorize_canonical_session(credentials),
           :allowed <- SyntheticSuppression.attempt_status_locked(owner),
           {:ok, records} <-
             AssessmentDeliveryHistory
             |> Ash.Query.filter(recipient_id == ^owner)
             |> Ash.Query.sort(successful_at: :desc, id: :desc)
             |> Ash.Query.select(@inventory_fields)
             |> Ash.Query.limit(@inventory_cap + 1)
             |> Ash.read(authorize?: false),
           :ok <- inventory_bound(records),
           {:ok, %{account_id: ^owner}} <- Identity.authorize_canonical_session(credentials),
           :allowed <- SyntheticSuppression.attempt_status_locked(owner) do
        %{owner: owner, rows: Enum.map(records, &Map.take(&1, @inventory_fields))}
      else
        _ -> @denied
      end
    end

    @doc false
    # Pure bounded sentinel check; supplies no ownership or access authority.
    # Called after the actual SQL limit, and exercised at the exact 128/129 cut.
    def inventory_bound(records) when is_list(records) do
      if length(Enum.take(records, @inventory_cap + 1)) <= @inventory_cap,
        do: :ok,
        else: @denied
    end

    def inventory_bound(_), do: @denied

    defp page(rows, nil, _binding, _digest, limit), do: split(rows, nil, limit)

    defp page(rows, [1, binding, digest, id, time, limit], binding, digest, limit) do
      case Enum.split_while(rows, fn row -> row.id != id end) do
        {_, [boundary | [_ | _] = remaining]} ->
          if DateTime.to_iso8601(boundary.successful_at) == time,
            do: split(remaining, boundary, limit),
            else: @denied

        _ ->
          @denied
      end
    end

    defp page(_, _, _, _, _), do: @denied

    defp split(rows, boundary, limit) do
      {page, remaining} = Enum.split(rows, limit)
      {:ok, page, boundary, List.first(remaining)}
    end

    # Proof is per selected page, lookahead and previous boundary. A denied
    # source stops the whole page; we never drop it or emit a partial cursor.
    # Sources beyond this bounded window are not represented as authorized.
    defp prove_sources(credentials, page, boundary, lookahead) do
      [boundary | page ++ [lookahead]]
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce_while(:ok, fn record, :ok ->
        expected = projection(record)

        case Attempts.read_neutral_delivery_metadata(credentials, record.id) do
          {:ok, ^expected} -> {:cont, :ok}
          _ -> {:halt, @denied}
        end
      end)
    end

    defp projection(row), do: %{delivery_ref: row.id, successful_at: row.successful_at}

    defp next_cursor(_page, nil, _binding, _digest, _limit), do: nil

    defp next_cursor(page, _lookahead, binding, digest, limit) do
      row = List.last(page)
      descriptor = [1, binding, digest, row.id, DateTime.to_iso8601(row.successful_at), limit]
      payload = Jason.encode!(descriptor)

      Base.url_encode64(payload, padding: false) <>
        "." <> Base.url_encode64(mac("cursor", payload), padding: false)
    end

    # Closed bounded JSON list, no ETF input or raw account/session IDs.
    # The keyed binding and inventory digest reveal no private identifiers.
    # A new compilation invalidates old fixture cursors; restart from nil.
    defp decode_cursor(nil), do: {:ok, nil}

    defp decode_cursor(cursor) when is_binary(cursor) and byte_size(cursor) in 1..512 do
      with true <- String.valid?(cursor),
           [body, signature] <- String.split(cursor, ".", parts: 2),
           {:ok, payload} <- Base.url_decode64(body, padding: false),
           true <- byte_size(payload) <= 384,
           ^body <- Base.url_encode64(payload, padding: false),
           {:ok, mac} <- Base.url_decode64(signature, padding: false),
           true <- byte_size(mac) == 32,
           ^signature <- Base.url_encode64(mac, padding: false),
           {:ok, [1, binding, digest, id, time, limit] = descriptor} <- Jason.decode(payload),
           true <- hex?(binding) and hex?(digest) and uuid?(id) and valid_time?(time),
           true <- is_integer(limit) and limit in 1..@page_cap,
           ^payload <- Jason.encode!(descriptor),
           true <- :crypto.hash_equals(mac, mac("cursor", payload)) do
        {:ok, descriptor}
      else
        _ -> @denied
      end
    end

    defp decode_cursor(_), do: @denied

    defp valid_time?(time) when is_binary(time) and byte_size(time) in 20..32 do
      case DateTime.from_iso8601(time) do
        {:ok, at, 0} -> DateTime.to_iso8601(at) == time
        _ -> false
      end
    end

    defp valid_time?(_), do: false

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

    defp hex?(value),
      do:
        is_binary(value) and byte_size(value) == 64 and String.match?(value, ~r/\A[a-f0-9]{64}\z/)

    defp keyed_digest(value),
      do:
        Base.encode16(mac("binding", :erlang.term_to_binary(value, [:deterministic])),
          case: :lower
        )

    defp mac(scope, value), do: :crypto.mac(:hmac, :sha256, @cursor_key, [scope, 0, value])
  end
end
