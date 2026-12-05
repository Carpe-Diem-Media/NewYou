if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackCampaignTransport do
    @moduledoc """
    Reserves the exact campaign exchange before the pinned Req Finch adapter.

    The private ledger is fixed to the approved allocation. Reservations are
    exclusive files, synced before I/O, and never refunded after interruption
    or a missing response. This limits the campaign and does not authorize a
    Commerce operation or an external provider call.
    """

    import Bitwise

    @origin %URI{scheme: "https", host: "api.paystack.co", port: 443}
    @rounds [:scheduled, :manual]
    @unavailable {:error, :campaign_budget_unavailable}

    @doc false
    def attach(request, operation) do
      case campaign_binding() do
        nil -> request
        binding -> attach(request, operation, binding, @origin)
      end
    end

    @doc false
    if Mix.env() == :dev do
      def attach_dispute_read(request, round) when round in 1..6 do
        id = request.url.path |> String.split("/") |> List.last()

        case {NewYou.Commerce.PaystackTestIntegration.dispute_read_authorized?(id, round),
              campaign_binding()} do
          {true, binding} when not is_nil(binding) ->
            {:ok, attach(request, {:dispute_read, round}, binding, @origin)}

          _ ->
            @unavailable
        end
      end
    end

    if Mix.env() == :test do
      def attach_dispute_read(_, _), do: @unavailable
    end

    defp attach(request, operation, binding, origin) do
      request
      |> Req.Request.put_private(__MODULE__, {operation, binding, origin})
      |> Map.replace!(:adapter, __MODULE__)
    end

    if Mix.env() == :test do
      @doc false
      def attach_loopback(
            request,
            operation,
            binding,
            %URI{scheme: "https", host: "127.0.0.1"} = origin
          ) do
        attach(request, operation, binding, origin)
      end
    end

    @doc false
    def run(request) do
      with {operation, binding, origin} <- Req.Request.get_private(request, __MODULE__),
           true <- same_origin?(request.url, origin),
           true <- guarded_options?(request.options, origin),
           {:ok, slot, preceding} <- exchange_slot(request, operation),
           true <- legacy_get_allowed?(request, operation, binding),
           :ok <- reserve(binding, slot, preceding),
           true <- NewYou.Commerce.PaystackTestIntegration.transport_observers_safe?() do
        # Consume this request only once. Any Req response/error step that
        # re-enters the adapter must get a new reservation and will be denied.
        result = Req.Finch.run(request)
        if operation == :refund_create, do: reserve(binding, "refund_create_finished", [slot])
        result
      else
        _ -> {request, %Req.TransportError{reason: :campaign_budget_unavailable}}
      end
    end

    # A ledger created by the earlier recovery implementation has no parked
    # legacy capacity. Keep its historical receipts and deny further legacy GETs.
    defp legacy_get_allowed?(%{method: :get}, operation, %{ledger_directory: path})
         when is_atom(operation) do
      case current_uid() do
        {:ok, uid} ->
          not reserved?(path, "settlement_recovery", uid) or
            reserved?(path, "settlement_recovery_ready", uid)

        :error ->
          false
      end
    end

    defp legacy_get_allowed?(_, _, _), do: true

    @doc "Admits at most one invocation of the named reconciliation round in a campaign."
    def open_round(round, binding \\ campaign_binding()) when round in @rounds do
      if binding do
        predecessor =
          if round == :scheduled, do: "refund_create_finished", else: "scheduled_finished"

        reserve(binding, Atom.to_string(round), [predecessor])
      else
        :ok
      end
    end

    @doc false
    def open_settlement_recovery(binding \\ campaign_binding())

    def open_settlement_recovery(%{ledger_directory: path} = binding) do
      with {:ok, entries} <- File.ls(path),
           [_, _, _] = slots <- Enum.take(legacy_get_slots() -- entries, 3),
           :ok <- reserve(binding, "settlement_recovery", ["scheduled_finished", "manual_fetch"]),
           :ok <- reserve_recovery_capacity(binding, slots) do
        reserve(binding, "settlement_recovery_ready", slots)
      else
        _ -> @unavailable
      end
    end

    def open_settlement_recovery(_), do: @unavailable

    defp legacy_get_slots do
      # Park late pages first so remaining legacy chains can still be used.
      pages =
        for page <- 3..1//-1,
            round <- @rounds,
            filter <- ["reference", "transaction"],
            do: "#{round}_#{filter}_#{page}"

      pages ++ ~w(scheduled_fetch manual_fetch primary_verify secondary_verify)
    end

    # A recovery GET replaces an unused legacy slot. The same exclusive create
    # arbitrates against in-flight legacy calls. A collision leaves the round
    # spent without enabling recovery; any parked capacity remains reserved.
    defp reserve_recovery_capacity(binding, slots) do
      Enum.reduce_while(slots, :ok, fn slot, :ok ->
        case reserve(binding, slot, ["settlement_recovery"]) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    @doc false
    def scheduled_ready?(binding \\ campaign_binding()) do
      case binding do
        nil ->
          true

        %{ledger_directory: path} ->
          case current_uid() do
            {:ok, uid} -> reserved?(path, "refund_create_finished", uid)
            :error -> false
          end
      end
    end

    @doc false
    def scheduled_disposition(binding \\ campaign_binding())

    def scheduled_disposition(%{ledger_directory: path}) do
      case current_uid() do
        {:ok, uid} ->
          cond do
            reserved?(path, "scheduled_finished", uid) -> :finished
            reserved?(path, "scheduled", uid) -> :started
            true -> :not_started
          end

        :error ->
          :unavailable
      end
    end

    def scheduled_disposition(_), do: :unavailable

    @doc false
    def scheduled_exchange_count(binding \\ campaign_binding())

    def scheduled_exchange_count(%{ledger_directory: path}) do
      with {:ok, uid} <- current_uid() do
        list_slots =
          for kind <- ["reference", "transaction"], page <- 1..3, do: "scheduled_#{kind}_#{page}"

        {:ok, Enum.count(["scheduled_fetch" | list_slots], &reserved?(path, &1, uid))}
      end
    end

    def scheduled_exchange_count(_), do: :error

    @doc false
    def finish_scheduled(binding \\ campaign_binding()) do
      if binding, do: reserve(binding, "scheduled_finished", ["scheduled"]), else: :ok
    end

    @doc """
    Reserves one release of an initialized source's hosted checkout capability.

    The hosted browser is outside Req. The operator must complete it once and
    must not submit again after an uncertain outcome.
    """
    def reserve_hosted_completion(source, binding \\ campaign_binding())
        when source in [:primary, :secondary] do
      if binding do
        name = Atom.to_string(source)
        reserve(binding, "hosted_" <> name, [name <> "_initialize"])
      else
        :ok
      end
    end

    defp campaign_binding do
      case Application.get_env(:new_you, :campaign_binding) do
        nil -> nil
        binding -> Map.take(binding, [:expires_at, :ledger_directory])
      end
    end

    defp same_origin?(url, origin) do
      Map.take(url, [:scheme, :host, :port]) == Map.take(origin, [:scheme, :host, :port]) and
        is_nil(url.userinfo) and is_nil(url.fragment)
    end

    defp guarded_options?(%{retry: false, redirect: false, finch: pool} = options, origin)
         when is_list(pool) do
      Enum.sort(Keyword.keys(pool)) == [:conn_opts, :protocols] and
        pool[:protocols] == [:http1] and direct_tls?(pool[:conn_opts], origin) and
        Enum.all?(
          [:connect_options, :finch_request, :finch_private, :unix_socket],
          &is_nil(options[&1])
        )
    end

    defp guarded_options?(_, _), do: false

    defp direct_tls?(options, origin) when is_list(options) do
      Enum.sort(Keyword.keys(options)) == [:ssl_key_log_file, :transport_opts] and
        verify_peer_options?(options[:transport_opts], origin) and
        options[:ssl_key_log_file] == ""
    end

    defp direct_tls?(_, _), do: false

    defp verify_peer_options?(options, %URI{host: "api.paystack.co"}) when is_list(options) do
      Enum.sort(Keyword.keys(options)) == [:timeout, :verify] and
        options[:verify] == :verify_peer
    end

    if Mix.env() == :test do
      defp verify_peer_options?(options, %URI{host: "127.0.0.1"}) when is_list(options),
        do: options[:verify] == :verify_peer
    end

    defp verify_peer_options?(_, _), do: false

    defp exchange_slot(%{method: :post, url: %{path: "/transaction/initialize", query: nil}}, op)
         when op in [:primary_initialize, :secondary_initialize] do
      predecessor = if op == :secondary_initialize, do: ["primary_verify"], else: []
      {:ok, Atom.to_string(op), predecessor}
    end

    defp exchange_slot(
           %{method: :get, url: %{path: "/transaction/verify/" <> ref, query: nil}},
           op
         )
         when op in [:primary_verify, :secondary_verify] do
      case op do
        :primary_verify -> verify_slot(ref, op, ~r/\A[0-9a-f]{32}\z/, "hosted_primary")
        :secondary_verify -> verify_slot(ref, op, ~r/\Aexcess-[0-9a-f]{32}\z/, "hosted_secondary")
      end
    end

    defp exchange_slot(
           %{method: :get, url: %{path: "/dispute/" <> id, query: nil}},
           {:dispute_read, round}
         )
         when round in 1..6 do
      if id =~ ~r/\A[1-9][0-9]{0,19}\z/ do
        {:ok, "dispute_read_#{round}", []}
      else
        @unavailable
      end
    end

    defp exchange_slot(%{method: :post, url: %{path: "/refund", query: nil}}, :refund_create),
      do: {:ok, "refund_create", ["secondary_verify"]}

    defp exchange_slot(%{method: :get, url: %{path: "/refund", query: query}}, round)
         when round in @rounds and is_binary(query) do
      case query |> URI.query_decoder() |> Enum.to_list() do
        [_, _, _] = pairs -> refund_list_slot(Map.new(pairs), Atom.to_string(round))
        _ -> @unavailable
      end
    end

    defp exchange_slot(%{method: :get, url: %{path: "/refund/" <> id, query: nil}}, round)
         when round in @rounds do
      prefix = Atom.to_string(round)

      if id =~ ~r/\A[1-9][0-9]{0,19}\z/ do
        {:ok, prefix <> "_fetch", [prefix <> "_reference_1", prefix <> "_transaction_1"]}
      end
    end

    defp exchange_slot(
           %{method: :get, url: %{path: "/refund", query: query}},
           {:settlement_recovery, reference, transaction, _}
         )
         when is_binary(query) do
      case Enum.sort(URI.query_decoder(query)) do
        [{"page", "1"}, {"perPage", "10"}, {"reference", ^reference}] ->
          {:ok, "settlement_recovery_reference", ["settlement_recovery_ready"]}

        [{"page", "1"}, {"perPage", "10"}, {"transaction", ^transaction}] ->
          {:ok, "settlement_recovery_transaction", ["settlement_recovery_ready"]}

        _ ->
          @unavailable
      end
    end

    defp exchange_slot(
           %{method: :get, url: %{path: path, query: nil}},
           {:settlement_recovery, _, _, refund_id}
         )
         when path == "/refund/" <> refund_id do
      {:ok, "settlement_recovery_fetch",
       ["settlement_recovery_reference", "settlement_recovery_transaction"]}
    end

    defp exchange_slot(_, _), do: @unavailable

    defp verify_slot(reference, op, pattern, predecessor) do
      if reference =~ pattern, do: {:ok, Atom.to_string(op), [predecessor]}
    end

    defp refund_list_slot(%{"perPage" => "10", "page" => page} = params, prefix)
         when map_size(params) == 3 and page in ["1", "2", "3"] do
      case Map.drop(params, ["page", "perPage"]) do
        %{"reference" => value} ->
          list_slot(value, ~r/\A[0-9a-f]{32}\z/, prefix, "reference", page)

        %{"transaction" => value} ->
          list_slot(value, ~r/\A[1-9][0-9]{0,19}\z/, prefix, "transaction", page)

        _ ->
          @unavailable
      end
    end

    defp refund_list_slot(_, _), do: @unavailable

    defp list_slot(value, pattern, prefix, filter, page) do
      if value =~ pattern do
        stem = prefix <> "_" <> filter <> "_"

        preceding =
          if page == "1",
            do: [prefix],
            else: [stem <> Integer.to_string(String.to_integer(page) - 1)]

        {:ok, stem <> page, preceding}
      end
    end

    defp reserve(%{expires_at: expiry, ledger_directory: path}, slot, preceding) do
      with true <- expiry > System.system_time(:second),
           {:ok, uid} <- current_uid(),
           true <- private_directory?(Path.dirname(path), uid),
           true <- private_directory?(path, uid),
           true <- Enum.all?(preceding, &reserved?(path, &1, uid)),
           :ok <- create_reservation(path, slot),
           true <- expiry > System.system_time(:second) do
        :ok
      else
        _ -> @unavailable
      end
    end

    defp reserve(_, _, _), do: @unavailable

    defp current_uid do
      with {uid, 0} <- System.cmd("id", ["-u"]),
           {uid, ""} <- Integer.parse(String.trim(uid)) do
        {:ok, uid}
      else
        _ -> :error
      end
    end

    defp private_directory?(path, uid) do
      case File.lstat(path) do
        {:ok, %File.Stat{uid: ^uid, type: :directory, mode: mode}} -> (mode &&& 0o7777) == 0o700
        _ -> false
      end
    end

    defp reserved?(path, slot, uid) do
      case File.lstat(Path.join(path, slot)) do
        {:ok, %File.Stat{uid: ^uid, type: :regular, links: 1, mode: mode, size: size}} ->
          (mode &&& 0o7777) == 0o600 and size > 0

        _ ->
          false
      end
    end

    # The directory is derived from the approved record and allocation. Slot
    # names are fixed by the route, operation and bounded page number.
    # sobelow_skip ["Traversal.FileModule"]
    defp create_reservation(path, slot) do
      file_path = Path.join(path, slot)

      with {:ok, :ok} <-
             File.open(
               file_path,
               [:write, :binary, :exclusive],
               &write_reservation(&1, file_path)
             ),
           {:ok, dir} <- :file.open(String.to_charlist(path), [:read, :raw, :directory]) do
        try do
          :file.sync(dir)
        after
          :file.close(dir)
        end
      end
    end

    # This is the same fixed slot the caller just opened exclusively inside
    # the approved, UID-owned private ledger directory.
    # sobelow_skip ["Traversal.FileModule"]
    defp write_reservation(file, file_path) do
      with :ok <- File.chmod(file_path, 0o600),
           :ok <- IO.binwrite(file, DateTime.to_iso8601(DateTime.utc_now()) <> "\n"),
           do: :file.sync(file)
    end
  end
end
