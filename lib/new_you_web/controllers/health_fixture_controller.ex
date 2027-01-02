if Mix.env() == :test do
  defmodule NewYouWeb.HealthFixtureController do
    @moduledoc """
    Private TEST-only capture/resume transport. No real Health consent, copy,
    clinical decision, customer entry, or caller-selected subject or source.
    """

    use NewYouWeb, :controller
    alias NewYou.{Entitlements, Health}
    alias NewYou.Health.IntakeCatalogue
    alias NewYouWeb.HealthFixtureHTML, as: View

    @salt "health-fixture-intent-v1"
    @values %{
      "negative" => :negative,
      "present" => :present,
      "unknown" => :unknown,
      "not_tested" => :not_tested,
      "prefer_not_to_answer" => :prefer_not_to_answer
    }

    plug :entry

    defp entry(conn, _) do
      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      locale = conn.assigns[:page_language]

      with {:ok, copy} <- View.fixture_copy(locale),
           {:ok, purchase} <- Entitlements.health_fixture_purchase(credentials),
           {:ok, %{source: source, participation: state}} <-
             Health.intake_fixture_context(credentials, purchase) do
        conn
        |> put_root_layout(false)
        |> put_layout(false)
        |> assign(:copy, copy)
        |> assign(:credentials, credentials)
        |> assign(:purchase, purchase)
        |> assign(:source, source)
        |> assign(:path, "/health-fixture/" <> locale)
        |> assign(:state, state)
      else
        _ -> conn |> send_resp(404, "") |> halt()
      end
    end

    @doc false
    def show(conn, _), do: display(conn, nil)

    @doc false
    def submit(conn, %{"intent" => intent} = params)
        when is_binary(intent) and byte_size(intent) <= 2048 and map_size(params) in 2..3 do
      binding = intent_binding(conn)

      with [] <- Map.keys(params) -- ~w(_csrf_token intent value),
           {:ok, {^binding, input}} <- Phoenix.Token.decrypt(conn, @salt, intent, max_age: 900),
           {:ok, input} <- apply_value(input, params) do
        confirm(
          conn,
          Health.record_bound_intake_assertion(
            conn.assigns.credentials,
            conn.assigns.purchase,
            conn.assigns.source,
            input
          )
        )
      else
        _ -> render_error(conn, 422)
      end
    end

    def submit(conn, _), do: render_error(conn, 422)

    defp intent_binding(conn),
      do: {conn.assigns.credentials.session_id, conn.assigns.source, conn.assigns.path}

    defp apply_value(%{kind: :retraction} = input, params) do
      if Map.has_key?(params, "value"), do: :error, else: {:ok, input}
    end

    defp apply_value(%{field_key: field} = input, %{"value" => value}) when is_binary(value) do
      case Map.fetch(@values, value) do
        {:ok, token} ->
          if IntakeCatalogue.allowed_value?(field, token),
            do: {:ok, Map.put(input, :value, token)},
            else: :error

        _ ->
          :error
      end
    end

    defp apply_value(_, _), do: :error

    # Acknowledgement and current projection are different: historical replay
    # may acknowledge an exact accepted operation without changing currentness.
    defp confirm(conn, {:ok, _id}), do: fresh(conn, :acknowledged, 200)
    defp confirm(conn, _), do: fresh(conn, :unconfirmed, 409)

    defp render_error(conn, status), do: fresh(conn, :invalid, status)

    defp fresh(conn, message, status) do
      expected = conn.assigns.source

      case Health.intake_fixture_context(conn.assigns.credentials, conn.assigns.purchase) do
        {:ok, %{source: ^expected, participation: state}} ->
          conn |> assign(:state, state) |> put_status(status) |> display(message)

        _ ->
          send_resp(conn, 404, "")
      end
    end

    defp display(conn, message) do
      state = conn.assigns.state

      fields =
        IntakeCatalogue.fields()
        |> Enum.with_index(1)
        |> Enum.map(fn {field, index} ->
          current = Map.fetch!(state.current_ids, field)
          activation = if field == :conditional_detail, do: state.activation_id
          active? = field != :conditional_detail or not is_nil(activation)

          %{
            field: field,
            index: index,
            status: Map.fetch!(state.fields, field),
            required?: field in state.required,
            values:
              Enum.filter(
                Map.values(@values) |> Enum.sort(),
                &IntakeCatalogue.allowed_value?(field, &1)
              ),
            observe: if(active?, do: intent(conn, :observation, field, nil, activation)),
            edits:
              if active? do
                Enum.with_index(current, 1)
                |> Enum.map(fn {parent, position} ->
                  %{
                    position: position,
                    correct: intent(conn, :correction, field, parent, activation),
                    retract: intent(conn, :retraction, field, parent, activation)
                  }
                end)
              else
                []
              end
          }
        end)

      render(conn, :show, fields: fields, message: message)
    end

    defp intent(conn, kind, field, parent, activation) do
      input = %{
        operation_id: Ecto.UUID.generate(),
        kind: kind,
        field_key: field,
        catalogue_version: IntakeCatalogue.fixture_version(),
        effective_at: DateTime.utc_now(),
        parent_id: parent,
        activation_id: activation
      }

      Phoenix.Token.encrypt(conn, @salt, {intent_binding(conn), input})
    end
  end
end
