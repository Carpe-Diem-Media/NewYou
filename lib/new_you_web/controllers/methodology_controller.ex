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
           {mode, recovery} = read_mode(action),
           {:ok, view} <-
             Operator.read(access, target || :open, conn.assigns.page_language, mode, recovery) do
        case handle(conn, key, access, view, action) do
          {:show, current, status} -> display(conn, key, current, action, status)
          response -> response
        end
      else
        _ -> denied(conn)
      end
    end

    def submit(conn, _), do: denied(conn)

    defp read_mode({:recover, action}), do: {:open, action}
    defp read_mode(action) when action in [:open, :preview], do: {action, nil}
    defp read_mode(_), do: {:status, nil}

    defp handle(_conn, _key, _, view, action) when action in [:open, :preview],
      do: {:show, view, nil}

    # Recovery is a fresh authorized read only. Never dispatch the enclosed command.
    defp handle(_conn, _key, _, view, {:recover, _operation}),
      do: {:show, view, if(view.confirmed, do: nil, else: "status.unknown")}

    defp handle(conn, key, access, view, action) do
      case Operator.execute(access, view, action) do
        {:ok, _} ->
          refresh(conn, key, access, Operator.recovery_target(view.target, action), action, nil)

        {:error, _} ->
          refresh(conn, key, access, view.target, action, "status.failed")
      end
    rescue
      _ -> unknown(conn, key, view.target, action)
    end

    defp refresh(conn, key, access, target, action, status) do
      case Operator.read(access, target || :open, conn.assigns.page_language, :open) do
        {:ok, current} ->
          {:show, current, status}

        _ when status == "status.failed" ->
          conn |> put_status(503) |> text(conn.assigns.copy[status])

        _ ->
          unknown(conn, key, target, action)
      end
    end

    defp display(conn, key, view, action, status) do
      sent =
        render(conn, :show,
          view: view,
          key: key,
          token: tokenizer(conn),
          status: status,
          preview: action == :preview
        )

      # A failed append leaves the committed admission discoverable. Never
      # send a second response or infer that the browser received the first.
      if view.admission_id do
        NewYou.Audit.settle_assessment_disclosure(view.admission_id, :response_sent)
      end

      sent
    end

    defp tokenizer(conn) do
      session = conn.assigns.credentials.session_id

      fn key, target, action, path ->
        Phoenix.Token.encrypt(conn, @salt, {{session, path}, key, target, action})
      end
    end

    defp unknown(conn, key, target, action) do
      exact = Operator.recovery_target(target, action)
      token = tokenizer(conn).(key, exact, {:recover, action}, conn.request_path)
      conn |> put_status(503) |> render(:unknown, recovery: token)
    end

    defp denied(conn),
      do: conn |> put_status(403) |> text(conn.assigns.copy["status.unavailable"])
  end
end
