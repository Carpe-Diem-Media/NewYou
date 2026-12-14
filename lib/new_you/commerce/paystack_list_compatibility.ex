if Mix.env() == :dev do
  defmodule NewYou.Commerce.PaystackListCompatibility do
    @moduledoc """
    Commerce's manual, single-page compatibility observation for Voelgoedwinkel TEST.

    The operator independently pins the exact WELL-176 approval file in the
    current private campaign ledger. Its account/grant and synthetic-window
    attestations are preflight evidence. No scanner or owner action consumes
    the returned counts. An interrupted reservation is permanently spent.

    The fixed files are `list-payment.json` and `list-refund.json`. The
    trusted operator supplies `NEWYOU_LIST_APPROVAL_SHA256` for one approved
    file at a time. Revoke by removing the pin or file. The approval records
    the WELL-176 comment UUID, allocation and absolute ledger path, expiry
    (Unix seconds), exact request, TEST integration, grants and SHA-256
    digests of the independently verified account evidence, eligible dataset
    and dedicated read key. Only the operator can establish those external
    facts. Never derive the trusted pin from unverified input at runtime.
    """

    alias NewYou.Commerce.{
      PaystackCampaignTransport,
      PaystackCheckout,
      PaystackListPage,
      PaystackTestIntegration,
      PaystackVerifyGate
    }

    @windows %{
      payment: {"/transaction", ~U[2026-12-03 18:00:32Z], ~U[2026-12-03 18:00:34Z]},
      refund: {"/refund", ~U[2026-12-03 18:02:40Z], ~U[2026-12-03 18:15:33Z]}
    }
    @denied {:error, :unavailable}

    @doc """
    Observe one separately approved TEST List page. Returns a payment row
    count, refund counts by qualified status, or a bounded failure.
    Never retries, follows redirects or advances a scan.
    """
    @spec observe(:payment | :refund) ::
            {:ok, pos_integer() | %{optional(atom()) => pos_integer()}}
            | {:error, :unavailable | :invalid_page | :rate_limited}
    def observe(feed) when is_map_key(@windows, feed) do
      {path, first, last} = Map.fetch!(@windows, feed)

      query =
        URI.encode_query(
          page: 1,
          perPage: 20,
          from: DateTime.to_iso8601(first),
          to: DateTime.to_iso8601(last)
        )

      url = "https://api.paystack.co" <> path <> "?" <> query
      window = %{source: :paystack_list, feed: feed, from_at: first, until_at: last}

      with false <- Ash.DataLayer.in_transaction?(PaystackVerifyGate),
           {:ok, approval} <- authorize(feed, url),
           {:ok, gate} <- PaystackVerifyGate.acquire(:voelgoedwinkel_test_list),
           true <- PaystackVerifyGate.ready?(gate) do
        result = exchange(approval, window, url, gate)
        finish(gate, result)
      else
        _ -> @denied
      end
    rescue
      _ -> @denied
    catch
      :exit, _ -> @denied
    end

    def observe(_), do: @denied

    defp exchange(%{binding: binding, key: key} = approval, window, url, gate) do
      {options, _} =
        PaystackCheckout.transport_options([transport_opts: [verify: :verify_peer]], 3_000)

      with :ok <- PaystackCampaignTransport.reserve_list(binding, window.feed),
           true <- PaystackVerifyGate.ready?(gate),
           {:ok, ^approval} <- authorize(window.feed, url),
           true <- PaystackTestIntegration.transport_observers_safe?() do
        # Build the final request here. No Req steps, caller options, mutable
        # adapter chain or generic campaign passthrough can rewrite it.
        request =
          Req.Request.new(
            method: :get,
            url: url,
            headers: [{"authorization", "Bearer " <> key}],
            options: options
          )
          |> Map.replace!(:into, &PaystackCheckout.collect_list_body/2)

        case Req.Finch.run(request) do
          {_, %Req.Response{} = response} -> PaystackListPage.compatibility(response, window)
          _ -> @denied
        end
      else
        _ -> @denied
      end
    end

    defp finish(gate, {:rate_limited, seconds}) do
      case PaystackVerifyGate.complete(gate, seconds) do
        :ok -> {:error, :rate_limited}
        _ -> @denied
      end
    end

    defp finish(gate, result) do
      case PaystackVerifyGate.complete(gate, 0) do
        :ok -> result
        _ -> @denied
      end
    end

    defp authorize(feed, url) do
      with "true" <- System.get_env("NEW_YOU_PAYSTACK_TEST_ENABLED"),
           true <- PaystackTestIntegration.transport_observers_safe?(),
           %{allocation_id: id, ledger_directory: ledger, expires_at: expiry}
           when is_integer(expiry) <-
             Application.get_env(:new_you, :campaign_binding),
           key when is_binary(key) <- System.get_env("NEW_YOU_TEST_RECON_READ_ONLY"),
           true <- key =~ ~r/\Ark_test_[a-zA-Z0-9_-]+\z/,
           pin when is_binary(pin) <- System.get_env("NEWYOU_LIST_APPROVAL_SHA256"),
           {:ok, record} <- approval_record(feed, pin),
           %{
             "operation" => "WELL-176/" <> receipt,
             "allocation" => ^id,
             "ledger" => ^ledger,
             "integration" => "voelgoedwinkel_test",
             "grants" => ["transactions:read", "disputes_refunds:read"],
             "account_evidence" => account,
             "synthetic_dataset" => dataset,
             "credential" => fingerprint,
             "expires_at" => until,
             "request" => "GET " <> ^url
           }
           when map_size(record) == 10 and is_integer(until) <- record,
           {:ok, ^receipt} <- Ecto.UUID.cast(receipt),
           true <- Enum.all?([account, dataset], &(is_binary(&1) and &1 =~ ~r/\A[0-9a-f]{64}\z/)),
           true <- fingerprint == digest(key),
           true <- System.system_time(:second) < until and until <= expiry do
        {:ok, %{binding: %{ledger_directory: ledger, expires_at: until}, pin: pin, key: key}}
      else
        _ -> @denied
      end
    end

    defp approval_record(feed, pin) do
      with {:ok, bytes} <- NewYou.CampaignBinding.list_approval(feed),
           true <- digest(bytes) == pin,
           {:ok, %Jason.OrderedObject{values: pairs}} <-
             Jason.decode(bytes, objects: :ordered_objects),
           true <- length(pairs) == 10 do
        {:ok, Map.new(pairs)}
      else
        _ -> @denied
      end
    end

    defp digest(bytes), do: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  end
end
