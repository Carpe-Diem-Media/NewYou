if Mix.env() == :test do
  defmodule NewYouWeb.CommercialCaseController do
    @moduledoc false
    # TEST-only Finance and Support view of one local-fixture commercial case.
    # Every request revalidates authority through Commerce; the page holds no
    # workflow state beyond the sealed case binding of the last committed read.

    use NewYouWeb, :controller

    alias NewYou.{Commerce, Identity}
    alias NewYouWeb.CommercialCaseHTML

    plug :require_development_entry
    plug :require_current_session

    @salt "fp002 commercial case operator state"
    @max_age 300
    @actions ~w(propose approve reject withdraw apply reconcile close)

    @doc false
    def show(conn, _params), do: page(conn, :start, %{})

    @doc false
    def submit(
          %{
            body_params: %{
              "intent" => "open",
              "view" => view,
              "case_id" => id,
              "grant_id" => grant,
              "password" => password,
              "code" => code
            }
          } = conn,
          _params
        )
        when is_binary(id) and is_binary(grant) and is_binary(password) and is_binary(code) do
      with {:ok, view} <- view(view),
           {:ok, :ok} <-
             Identity.step_up_privileged(credentials(conn), password, code, :commercial_case) do
        read(conn, %{"case" => id, "view" => view, "grant" => grant}, nil)
      else
        _ -> unavailable(conn)
      end
    end

    def submit(%{body_params: %{"intent" => "refresh", "state" => token}} = conn, _params) do
      case unseal(conn, token) do
        {:ok, state} -> read(conn, state, nil)
        _ -> unavailable(conn)
      end
    end

    def submit(
          %{body_params: %{"intent" => action, "state" => token, "grant_id" => grant} = params} =
            conn,
          _params
        )
        when action in @actions and is_binary(grant) do
      case unseal(conn, token) do
        {:ok, state} ->
          # Commerce owns every decision. A denied action re-reads the case so
          # the operator sees committed status rather than an assumed outcome.
          case perform(action, credentials(conn), grant, state, params) do
            {:ok, _} -> read(conn, state, {:committed, action})
            _ -> conn |> put_status(:conflict) |> read(state, {:refused, action})
          end

        _ ->
          unavailable(conn)
      end
    end

    def submit(conn, _params), do: unavailable(conn)

    defp perform("propose", credentials, grant, state, params) do
      with {:ok, component, allocation} <- component(params["component"]),
           %{^component => amount} <- state["allocation"] do
        Commerce.propose_fixture_commercial_correction(credentials, grant, %{
          purchase_id: state["case"],
          payment_id: state["payment"],
          allocation: allocation,
          amount_minor: amount,
          reason: :unused_component
        })
      end
    end

    defp perform(action, credentials, grant, %{"decision" => id}, _params)
         when action in ~w(approve reject withdraw) and is_binary(id) do
      Commerce.review_fixture_commercial_correction(credentials, grant, id, review(action))
    end

    defp perform("apply", credentials, grant, %{"decision" => id}, _params) when is_binary(id),
      do: Commerce.apply_fixture_commercial_correction(credentials, grant, id)

    defp perform(action, credentials, grant, %{"decision" => id}, _params)
         when action in ~w(reconcile close) and is_binary(id) do
      finish = if action == "reconcile", do: :reconcile, else: :close
      Commerce.finish_fixture_commercial_correction(credentials, grant, id, finish)
    end

    defp perform(_, _, _, _, _), do: {:error, :commercial_correction_unavailable}

    defp review("approve"), do: :approve
    defp review("reject"), do: :reject
    defp review("withdraw"), do: :withdraw

    defp view("finance"), do: {:ok, "finance"}
    defp view("support"), do: {:ok, "support"}
    defp view(_), do: :error

    defp component("plan"), do: {:ok, "plan", :plan}
    defp component("assessment"), do: {:ok, "assessment", :assessment}
    defp component(_), do: :error

    defp read(conn, %{"case" => id, "view" => view, "grant" => grant}, result) do
      role = if view == "finance", do: :finance, else: :support

      case Commerce.read_fixture_operator_case(credentials(conn), id, {role, grant}) do
        {:ok, projection} ->
          state = %{
            "case" => id,
            "view" => view,
            "grant" => grant,
            "payment" => projection[:payment_id],
            "allocation" => allocation(projection),
            "decision" => projection[:latest_decision] && projection.latest_decision.id
          }

          page(conn, :case, %{
            role: role,
            case: projection,
            result: result,
            state: seal(conn, state)
          })

        _ ->
          unavailable(conn)
      end
    end

    defp allocation(%{accepted_allocation: allocation}),
      do:
        Map.new(allocation, fn {component, %{amount_minor: amount}} ->
          {"#{component}", amount}
        end)

    defp allocation(_), do: %{}

    defp seal(conn, state) do
      Phoenix.Token.encrypt(conn, @salt, Map.put(state, "session", session_id(conn)))
    end

    defp unseal(conn, token) when is_binary(token) do
      session = session_id(conn)

      case Phoenix.Token.decrypt(conn, @salt, token, max_age: @max_age) do
        {:ok, %{"session" => ^session} = state} when is_binary(session) -> {:ok, state}
        _ -> :error
      end
    end

    defp unseal(_, _), do: :error

    defp unavailable(conn), do: conn |> put_status(:forbidden) |> page(:unavailable, %{})

    defp require_development_entry(conn, _opts) do
      if NewYouWeb.DevelopmentEntry.enabled?(), do: conn, else: hidden(conn)
    end

    defp require_current_session(conn, _opts) do
      case Identity.authorize_session(credentials(conn)) do
        {:ok, _} -> conn
        _ -> hidden(conn)
      end
    end

    defp hidden(conn), do: conn |> send_resp(404, "") |> halt()

    defp session_id(conn), do: get_session(conn, :identity_session_id)

    defp credentials(conn) do
      %{session_id: session_id(conn), token: get_session(conn, :identity_token)}
    end

    defp page(conn, view, assigns) do
      conn
      |> put_resp_header(
        "content-security-policy",
        "default-src 'none'; style-src 'self'; font-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
      )
      |> put_root_layout(false)
      |> put_view(html: CommercialCaseHTML)
      |> render(
        :index,
        Map.merge(%{view: view, role: nil, case: nil, result: nil, state: nil}, assigns)
      )
    end
  end
end
