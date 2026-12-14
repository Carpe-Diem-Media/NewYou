if Mix.env() == :test do
  defmodule NewYouWeb.DeclaredProfileController do
    @moduledoc false
    use NewYouWeb, :controller

    alias NewYou.Temperament
    alias NewYouWeb.DeclaredProfileCopy, as: Copy

    @origins %{"self_reported" => :self_reported, "book_derived" => :book_derived}
    @colours %{"red" => :red, "yellow" => :yellow, "green" => :green, "blue" => :blue}

    plug :entry

    defp entry(conn, _) do
      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      locale = conn.assigns.page_language

      case Copy.fetch(locale) do
        {:ok, copy} ->
          conn
          |> assign(:copy, copy)
          |> assign(:credentials, credentials)
          |> assign(:purchase, source(conn, credentials))
          |> assign(:path, "/temperament/" <> locale)

        :error ->
          conn |> send_resp(404, "") |> halt()
      end
    end

    # Bind the journey to a single purchase. Visibility identifies a candidate
    # only. The locked owner check decides whether it may actually be used.
    defp source(conn, credentials) do
      case get_session(conn, :declaration_purchase_id) do
        nil ->
          case NewYou.Entitlements.declaration_purchase(credentials) do
            {:ok, purchase} -> purchase
            _ -> nil
          end

        purchase ->
          purchase
      end
    end

    def show(conn, _), do: display(conn, :show)
    def pause(conn, _), do: display(conn, :pause)

    def submit(conn, %{"intent" => token} = params)
        when is_binary(token) and byte_size(token) <= 1024 do
      binding = binding_for(conn.assigns, conn.request_path)

      case Phoenix.Token.decrypt(conn, Copy.version(), token, max_age: 1800) do
        {:ok, {^binding, action, operation}} ->
          perform(conn, action, operation, Map.drop(params, ["_csrf_token", "intent"]))

        _ ->
          unavailable(conn)
      end
    end

    def submit(conn, _), do: unavailable(conn)

    defp perform(conn, :save, operation, fields) when map_size(fields) <= 3 do
      with true <- Map.keys(fields) -- ~w(origin primary secondary) == [],
           {:ok, input} <- declaration(fields, operation) do
        %{credentials: credentials, purchase: purchase} = conn.assigns
        confirm(conn, Temperament.declare(credentials, purchase, input))
      else
        {:invalid, field} -> display(put_status(conn, 422), :show, field)
        _ -> unavailable(conn)
      end
    end

    defp perform(conn, {:choose, id}, operation, fields) when map_size(fields) == 0 do
      %{credentials: credentials, purchase: purchase} = conn.assigns
      confirm(conn, Temperament.select_profile(credentials, purchase, id, operation))
    end

    defp perform(conn, {:continue, id}, _, fields) when map_size(fields) == 0 do
      %{credentials: credentials, purchase: purchase} = conn.assigns

      case Temperament.selected_profile(credentials, purchase) do
        {:ok, %{id: ^id} = current} -> render(conn, :handoff, current: current)
        _ -> unavailable(conn)
      end
    end

    defp perform(conn, _, _, _), do: unavailable(conn)

    defp declaration(fields, operation) do
      origin = @origins[fields["origin"]]
      primary = @colours[fields["primary"]]
      secondary = @colours[fields["secondary"]]

      cond do
        is_nil(origin) ->
          {:invalid, "origin"}

        is_nil(primary) ->
          {:invalid, "primary"}

        fields["secondary"] not in [nil, ""] and (is_nil(secondary) or secondary == primary) ->
          {:invalid, "secondary"}

        true ->
          {:ok,
           %{operation_id: operation, origin: origin, primary: primary, secondary: secondary}}
      end
    end

    defp confirm(conn, {:ok, _}), do: display(conn, :show)
    defp confirm(conn, _), do: display(put_status(conn, 409), :show, "unconfirmed")

    defp display(conn, view, error \\ nil) do
      %{credentials: credentials, purchase: purchase} = conn.assigns

      case Temperament.declaration_journey(credentials, purchase) do
        {:ok, state} ->
          conn
          |> put_session(:declaration_purchase_id, purchase)
          |> render(view,
            state: state,
            error: error,
            save: intent(conn, :save),
            choose: state.saved && intent(conn, {:choose, state.saved.id}),
            continue: state.current && intent(conn, {:continue, state.current.id})
          )

        _ ->
          unavailable(conn)
      end
    end

    defp intent(conn, action) do
      path =
        if match?({:continue, _}, action),
          do: conn.assigns.path <> "/continue",
          else: conn.assigns.path

      Phoenix.Token.encrypt(
        conn,
        Copy.version(),
        {binding_for(conn.assigns, path), action, Ecto.UUID.generate()}
      )
    end

    defp binding_for(assigns, path),
      do: {assigns.credentials.session_id, assigns.purchase, path}

    defp unavailable(conn),
      do: conn |> put_status(:not_found) |> text(conn.assigns.copy["unavailable"])
  end
end
