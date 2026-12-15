if Mix.env() in [:dev, :test] do
  defmodule NewYouWeb.PaystackTestWebhook do
    @moduledoc false
    @behaviour Plug

    import Plug.Conn

    @limit 8_192

    @impl Plug
    def init(opts), do: opts

    @impl Plug
    def call(%{request_path: "/api/webhooks/paystack"} = conn, _opts) do
      {status, conn} = accept(conn)
      conn |> send_resp(status, "") |> halt()
    end

    def call(conn, _opts), do: conn

    defp accept(%{method: "POST", query_string: ""} = conn) do
      with {:ok, _} <- settings(conn),
           [content_type] <- get_req_header(conn, "content-type"),
           {:ok, "application", "json", _} <- Plug.Conn.Utils.media_type(content_type) do
        case read_body(conn, length: @limit, read_length: @limit + 1, read_timeout: 1_000) do
          {:ok, raw, conn} when byte_size(raw) <= @limit ->
            {ingest(raw, conn), conn}

          {result, _, conn} when result in [:ok, :more] ->
            {413, conn}

          {:error, _} ->
            {400, conn}
        end
      else
        _ -> {404, conn}
      end
    end

    defp accept(conn), do: {404, conn}

    if Mix.env() == :test do
      defp settings(conn) do
        with %{address: {127, _, _, _}} <- get_peer_data(conn),
             <<_::256>> <- Application.get_env(:new_you, :fixture_webhook_key) do
          {:ok, :synthetic}
        else
          _ -> :disabled
        end
      end
    else
      defp settings(_), do: NewYou.Commerce.PaystackTestIntegration.webhook_settings()
    end

    defp ingest(raw, conn) do
      result =
        NewYou.Commerce.HostedPaymentEvidence.ingest_paystack_test(
          raw,
          get_req_header(conn, "paystack-signature"),
          get_req_header(conn, "x-paystack-signature")
        )

      case result do
        :ok -> 200
        {:error, :unauthenticated} -> 401
        {:error, :unsupported} -> 400
        {:error, :unavailable} -> 503
      end
    end
  end
end
