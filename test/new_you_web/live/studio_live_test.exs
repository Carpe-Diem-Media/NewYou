if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYouWeb.StudioLiveTest do
    use NewYouWeb.ConnCase, async: false
    import Phoenix.LiveViewTest

    alias NewYou.{Identity, Programmes}
    alias NewYou.Identity.Studio
    alias NewYou.Proof.{P813HoldFixture, PrivilegedAccessSeam}

    setup do
      System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
      :ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))

      for {key, value} <- [
            studio_proof_enabled: true,
            fp001_development_entry: true,
            identity_registration_binding_keys: %{
              active_version: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            },
            identity_mfa_keyring: %{
              active_version: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            },
            identity_token_signing_secret: :crypto.strong_rand_bytes(32),
            communications_keyring: %{
              active: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            }
          ] do
        previous = Application.fetch_env(:new_you, key)
        Application.put_env(:new_you, key, value)

        on_exit(fn ->
          case previous do
            {:ok, old} -> Application.put_env(:new_you, key, old)
            :error -> Application.delete_env(:new_you, key)
          end
        end)
      end

      :ok
    end

    test "direct Studio entry without staff authority returns to the sessionless preview", %{
      conn: conn
    } do
      {:ok, preview, _} = live(conn, "/dev/operations")
      assert has_element?(preview, "#dashboard-preview", "Command centre")
      refute has_element?(preview, "a[href='/operations/studio']")

      assert {:error, {:redirect, %{to: "/dev/operations"}}} =
               live(conn, "/operations/studio")
    end

    test "Operations links only assigned authors to their Programmes", %{conn: conn} do
      writer = P813HoldFixture.factor_member()
      {:ok, :ok} = elevate(writer, :studio_authoring)
      conn = signed_in(conn, writer, "en")
      {:ok, overview, _} = live(conn, "/operations")
      refute has_element?(overview, "a[href='/operations/studio']")
      assert {:error, {:redirect, %{to: "/login?locale=en"}}} = live(conn, "/operations/studio")
      {a, revoke} = assign_programme(writer)
      {:ok, overview, _} = live(conn, "/operations")
      assert has_element?(overview, "a[href='/operations/studio']")
      {:ok, view, _} = live(conn, "/operations/studio")
      assert has_element?(view, "button[phx-value-id='#{a}']")
      view |> element("button[phx-value-id='#{a}']") |> render_click()
      request = intent(view)
      assert submit(conn, request, "First") =~ "Private working name changed."
      assert submit(conn, request, "First") =~ "First"
      assert submit(conn, request, "Changed") =~ "Check the private working name."
      assert {:ok, %{working_name: "First"}} = Programmes.read_assigned(writer.credentials, a)
      {b, _} = assign_programme(writer)
      {:ok, view, _} = live(conn, "/operations/studio")
      assert has_element?(view, "button[phx-value-id='#{b}']")
      render_click(view, "select", %{"id" => a})
      assert render(view) =~ "First"
      pending = intent(view)
      assert {:ok, _} = revoke.()
      render_click(view, "select", %{"id" => a})
      refute render(view) =~ "First"
      refute render(view) =~ b
      refute has_element?(view, "[data-studio-rename]")

      assert redirected_to(post(conn, "/operations/studio", params(pending, "Denied"))) ==
               "/login?locale=en"

      assert {:error, {:redirect, %{to: "/login?locale=en"}}} = live(conn, "/operations/studio")
      {:ok, :ok} = elevate(writer, :studio_authoring)
      {:ok, recovered, html} = live(conn, "/operations/studio")
      refute html =~ a
      refute html =~ "First"
      assert html =~ b
      render_click(recovered, "select", %{"id" => b})
      assert submit(conn, intent(recovered), "Second") =~ "Second"
      assert {:ok, %{working_name: "First"}} = Programmes.fixture_state(a)
      assert {:ok, %{working_name: "Second"}} = Programmes.read_assigned(writer.credentials, b)
      render_click(recovered, "select", %{"id" => a})
      refute has_element?(recovered, "[data-studio-rename]")
      refute render(recovered) =~ a
    end

    test "private name confirmation respects trimming and the original receipt", %{conn: conn} do
      writer = P813HoldFixture.factor_member()
      {:ok, :ok} = elevate(writer, :studio_authoring)
      {id, _} = assign_programme(writer)
      conn = signed_in(conn, writer, "en")
      {:ok, view, _} = live(conn, "/operations/studio")
      render_click(view, "select", %{"id" => id})
      request = intent(view)
      assert submit(conn, request, "Draft ") =~ "Private working name changed."
      assert {:ok, %{working_name: "Draft"}} = Programmes.read_assigned(writer.credentials, id)
      assert submit(conn, request, "Draft ") =~ "Private working name changed."
      assert submit(conn, request, "Draft") =~ "Check the private working name."
      render_click(view, "select", %{"id" => id})
      assert submit(conn, intent(view), "Later") =~ "Private working name changed."
      assert submit(conn, request, "Draft ") =~ "Check the private working name."
      assert {:ok, %{working_name: "Later"}} = Programmes.read_assigned(writer.credentials, id)
    end

    test "copy withdrawal, restricted returns and disablement close outstanding requests", %{
      conn: conn
    } do
      writer = P813HoldFixture.factor_member()
      {:ok, :ok} = elevate(writer, :studio_authoring)
      {id, _} = assign_programme(writer)
      conn = signed_in(conn, writer, "af")

      for {key, value} <- [
            studio_copy: nil,
            restricted_account_entries: [],
            studio_proof_enabled: false
          ] do
        {:ok, view, _} = live(conn, "/operations/studio")
        render_click(view, "select", %{"id" => id})
        request = intent(view)
        assert render(view) =~ "Privaat werknaam"

        previous = Application.fetch_env(:new_you, key)

        try do
          Application.put_env(:new_you, key, value)
          response = post(conn, "/operations/studio", params(request, "Refused"))
          assert response.status in [302, 404]

          for path <- ["/operations", "/operations/studio"] do
            assert get(conn, path).status in [302, 404]
          end

          if key == :studio_copy do
            assert {:error, {:redirect, %{to: "/login?locale=af"}}} =
                     render_click(view, "select", %{"id" => id})
          else
            render_click(view, "select", %{"id" => id})
            refute has_element?(view, "[data-studio-rename]")
          end
        after
          case previous do
            {:ok, old} -> Application.put_env(:new_you, key, old)
            :error -> Application.delete_env(:new_you, key)
          end
        end
      end

      assert {:ok, %{working_name: nil}} = Programmes.fixture_state(id)
    end

    test "owner views and POST data stay out of request and LiveView diagnostics", %{conn: conn} do
      writer = P813HoldFixture.factor_member()
      {:ok, :ok} = elevate(writer, :studio_authoring)
      {id, _} = assign_programme(writer)
      conn = signed_in(conn, writer, "en")

      events =
        for op <- [:mount, :handle_event],
            phase <- [:start, :stop],
            do: [:phoenix, :live_view, op, phase]

      ref = make_ref()
      name = "Synthetic private marker"

      :ok =
        :telemetry.attach_many(
          ref,
          [[:phoenix, :endpoint, :stop] | events],
          &__MODULE__.observe/4,
          {self(), [name, writer.credentials.token]}
        )

      try do
        {:ok, view, _} = live(conn, "/operations/studio")
        render_click(view, "select", %{"id" => id})
        assert submit(conn, intent(view), name) =~ name
        {:ok, loaded, _} = live(conn, "/operations/studio")
        assert render_click(loaded, "select", %{"id" => id}) =~ name
        for event <- events, do: assert_receive({:safe, ^event})
        assert_receive {:safe, [:phoenix, :endpoint, :stop]}
        refute_received {:leak, _}
      after
        :telemetry.detach(ref)
      end
    end

    def observe(event, _, metadata, {test, private}) do
      bytes = :erlang.term_to_binary(metadata)
      send(test, {if(String.contains?(bytes, private), do: :leak, else: :safe), event})
    end

    defp signed_in(conn, writer, locale),
      do:
        init_test_session(conn, %{
          identity_session_id: writer.credentials.session_id,
          identity_token: writer.credentials.token,
          identity_locale: locale
        })

    defp intent(view),
      do:
        render(view)
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-studio-rename] input[name=request]")
        |> LazyHTML.attribute("value")
        |> hd()

    defp params(request, name),
      do: %{"request" => request, "_csrf_token" => "test", "working_name" => name}

    defp submit(conn, request, name),
      do: post(conn, "/operations/studio", params(request, name)) |> html_response(200)

    if System.get_env("BROWSER_TOOLS_ROOT") do
      test "Chrome uses scoped Operations in both languages across access loss" do
        Mix.Task.run("assets.build")
        {:ok, server} = Bandit.start_link(plug: NewYouWeb.Endpoint, ip: {127, 0, 0, 1}, port: 0)
        {:ok, {_, port}} = ThousandIsland.listener_info(server)

        try do
          for locale <- ["en", "af"] do
            writer = P813HoldFixture.factor_member()
            {:ok, :ok} = elevate(writer, :studio_authoring)
            {a, revoke} = assign_programme(writer)
            {b, _} = assign_programme(writer)
            cookie = cookie(writer.credentials, locale)
            learner = cookie(P813HoldFixture.member().credentials, locale)

            runner =
              Port.open({:spawn_executable, System.find_executable("node")}, [
                :binary,
                :exit_status,
                {:line, 200},
                args: ["test/assets/studio_browser.mjs"]
              ])

            Port.command(
              runner,
              Jason.encode!(%{
                port: port,
                cookie: cookie,
                learner: learner,
                locale: locale,
                a: a,
                b: b
              }) <> "\n"
            )

            assert_receive {^runner, {:data, {:eol, "revoke"}}}, 15000
            assert {:ok, _} = revoke.()
            Port.command(runner, "ok\n")
            assert_receive {^runner, {:data, {:eol, "renew"}}}, 10000
            {:ok, :ok} = elevate(writer, :studio_authoring)
            Port.command(runner, "ok\n")
            assert_receive {^runner, {:data, {:eol, "passed"}}}, 10000
            assert_receive {^runner, {:exit_status, 0}}, 5000

            assert {:ok, %{working_name: "Synthetic B"}} =
                     Programmes.read_assigned(writer.credentials, b)
          end
        after
          Supervisor.stop(server)
        end
      end

      defp cookie(credentials, locale) do
        options =
          Plug.Session.init(
            store: :cookie,
            key: "_new_you_key",
            signing_salt: "4mVDyeX6",
            encryption_salt: "identity-session-v1",
            same_site: "Lax",
            http_only: true,
            secure: true
          )

        conn = %{
          Plug.Test.conn(:get, "/")
          | secret_key_base: NewYouWeb.Endpoint.config(:secret_key_base)
        }

        conn =
          conn
          |> Plug.Session.call(options)
          |> fetch_session()
          |> put_session(:identity_session_id, credentials.session_id)
          |> put_session(:identity_token, credentials.token)
          |> put_session(:identity_locale, locale)
          |> send_resp(200, "")

        conn.resp_cookies["_new_you_key"].value
      end
    end

    defp assign_programme(writer) do
      {:ok, id} = Programmes.establish_fixture(Ecto.UUID.generate())
      manager = P813HoldFixture.factor_member()
      revoker = P813HoldFixture.factor_member()
      root = P813HoldFixture.member()
      {:ok, approve} = Studio.provision(manager.id, root.id, id, :approve)
      {:ok, revoke} = Studio.provision(revoker.id, root.id, id, :revoke)
      {:ok, :ok} = elevate(manager, :studio_management)
      {:ok, :ok} = elevate(revoker, :studio_management)

      {:ok, decision} =
        Studio.approve(
          manager.credentials,
          approve,
          writer.id,
          id,
          DateTime.add(DateTime.utc_now(), 600)
        )

      {:ok, grant} = Studio.issue(manager.credentials, approve, decision, id)
      {id, fn -> Studio.revoke(revoker.credentials, revoke, grant, id) end}
    end

    defp elevate(member, purpose) do
      time = PrivilegedAccessSeam.timestamp() + 30
      Process.put(PrivilegedAccessSeam, time)
      code = NimbleTOTP.verification_code(member.secret, time: time)
      Identity.step_up_privileged(member.credentials, member.password, code, purpose)
    end
  end
end
