defmodule NewYouWeb.RegistrationBoundary do
  @moduledoc """
  Dispatches the reviewed browser paths without Phoenix.Router's full-conn
  telemetry. Unknown paths fail closed before framework error telemetry can
  retain their session transport. Controllers render and call Identity interfaces.
  """

  @behaviour Plug

  alias NewYouWeb.RegistrationController
  alias NewYouWeb.EmailVerificationController
  alias NewYouWeb.PasswordSessionController
  alias NewYouWeb.MagicLoginController
  alias NewYouWeb.PrimaryEmailChangeController

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  if Mix.env() in [:dev, :test] do
    # The commercial case operator view is a TEST-only browser surface.
    @operator_paths ["/dev/support/account-access", "/dev/support/reconciliation"] ++
                      if(Mix.env() == :test,
                        do: [
                          "/dev/operator/commercial-case/en",
                          "/dev/operator/commercial-case/af"
                        ],
                        else: []
                      )

    def call(%{request_path: path} = conn, opts) when path in ["/en", "/af", "/language"] do
      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "private, no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")

      cond do
        conn.query_string != "" ->
          fail_closed_response(conn, 404)

        path == "/language" and conn.method == "POST" ->
          NewYou.Repo.without_query_telemetry(fn ->
            parse_and_dispatch(conn, opts, parsers: [:urlencoded], length: 2048)
          end)

        path in ["/en", "/af"] and conn.method in ["GET", "HEAD"] ->
          NewYou.Repo.without_query_telemetry(fn -> parse_and_dispatch(conn, opts) end)

        true ->
          fail_closed_response(conn, 404)
      end
      |> scrub_support_response()
    end

    def call(%{request_path: path} = conn, opts) when path in @operator_paths do
      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")

      if conn.query_string == "" do
        NewYou.Repo.without_query_telemetry(fn -> parse_and_dispatch(conn, opts) end)
      else
        fail_closed_response(conn, 404)
      end
      |> scrub_support_response()
    end
  end

  if Mix.env() == :test do
    # Check the original method before Plug.Head rewrites it to GET. Prefetch
    # must not count as intentional Session activity.
    def call(%{request_path: "/account/" <> _} = conn, _opts) do
      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")
        |> Plug.Conn.put_resp_header(
          "content-security-policy",
          "default-src 'none'; style-src 'self'; font-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"
        )

      if conn.method == "GET" and conn.request_path in ["/account/profile", "/account/security"] and
           conn.query_string in ["locale=en", "locale=af"] and
           Enum.all?(
             ["purpose", "sec-purpose", "x-moz"],
             &(Plug.Conn.get_req_header(conn, &1) == [])
           ) do
        NewYou.Repo.without_query_telemetry(fn ->
          dispatch_browser_request(conn, :show, NewYouWeb.AccountWorkspaceController)
        end)
      else
        fail_closed_response(conn, 404)
      end
      |> scrub_support_response()
    end

    def call(%{path_info: ["operations", "methodology" | _]} = conn, opts),
      do: protected_form(conn, opts, "/operations/methodology", 8192)

    def call(%{method: "POST", request_path: "/operations/studio"} = conn, opts),
      do: protected_form(conn, opts, "/operations/studio", 4096)

    def call(%{request_path: path} = conn, opts)
        when path in ["/operations", "/operations/studio"],
        do: protected_live_request(conn, opts, "/operations")

    def call(%{path_info: ["participant" | _]} = conn, opts),
      do: protected_live_request(conn, opts, "/participant")

    def call(%{path_info: ["participant-external" | _]} = conn, opts),
      do: protected_live_request(conn, opts, "/participant-external")

    # No raw Health fixture payload reaches Router, framework logging or
    # request-stop diagnostics. Accept exact original methods and bounded
    # urlencoded form transport only, without query parameters or prefetch.
    def call(%{path_info: ["health-fixture" | _]} = conn, opts) do
      nonce = Base.encode64(:crypto.strong_rand_bytes(18))

      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "private, no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")
        |> Plug.Conn.put_resp_header(
          "content-security-policy",
          "default-src 'none'; style-src 'self'; font-src 'self'; script-src 'nonce-#{nonce}'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
        )
        |> Plug.Conn.assign(:fixture_script_nonce, nonce)

      response = health_fixture_response(conn, opts)

      # The adapter has already sent the real response; remove its projection
      # from request-stop metadata, including response body and opaque intents.
      %{
        scrub_support_response(response)
        | request_path: "/health-fixture",
          path_info: ["health-fixture"],
          resp_body: ""
      }
    end

    def call(%{path_info: ["temperament" | _]} = conn, opts),
      do: protected_form(conn, opts, "/temperament", 1_000_000)
  end

  def call(conn, opts), do: parse_and_dispatch(conn, opts)

  if Mix.env() == :test do
    defp health_fixture_response(conn, opts) do
      case Plug.Conn.read_body(conn, length: 4096) do
        {:ok, body, conn} -> dispatch_health_fixture(conn, opts, body)
        {:more, _, conn} -> fail_closed_response(conn, 413)
        {:error, _} -> fail_closed_response(conn, 400)
      end
    end

    defp dispatch_health_fixture(conn, opts, body) do
      if health_fixture_path?(conn) and health_fixture_method?(conn, body) do
        NewYou.Repo.without_query_telemetry(fn ->
          parse_and_dispatch(conn, opts,
            parsers: [:urlencoded],
            body_reader: {__MODULE__, :declaration_body, [body]}
          )
        end)
      else
        fail_closed_response(conn, 404)
      end
    end

    defp health_fixture_path?(conn) do
      conn.request_path in ["/health-fixture/en", "/health-fixture/af"] and
        conn.query_string == "" and
        Enum.all?(~w(purpose sec-purpose x-moz), &(Plug.Conn.get_req_header(conn, &1) == []))
    end

    defp health_fixture_method?(%{method: "GET"}, ""), do: true

    defp health_fixture_method?(%{method: "POST"} = conn, body) do
      health_fixture_form_keys?(body) and
        Enum.any?(Plug.Conn.get_req_header(conn, "content-type"), fn type ->
          match?(
            {:ok, "application", "x-www-form-urlencoded", _},
            Plug.Conn.Utils.media_type(type)
          )
        end)
    end

    defp health_fixture_method?(_, _), do: false

    # Reject duplicate/overridden or extra transport fields before
    # Plug.MethodOverride or parser normalization can change their meaning.
    defp health_fixture_form_keys?(body) do
      keys = Enum.map(URI.query_decoder(body), &elem(&1, 0))
      Enum.sort(keys) in [~w(_csrf_token intent), ~w(_csrf_token intent value)]
    rescue
      ArgumentError -> false
    end

    defp protected_live_request(conn, opts, path) do
      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "private, no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")

      # This read-only surface accepts no body. Keep the advanced connection on
      # rejection too, as the HTTP adapter returns it with request-stop metadata.
      response =
        case Plug.Conn.read_body(conn, length: 2048) do
          {:ok, "", conn} when conn.method in ["GET", "HEAD"] and conn.query_string == "" ->
            NewYou.Repo.without_query_telemetry(fn -> parse_and_dispatch(conn, opts) end)

          {:ok, _, conn} ->
            fail_closed_response(conn, 404)

          {:more, _, conn} ->
            fail_closed_response(conn, 413)

          {:error, _} ->
            fail_closed_response(conn, 400)
        end

      # Send the real response first. Only a successful mount needs projected
      # session data for LiveView. Diagnostics on rejected paths use a fixed label.
      scrubbed = scrub_support_response(response)

      case response do
        %{status: 200, assigns: %{live_module: view}}
        when view in [NewYouWeb.AssessmentJourneyLive, NewYouWeb.StudioLive] ->
          %{
            scrubbed
            | assigns: %{live_module: view},
              private: %{
                phoenix_endpoint: NewYouWeb.Endpoint,
                plug_session: NewYouWeb.PricingTransport.project(Plug.Conn.get_session(response)),
                plug_session_fetch: :done
              }
          }

        _ ->
          %{scrubbed | request_path: path, path_info: [String.trim_leading(path, "/")]}
      end
    end

    defp protected_form(conn, opts, path, limit) do
      conn =
        conn
        |> Plug.Conn.put_resp_header("cache-control", "no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")

      # Retain the advanced transport even when parsing raises. Reusing the
      # original connection can leave the raw body in Bandit's stop event.
      response =
        case Plug.Conn.read_body(conn, length: limit) do
          {:ok, body, conn} when conn.query_string == "" and conn.method in ["GET", "POST"] ->
            NewYou.Repo.without_query_telemetry(fn ->
              parse_and_dispatch(conn, opts,
                parsers: [:urlencoded, :json],
                body_reader: {__MODULE__, :declaration_body, [body]}
              )
            end)

          {:ok, _, conn} ->
            fail_closed_response(conn, 404)

          {:more, _, conn} ->
            fail_closed_response(conn, 413)

          {:error, _} ->
            fail_closed_response(conn, 400)
        end

      # Session and CSRF callbacks have already sent the real response.
      scrubbed = scrub_support_response(response)
      %{scrubbed | request_path: path, path_info: Path.split(path) |> tl()}
    end

    @doc false
    def declaration_body(conn, _options, body), do: {:ok, body, conn}
  end

  defp parse_and_dispatch(
         conn,
         opts,
         parsers \\ [parsers: [:urlencoded, :multipart, :json], pass: ["*/*"]]
       ) do
    conn
    |> Plug.Parsers.call(Plug.Parsers.init([json_decoder: Phoenix.json_library()] ++ parsers))
    |> Plug.MethodOverride.call(Plug.MethodOverride.init([]))
    |> Plug.Head.call(Plug.Head.init([]))
    |> NewYouWeb.RestrictedAccount.resolve()
    |> case do
      %{halted: true} = denied -> denied
      admitted -> dispatch(admitted, opts)
    end
  rescue
    error ->
      log_browser_failure(error.__struct__)
      fail_closed_response(conn, Plug.Exception.status(error))
  catch
    kind, _reason ->
      log_browser_failure(kind)
      fail_closed_response(conn, 500)
  end

  defp dispatch(
         %{method: "GET", request_path: "/start/" <> _, assigns: %{restricted_entry: _}} = conn,
         _opts
       ),
       do: dispatch_browser_request(conn, :start, PasswordSessionController)

  defp dispatch(
         %{method: "GET", request_path: "/entry/" <> _, assigns: %{restricted_entry: _}} = conn,
         _opts
       ),
       do: dispatch_browser_request(conn, :entry, PasswordSessionController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/"} = conn, _opts) do
    dispatch_browser_request(conn, :new)
  end

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/register"} = conn, _opts) do
    dispatch_browser_request(conn, :new)
  end

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/register"} = conn, _opts) do
    dispatch_browser_request(conn, :create)
  end

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/verification/resend"} = conn, _opts) do
    dispatch_browser_request(conn, :resend)
  end

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/verification/confirm"} = conn, _opts) do
    dispatch_browser_request(conn, :show, EmailVerificationController)
  end

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/verification/confirm"} = conn, _opts) do
    dispatch_browser_request(conn, :confirm, EmailVerificationController)
  end

  defp dispatch(
         %Plug.Conn{method: method, request_path: "/primary-email-change/confirm"} = conn,
         _opts
       )
       when method in ["GET", "HEAD"] do
    dispatch_browser_request(conn, :show, PrimaryEmailChangeController)
  end

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/primary-email-change/confirm"} = conn,
         _opts
       ) do
    dispatch_browser_request(conn, :confirm, PrimaryEmailChangeController)
  end

  defp dispatch(
         %Plug.Conn{method: "GET", request_path: "/primary-email-change/confirmation"} = conn,
         _opts
       ),
       do:
         dispatch_browser_request(
           conn,
           :confirmation,
           NewYouWeb.OrdinaryPrimaryEmailChangeController
         )

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/primary-email-change/confirmation"} = conn,
         _opts
       ),
       do:
         dispatch_browser_request(conn, :confirm, NewYouWeb.OrdinaryPrimaryEmailChangeController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/primary-email-change"} = conn, _opts),
    do: dispatch_browser_request(conn, :show, NewYouWeb.OrdinaryPrimaryEmailChangeController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/primary-email-change"} = conn, _opts),
    do: dispatch_browser_request(conn, :request, NewYouWeb.OrdinaryPrimaryEmailChangeController)

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/primary-email-change/advance"} = conn,
         _opts
       ),
       do:
         dispatch_browser_request(conn, :advance, NewYouWeb.OrdinaryPrimaryEmailChangeController)

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/primary-email-change/cancel"} = conn,
         _opts
       ),
       do: dispatch_browser_request(conn, :cancel, NewYouWeb.OrdinaryPrimaryEmailChangeController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/recovery"} = conn, _opts),
    do: dispatch_browser_request(conn, :new, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/recovery/confirm"} = conn, _opts),
    do: dispatch_browser_request(conn, :show, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/recovery"} = conn, _opts),
    do: dispatch_browser_request(conn, :request, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/recovery/confirm"} = conn, _opts),
    do: dispatch_browser_request(conn, :confirm, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/recovery/complete"} = conn, _opts),
    do: dispatch_browser_request(conn, :complete, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/recovery/cancel"} = conn, _opts),
    do: dispatch_browser_request(conn, :cancel, NewYouWeb.RecoveryController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/password/reset"} = conn, _opts),
    do: dispatch_browser_request(conn, :new, NewYouWeb.PasswordResetController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/password/reset"} = conn, _opts),
    do: dispatch_browser_request(conn, :request, NewYouWeb.PasswordResetController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/password/reset/confirm"} = conn, _opts),
    do: dispatch_browser_request(conn, :show, NewYouWeb.PasswordResetController)

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/password/reset/confirm"} = conn,
         _opts
       ),
       do: dispatch_browser_request(conn, :confirm, NewYouWeb.PasswordResetController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/login"} = conn, _opts),
    do: dispatch_browser_request(conn, :new, PasswordSessionController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/login/magic"} = conn, _opts),
    do: dispatch_browser_request(conn, :new, MagicLoginController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/login/magic"} = conn, _opts),
    do: dispatch_browser_request(conn, :request, MagicLoginController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/login/magic/confirm"} = conn, _opts),
    do: dispatch_browser_request(conn, :show, MagicLoginController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/login/magic/confirm"} = conn, _opts),
    do: dispatch_browser_request(conn, :confirm, MagicLoginController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/login"} = conn, _opts),
    do: dispatch_browser_request(conn, :create, PasswordSessionController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/session/protected"} = conn, _opts),
    do: dispatch_browser_request(conn, :protected, PasswordSessionController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/session/manage"} = conn, _opts),
    do: dispatch_browser_request(conn, :show, NewYouWeb.SessionManagementController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/session/manage/all"} = conn, _opts),
    do: dispatch_browser_request(conn, :confirm_all, NewYouWeb.SessionManagementController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/session/manage/all"} = conn, _opts),
    do: dispatch_browser_request(conn, :revoke_all, NewYouWeb.SessionManagementController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/session/manage/revoke"} = conn, _opts),
    do: dispatch_browser_request(conn, :revoke, NewYouWeb.SessionManagementController)

  defp dispatch(
         %Plug.Conn{method: "POST", request_path: "/session/manage/devices"} = conn,
         _opts
       ),
       do: dispatch_browser_request(conn, :manage_device, NewYouWeb.SessionManagementController)

  defp dispatch(%Plug.Conn{method: "POST", request_path: "/session/logout"} = conn, _opts),
    do: dispatch_browser_request(conn, :logout, PasswordSessionController)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/legal/terms"} = conn, _opts),
    do: dispatch_browser_request(conn, :terms)

  defp dispatch(%Plug.Conn{method: "GET", request_path: "/legal/privacy"} = conn, _opts),
    do: dispatch_browser_request(conn, :privacy)

  if Mix.env() in [:dev, :test] do
    defp dispatch(%Plug.Conn{method: "GET", request_path: path} = conn, _)
         when path in ["/en", "/af"],
         do: dispatch_browser_request(conn, :show, NewYouWeb.PublicHomeController)

    defp dispatch(%Plug.Conn{method: "POST", request_path: "/language"} = conn, _),
      do: dispatch_browser_request(conn, :language, NewYouWeb.PublicHomeController)

    defp dispatch(
           %Plug.Conn{method: method, request_path: "/dev/support/account-access"} = conn,
           _opts
         )
         when method in ["GET", "POST"] do
      action = if method == "POST", do: :lookup, else: :show
      dispatch_browser_request(conn, action, NewYouWeb.SupportLookupController)
    end

    defp dispatch(
           %Plug.Conn{method: "GET", request_path: "/dev/support/reconciliation"} = conn,
           _opts
         ) do
      dispatch_browser_request(conn, :show, NewYouWeb.ReconciliationController)
    end

    defp dispatch(
           %Plug.Conn{method: "POST", request_path: "/dev/support/reconciliation"} = conn,
           _opts
         ) do
      if Plug.Conn.get_req_header(conn, "x-newyou-operator-request") == ["1"] do
        dispatch_browser_request(conn, :submit, NewYouWeb.ReconciliationController)
      else
        fail_closed_response(conn, 403)
      end
    end

    defp dispatch(
           %Plug.Conn{method: "GET", request_path: path, query_string: ""} = conn,
           _opts
         )
         when path in ["/dev/learn", "/dev/learn/studio"] do
      conn = Plug.Conn.fetch_cookies(conn, signed: ~w(learning_workspace))
      id = conn.cookies["learning_workspace"] || Ash.UUID.generate()

      conn
      |> Plug.Conn.put_resp_cookie("learning_workspace", id,
        sign: true,
        http_only: true,
        path: "/dev/learn",
        same_site: "Strict",
        max_age: 2_592_000
      )
      |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")
      |> NewYouWeb.DesignSystemBoundary.render(%{"workspace" => id})
    end

    defp dispatch(%Plug.Conn{method: "GET", request_path: path} = conn, _opts)
         when path in [
                "/dev/design-system",
                "/dev/design-system/preview",
                "/dev/dashboard",
                "/dev/participant",
                "/dev/participant/week",
                "/dev/participant/track",
                "/dev/participant/progress",
                "/dev/participant/health",
                "/dev/participant/care",
                "/dev/operations",
                "/dev/operations/participants",
                "/dev/operations/health",
                "/dev/operations/food",
                "/dev/operations/recipes",
                "/dev/operations/nutrition",
                "/dev/operations/plans",
                "/dev/operations/safety",
                "/dev/operations/care",
                "/dev/frames",
                "/dev/frames/preview"
              ] do
      NewYouWeb.DesignSystemBoundary.render(conn)
    end
  end

  if Mix.env() == :test do
    defp dispatch(
           %Plug.Conn{
             method: method,
             request_path: "/operations/methodology/" <> locale,
             query_string: ""
           } = conn,
           _
         )
         when locale in ["en", "af"] and method in ["GET", "POST"] do
      conn
      |> Plug.Conn.assign(:page_language, locale)
      |> dispatch_browser_request(
        if(method == "GET", do: :index, else: :submit),
        NewYouWeb.MethodologyController
      )
    end

    defp dispatch(
           %Plug.Conn{
             method: method,
             request_path: "/health-fixture/" <> locale,
             query_string: ""
           } =
             conn,
           _
         )
         when locale in ["en", "af"] and method in ["GET", "POST"] do
      conn
      |> Plug.Conn.assign(:page_language, locale)
      |> dispatch_browser_request(
        if(method == "GET", do: :show, else: :submit),
        NewYouWeb.HealthFixtureController
      )
    end

    defp dispatch(
           %Plug.Conn{
             method: method,
             request_path: "/temperament/" <> <<locale::binary-size(2), rest::binary>>,
             query_string: ""
           } = conn,
           _
         )
         when locale in ["en", "af"] and
                ((method == "GET" and rest in ["", "/pause"]) or
                   (method == "POST" and rest in ["", "/continue"])) do
      action =
        case {method, rest} do
          {"POST", _} -> :submit
          {"GET", "/pause"} -> :pause
          _ -> :show
        end

      conn
      |> Plug.Conn.assign(:page_language, locale)
      |> dispatch_browser_request(action, NewYouWeb.DeclaredProfileController)
    end

    defp dispatch(
           %Plug.Conn{
             method: "GET",
             request_path: "/participant/" <> <<locale::binary-size(2), rest::binary>>,
             query_string: ""
           } = conn,
           _
         )
         when locale in ["en", "af"] and rest in ["", "/assessment"] do
      view = if rest == "", do: "home", else: "assessment"
      dispatch_browser_request(conn, {locale, view}, NewYouWeb.AssessmentJourneyTransport)
    end

    defp dispatch(
           %Plug.Conn{
             method: "GET",
             request_path: "/participant-external/" <> <<locale::binary-size(2), rest::binary>>,
             query_string: ""
           } = conn,
           _
         )
         when locale in ["en", "af"] and rest in ["", "/assessment"] do
      view = if rest == "", do: "home", else: "assessment"

      dispatch_browser_request(
        conn,
        {:external, locale, view},
        NewYouWeb.AssessmentJourneyTransport
      )
    end

    defp dispatch(%Plug.Conn{method: method, request_path: path} = conn, _)
         when (method == "GET" and path in ["/operations", "/operations/studio"]) or
                (method == "POST" and path == "/operations/studio") do
      if NewYou.Identity.Studio.enabled?() do
        dispatch_browser_request(conn, path, NewYouWeb.StudioTransport)
      else
        fail_closed_response(conn, 404)
      end
    end

    defp dispatch(
           %Plug.Conn{method: "GET", request_path: "/operations/pricing", query_string: ""} = conn,
           _
         ) do
      NewYou.Repo.without_query_telemetry(fn ->
        conn
        |> Plug.Conn.put_resp_header("cache-control", "no-store")
        |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")
        |> dispatch_browser_request(:index, NewYouWeb.PricingTransport)
      end)
      |> scrub_support_response()
    end

    # Matches the exact request_path the privacy wrapper admits. path_info drops
    # empty segments, so "/en/" or "//dev/..." aliases must not reach this clause.
    defp dispatch(%Plug.Conn{method: method, request_path: path} = conn, _opts)
         when method in ["GET", "POST"] and
                path in ["/dev/operator/commercial-case/en", "/dev/operator/commercial-case/af"] do
      action = if method == "POST", do: :submit, else: :show
      dispatch_browser_request(conn, action, NewYouWeb.CommercialCaseController)
    end

    defp dispatch(
           %Plug.Conn{method: "GET", path_info: ["checkout", locale], query_string: ""} = conn,
           _
         ) do
      fixture_checkout_request(conn, :offers, %{"locale" => locale})
    end

    defp dispatch(
           %Plug.Conn{method: "POST", path_info: ["checkout", locale, action], query_string: ""} =
             conn,
           _
         )
         when action in ["review", "accept"] do
      action = if action == "review", do: :review, else: :accept
      fixture_checkout_request(conn, action, %{"locale" => locale})
    end

    defp dispatch(
           %Plug.Conn{
             method: "POST",
             path_info: ["checkout", locale, "status", id, "handoff"],
             query_string: ""
           } = conn,
           _
         ) do
      response = fixture_checkout_request(conn, :handoff, %{"locale" => locale, "id" => id})

      # Location has already been sent. Stop metadata must not retain the capability.
      %{response | resp_headers: Enum.reject(response.resp_headers, &(elem(&1, 0) == "location"))}
    end

    defp dispatch(
           %Plug.Conn{
             method: "GET",
             path_info: ["checkout", locale, "status", id],
             query_string: ""
           } = conn,
           _opts
         ) do
      conn = %{conn | params: %{"locale" => locale, "id" => id}}

      NewYou.Repo.without_query_telemetry(fn ->
        dispatch_browser_request(conn, :show, NewYouWeb.CheckoutStatusController)
      end)
      |> scrub_support_response()
    end
  end

  # Every current browser route is dispatched above. A Router fallback would
  # expose session-bearing connections through dispatch or error telemetry.
  defp dispatch(%Plug.Conn{} = conn, _opts), do: fail_closed_response(conn, 404)

  if Mix.env() in [:dev, :test] do
    # Bandit publishes the returned, already-sent connection in request-stop
    # metadata. The session and CSRF callbacks have run before we clear it.
    defp scrub_support_response(conn) do
      %{
        conn
        | assigns: %{},
          body_params: %{},
          params: %{},
          private: %{},
          cookies: %{},
          query_params: %{},
          query_string: "",
          req_cookies: %{},
          req_headers: [],
          resp_cookies: %{},
          resp_headers: Enum.reject(conn.resp_headers, fn {name, _} -> name == "set-cookie" end),
          secret_key_base: nil
      }
    end
  end

  if Mix.env() == :test do
    defp fixture_checkout_request(conn, action, path) do
      conn = %{conn | params: Map.merge(conn.body_params, path)}

      NewYou.Repo.without_query_telemetry(fn ->
        dispatch_browser_request(conn, action, NewYouWeb.CheckoutController)
      end)
      |> scrub_support_response()
    end
  end

  defp dispatch_browser_request(conn, action, controller \\ RegistrationController) do
    conn
    |> Plug.Conn.fetch_query_params()
    |> Phoenix.Controller.accepts(["html"])
    |> Plug.Conn.fetch_session()
    |> Phoenix.LiveView.Router.fetch_live_flash([])
    |> Phoenix.Controller.put_root_layout(html: {NewYouWeb.Layouts, :root})
    |> Plug.CSRFProtection.call(Plug.CSRFProtection.init([]))
    |> Phoenix.Controller.put_secure_browser_headers()
    |> controller.call(action)
  rescue
    error ->
      log_browser_failure(error.__struct__)

      fail_closed_response(
        conn,
        if(match?(%Plug.CSRFProtection.InvalidCSRFTokenError{}, error), do: 403, else: 500)
      )
  catch
    kind, _reason ->
      log_browser_failure(kind)
      fail_closed_response(conn, 500)
  end

  defp fail_closed_response(conn, status) do
    conn
    |> Phoenix.Controller.put_secure_browser_headers()
    |> Plug.Conn.send_resp(status, "")
  end

  defp log_browser_failure(error_kind) do
    require Logger
    Logger.error("WELL-52 browser action failed (#{inspect(error_kind)})")
  end
end
