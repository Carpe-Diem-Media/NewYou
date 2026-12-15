if Mix.env() == :test do
  defmodule NewYouWeb.MethodologyController do
    @moduledoc false
    use NewYouWeb, :controller
    alias NewYou.Identity.PrivilegedAccess
    alias NewYou.Temperament.Operator

    @approval "docs/delivery/content-evidence/copy/evidence/FP003_METHODOLOGY_OPERATOR_COPY_APPROVED_v0.1.0.json"
    @external_resource @approval
    @items File.read!(@approval) |> Jason.decode!() |> Map.fetch!("copy_items")
    @salt "methodology-0.1.0"
    plug :prepare

    defp prepare(conn, _) do
      locale = conn.assigns.page_language

      copy =
        for %{"key" => "operator.assessment_methodology." <> key} = item <- @items,
            into: %{},
            do: {key, item[locale]["text"]}

      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      conn
      |> assign(:copy, copy)
      |> assign(:credentials, credentials)
      |> assign(:path, conn.request_path)
      |> assign(:page_title, copy["title"])
    end

    def index(conn, _) do
      case PrivilegedAccess.assessment_scopes(conn.assigns.credentials) do
        [] -> denied(conn)
        scopes -> render(conn, :index, scopes: scopes, token: tokenizer(conn))
      end
    end

    def submit(conn, %{"intent" => token} = params)
        when map_size(params) == 2 and is_binary(token) and byte_size(token) <= 2048 do
      binding = {conn.assigns.credentials.session_id, conn.request_path}

      with {:ok, {^binding, key, target, action}} <-
             Phoenix.Token.decrypt(conn, @salt, token, max_age: 900),
           access = Map.put(key, :credentials, conn.assigns.credentials),
           mode = if(action in [:open, :preview], do: action, else: :status),
           {:ok, view} <- Operator.read(access, target || :open, conn.assigns.page_language, mode) do
        handle(conn, key, access, view, action)
      else
        _ -> denied(conn)
      end
    end

    def submit(conn, _), do: denied(conn)

    defp handle(conn, key, _, view, action) when action in [:open, :preview],
      do: display(conn, key, view, action, nil)

    defp handle(conn, key, access, view, action) do
      {target, status} =
        case Operator.execute(access, view, action) do
          {:ok, %{version: _} = created} when elem(action, 0) == :create -> {created, nil}
          {:ok, _} -> {view.target, nil}
          {:error, _} -> {view.target, "status.failed"}
        end

      case Operator.read(access, target || :open, conn.assigns.page_language, :open) do
        {:ok, current} -> display(conn, key, current, :open, status)
        _ -> unknown(conn)
      end
    rescue
      _ -> unknown(conn)
    end

    defp display(conn, key, view, action, status) do
      render(conn, :show,
        view: view,
        key: key,
        token: tokenizer(conn),
        status: status,
        preview: action == :preview
      )
    end

    defp tokenizer(conn) do
      session = conn.assigns.credentials.session_id

      fn key, target, action, path ->
        Phoenix.Token.encrypt(conn, @salt, {{session, path}, key, target, action})
      end
    end

    defp unknown(conn), do: conn |> put_status(503) |> render(:unknown)

    defp denied(conn),
      do: conn |> put_status(403) |> text(conn.assigns.copy["status.unavailable"])
  end
end
