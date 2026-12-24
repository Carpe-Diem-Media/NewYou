if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntakeBrowserTest do
    use ExUnit.Case, async: false
    import Plug.Conn
    import Plug.Test
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    defp request(ctx, method, locale, input \\ %{}) do
      method
      |> conn("/intake-lab", input)
      |> put_private(:fp004_lab_context, %{
        subject: ctx.subject,
        credentials: ctx.credentials,
        locale: locale
      })
      |> FP004Lab.IntakeBrowser.call([])
    end

    defp operation(conn) do
      [_, id] = Regex.run(~r/name="operation_id" value="([0-9a-f-]+)"/, conn.resp_body)
      id
    end

    defp form(conn, value) do
      [_, basis] = Regex.run(~r/name="basis" value="([^"]+)"/, conn.resp_body)
      %{"operation_id" => operation(conn), "basis" => basis, "value" => value}
    end

    defp assert_private(conn) do
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "set-cookie") == []
      assert get_resp_header(conn, "location") == []
    end

    test "a native form confirms only an owner-backed save and resumes across fresh requests",
         c do
      first = request(c, :get, "en")
      assert first.status == 200
      assert_private(first)
      assert first.resp_body =~ ~s(<html lang="en">)
      assert first.resp_body =~ ~s(<form method="post">)
      assert first.resp_body =~ ~s(<legend>)
      refute first.resp_body =~ ~s(data-state="saved")
      refute Enum.any?(Map.values(c.credentials), &String.contains?(first.resp_body, &1))

      params = form(first, "negative")

      for _ <- 1..2 do
        acknowledged = request(c, :post, "en", params)
        assert acknowledged.status == 200
        assert_private(acknowledged)
        assert acknowledged.resp_body =~ ~s(data-state="saved")
        assert acknowledged.resp_body =~ ~s(data-revision="1")
      end

      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
      resumed = request(c, :get, "af")
      assert resumed.status == 200
      assert resumed.resp_body =~ ~s(<html lang="af">)
      assert resumed.resp_body =~ ~s(data-state="resumed")
      assert resumed.resp_body =~ ~s(data-revision="1")
    end

    test "unavailable locale, withdrawn grant, and failed save never acknowledge work", c do
      assert %{status: 404, resp_body: ""} = request(c, :get, "xx")
      first = request(c, :get, "en")
      params = form(first, "synthetic-invalid")
      invalid = request(c, :post, "en", params)
      assert invalid.status == 422
      assert invalid.resp_body =~ ~s(role="alert")
      refute invalid.resp_body =~ "synthetic-invalid"
      refute invalid.resp_body =~ ~s(data-state="saved")
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)

      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert %{status: 404, resp_body: ""} = request(c, :get, "en")

      assert %{status: 404, resp_body: ""} =
               request(c, :post, "en", %{params | "value" => "negative"})
    end

    test "fresh unchanged submit is a no-op; changing an answer replaces only the rendered parent",
         c do
      first = request(c, :get, "en")
      accepted = request(c, :post, "en", form(first, "negative"))
      assert accepted.status == 200
      stale_edit = form(accepted, "unknown")

      resumed = request(c, :get, "af")
      unchanged = request(c, :post, "af", form(resumed, "negative"))
      assert unchanged.status == 200
      assert unchanged.resp_body =~ ~s(data-state="unchanged")
      assert {:ok, [original]} = FP004Lab.history(c.subject, c.credentials)

      edit = form(unchanged, "present")

      for _ <- 1..2 do
        assert %{status: 200, resp_body: body} = request(c, :post, "af", edit)
        assert body =~ ~s(data-state="saved")
      end

      assert %{status: 409} = request(c, :post, "en", stale_edit)
      assert {:ok, [^original, correction]} = FP004Lab.history(c.subject, c.credentials)
      assert correction.parent_id == original.id
      assert correction.kind == :correction
      assert correction.value == "present"
      assert request(c, :get, "en").resp_body =~ ~s(value="present" checked)
    end

    test "an old retry cannot report its historical assertion as the current saved one", c do
      first = form(request(c, :get, "en"), "negative")
      saved = request(c, :post, "en", first)
      changed = request(c, :post, "en", form(saved, "present"))
      restored = request(c, :post, "en", form(changed, "negative"))
      assert restored.resp_body =~ ~s(data-state="saved")

      replay = request(c, :post, "en", first)
      assert replay.status == 200
      assert replay.resp_body =~ ~s(data-state="resumed")
      assert {:ok, [_, _, _]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "a stale empty form cannot write when the answer returns to missing", c do
      stale = form(request(c, :get, "en"), "unknown")
      good = form(request(c, :get, "en"), "negative")
      assert %{status: 200} = request(c, :post, "en", good)
      {:ok, [event]} = FP004Lab.history(c.subject, c.credentials)

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, event.id, :remove, :fixture_basis, nil, 0)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, event.id, 1)
      refute form(request(c, :get, "en"), "unknown")["basis"] == stale["basis"]
      assert %{status: 409} = request(c, :post, "en", stale)
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
    end

    test "unchanged operations bind the exact request without a second assertion", c do
      first = form(request(c, :get, "en"), "negative")
      accepted = request(c, :post, "en", first)
      noop = form(accepted, "negative")
      assert request(c, :post, "en", noop).resp_body =~ ~s(data-state="unchanged")
      assert request(c, :post, "en", noop).resp_body =~ ~s(data-state="unchanged")

      assert {:error, :denied} =
               FP004Lab.write(c.subject, c.credentials, %{
                 c.input
                 | operation_id: noop["operation_id"]
               })

      assert %{status: 409} = request(c, :post, "en", %{noop | "value" => "unknown"})
      changed = request(c, :post, "en", form(request(c, :get, "en"), "present"))
      assert changed.resp_body =~ ~s(data-state="saved")
      assert request(c, :post, "en", noop).resp_body =~ ~s(data-state="resumed")
      assert {:ok, [_, _]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "form basis is owner-bound and erased operation IDs cannot be claimed by a no-op", c do
      other = FP004Lab.Fixture.subject()

      refute form(request(other, :get, "en"), "unknown")["basis"] ==
               form(request(c, :get, "en"), "unknown")["basis"]

      {:ok, old} = FP004Lab.write(c.subject, c.credentials, c.input)
      {:ok, 1} = FP004Lab.set_policy(c.subject, c.owner, old.id, :remove, :fixture_basis, nil, 0)
      :ok = FP004Lab.dispose(c.subject, c.owner, old.id, 1)
      saved = request(c, :post, "en", form(request(c, :get, "en"), "negative"))
      duplicate = %{form(saved, "negative") | "operation_id" => c.input.operation_id}
      assert %{status: 409} = request(c, :post, "en", duplicate)
      assert {:ok, []} = Ash.read(FP004Lab.FormReceipt, authorize?: true)
    end

    test "a changed retry cannot overwrite the earlier owner result", c do
      first = request(c, :get, "en")
      params = form(first, "negative")
      assert %{status: 200} = request(c, :post, "en", params)

      mismatch = request(c, :post, "en", %{params | "value" => "present"})
      assert mismatch.status == 409
      refute mismatch.resp_body =~ ~s(data-state="saved")
      assert mismatch.resp_body =~ ~s(data-revision="1")
      assert {:ok, [%{value: "negative"}]} = FP004Lab.history(c.subject, c.credentials)
    end
  end
end
