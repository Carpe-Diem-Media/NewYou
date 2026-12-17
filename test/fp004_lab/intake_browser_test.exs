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
      |> then(&apply(NewYou.FP004Lab.IntakeBrowser, :call, [&1, []]))
    end

    defp operation(conn) do
      [_, id] = Regex.run(~r/name="operation_id" value="([0-9a-f-]+)"/, conn.resp_body)
      id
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

      params = %{"operation_id" => operation(first), "value" => "negative"}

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
      params = %{"operation_id" => operation(first), "value" => "synthetic-invalid"}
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

    test "a changed retry cannot overwrite the earlier owner result", c do
      first = request(c, :get, "en")
      params = %{"operation_id" => operation(first), "value" => "negative"}
      assert %{status: 200} = request(c, :post, "en", params)

      mismatch = request(c, :post, "en", %{params | "value" => "present"})
      assert mismatch.status == 409
      refute mismatch.resp_body =~ ~s(data-state="saved")
      assert mismatch.resp_body =~ ~s(data-revision="1")
      assert {:ok, [%{value: "negative"}]} = FP004Lab.history(c.subject, c.credentials)
    end
  end
end
