if Mix.env() == :test do
  defmodule NewYouWeb.CommercialCaseController do
    @moduledoc false
    # TEST-only Finance and Support view of one commercial case.
    # Every request revalidates authority and source through Commerce. The page
    # holds no workflow state beyond sealed bindings to the case and operation.

    use NewYouWeb, :controller

    alias NewYou.{Commerce, Identity}
    alias NewYouWeb.CommercialCaseHTML

    require Logger

    plug :require_development_entry
    plug :require_current_session

    @salt "fp002 commercial case operator state"
    @max_age 300
    @actions ~w(propose approve reject withdraw apply reconcile close)
    @intents %{
      "propose" => :propose,
      "approve" => :approve,
      "reject" => :reject,
      "withdraw" => :withdraw,
      "apply" => :apply,
      "reconcile" => :reconcile,
      "close" => :close
    }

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
        {:ok, state} -> act(conn, action, grant, state, params)
        _ -> unavailable(conn)
      end
    end

    def submit(conn, _params), do: unavailable(conn)

    # Commerce owns every decision. The page reports only the owner's answer:
    # refused, committed (with the owner's returned result and a fresh read when
    # inspection is still allowed), or unconfirmed when the call ended without
    # a result.
    defp act(conn, action, grant, state, params) do
      decision = state["decision"]

      if bound?(action, state) do
        case perform(action, credentials(conn), grant, state, params) do
          {:ok, %{id: _} = answer} -> report(conn, state, {:committed, action, answer})
          {:uncertain, kind} -> uncertain(conn, state, action, kind, params)
          _ -> conn |> put_status(:conflict) |> report(state, {:refused, action, decision})
        end
      else
        refuse_action(conn, action, grant, state)
      end
    end

    defp refuse_action(conn, action, grant, state) do
      reference = if action == "propose", do: state["case"], else: state["decision"]

      Commerce.refuse_fixture_operator_action(
        credentials(conn),
        reference,
        grant,
        {Map.fetch!(@intents, action), state["view"]}
      )

      conn |> put_status(:conflict) |> report(state, {:refused, action, state["decision"]})
    end

    # Mutations belong to the Finance view, and each one carries the exact
    # binding its form was rendered for.
    defp bound?(_action, %{"view" => view}) when view != "finance", do: false
    defp bound?("propose", state), do: is_binary(state["operation"]) and is_nil(state["decision"])
    defp bound?(_action, state), do: is_binary(state["decision"]) and is_nil(state["operation"])

    defp perform(action, credentials, grant, state, params) do
      call(action, credentials, grant, state, params)
    rescue
      error -> {:uncertain, error.__struct__}
    catch
      kind, _ -> {:uncertain, kind}
    end

    # A component outside the case's accepted allocation is refused with the
    # same bounded denial evidence as any other unbound mutation.
    defp call("propose", credentials, grant, state, params) do
      with {:ok, component, allocation} <- component(params["component"]),
           %{^component => amount} <- state["allocation"] do
        Commerce.fixture_operator_commercial_case_action(
          credentials,
          grant,
          state["case"],
          :propose,
          %{
            payment_id: state["payment"],
            allocation: allocation,
            amount_minor: amount,
            reason: :unused_component,
            operation_id: state["operation"]
          }
        )
      else
        _ ->
          Commerce.refuse_fixture_operator_action(
            credentials,
            state["case"],
            grant,
            {:propose, state["view"]}
          )
      end
    end

    defp call(action, credentials, grant, %{"case" => case_id, "decision" => id}, _params)
         when action in ~w(approve reject withdraw) do
      Commerce.fixture_operator_commercial_case_action(
        credentials,
        grant,
        case_id,
        Map.fetch!(@intents, action),
        %{decision_id: id}
      )
    end

    defp call("apply", credentials, grant, %{"case" => case_id, "decision" => id}, _params),
      do:
        Commerce.fixture_operator_commercial_case_action(
          credentials,
          grant,
          case_id,
          :apply,
          %{decision_id: id}
        )

    defp call(action, credentials, grant, %{"case" => case_id, "decision" => id}, _params)
         when action in ~w(reconcile close) do
      Commerce.fixture_operator_commercial_case_action(
        credentials,
        grant,
        case_id,
        Map.fetch!(@intents, action),
        %{decision_id: id}
      )
    end

    # The owner's answer stays reported even when the follow-up read is no
    # longer authorised or fails; that page discloses nothing about the case.
    defp report(conn, state, result) do
      case refetch(conn, Map.put(base(state), "focus", result_id(result))) do
        {:ok, projection} -> show_case(conn, state, projection, result)
        _ -> page(conn, :outcome, %{result: result, state: seal(conn, base(state))})
      end
    end

    defp refetch(conn, state) do
      fetch(conn, state)
    rescue
      error ->
        Logger.warning(
          "FP-002 operator case read failed after owner answer (#{inspect(error.__struct__)})"
        )

        :unavailable
    catch
      kind, _ ->
        Logger.warning("FP-002 operator case read failed after owner answer (#{inspect(kind)})")
        :unavailable
    end

    defp result_id({:committed, _action, %{id: id}}), do: id
    defp result_id({_kind, _action, id}), do: id

    # An unconfirmed proposal can be checked only by resubmitting the exact
    # sealed operation. The owner then returns the committed decision or
    # creates the one proposal that operation names, never a second one.
    defp uncertain(conn, state, action, kind, params) do
      Logger.warning("FP-002 operator action outcome unconfirmed (#{inspect(kind)})")

      recovery =
        with "propose" <- action,
             {:ok, component, _} <- component(params["component"]) do
          %{
            state: seal(conn, Map.take(state, ~w(case view grant payment allocation operation))),
            component: component
          }
        else
          _ -> nil
        end

      conn
      |> put_status(:service_unavailable)
      |> page(:uncertain, %{
        result: {:uncertain, action, nil},
        state: seal(conn, base(state)),
        recovery: recovery
      })
    end

    defp view("finance"), do: {:ok, "finance"}
    defp view("support"), do: {:ok, "support"}
    defp view(_), do: :error

    defp component("plan"), do: {:ok, "plan", :plan}
    defp component("assessment"), do: {:ok, "assessment", :assessment}
    defp component(_), do: :error

    defp read(conn, state, result) do
      case fetch(conn, state) do
        {:ok, projection} -> show_case(conn, state, projection, result)
        _ -> unavailable(conn)
      end
    end

    defp fetch(conn, %{"case" => id, "view" => view, "grant" => grant} = state) do
      role = if view == "finance", do: :finance, else: :support
      listing = %{before: state["before"], focus: state["focus"]}
      Commerce.read_fixture_operator_case(credentials(conn), id, {role, grant}, listing)
    end

    defp show_case(conn, %{"case" => id, "view" => view, "grant" => grant}, projection, result) do
      read_only? = not projection.operator_mutation_allowed?
      provider_backed? = projection.operator_provider_backed?

      state = %{
        "case" => id,
        "view" => view,
        "grant" => grant,
        "payment" => projection[:payment_id],
        "allocation" => allocation(projection)
      }

      decisions = projection[:decisions] || []

      older = projection[:older_open_before]

      page(conn, :case, %{
        role: if(view == "finance", do: :finance, else: :support),
        case: projection,
        decisions: decisions,
        result: result,
        state: seal(conn, state),
        older_state: older && seal(conn, Map.put(state, "before", older)),
        propose_state:
          if(read_only?,
            do: nil,
            else: seal(conn, Map.put(state, "operation", Ash.UUID.generate()))
          ),
        decision_states:
          if(read_only?,
            do: %{},
            else: Map.new(decisions, &{&1.id, seal(conn, Map.put(state, "decision", &1.id))})
          ),
        read_only?: read_only?,
        provider_backed?: provider_backed?
      })
    end

    defp base(state), do: Map.take(state, ~w(case view grant payment allocation))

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
      locale = List.last(conn.path_info)

      conn
      |> put_resp_header(
        "content-security-policy",
        "default-src 'none'; style-src 'self'; font-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
      )
      |> put_root_layout(false)
      |> put_view(html: CommercialCaseHTML)
      |> render(
        :index,
        Map.merge(
          %{
            view: view,
            locale: locale,
            path: "/dev/operator/commercial-case/" <> locale,
            role: nil,
            case: nil,
            decisions: [],
            result: nil,
            state: nil,
            propose_state: nil,
            older_state: nil,
            recovery: nil,
            read_only?: false,
            provider_backed?: false,
            decision_states: %{}
          },
          assigns
        )
      )
    end
  end
end
