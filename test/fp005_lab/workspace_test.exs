if System.get_env("FP005_WORKSPACE") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.WorkspaceTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Local, Workspace}
    alias NewYou.Commerce.SyntheticCorrection
    alias NewYou.FP004Lab.HeldRight
    require Ash.Query

    setup_all do
      Demo.migrate()
    end

    @tag timeout: :infinity
    test "a paid participant uses the same published plan through reload, pause and withdrawal" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        case System.get_env("FP005_CASE") do
          "edition" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            assert {:ok, %{days: days, title: title}} = Workspace.view(ctx, :participant)
            assert length(days) == 7

            assert {:ok, 3} =
                     Workspace.command(ctx, :editor, 2, %{
                       "action" => "save",
                       "en" => "Later edition",
                       "af" => "Latere uitgawe"
                     })

            assert {:ok, 4} = Workspace.command(ctx, :reviewer, 3, %{"action" => "approve_en"})
            assert {:ok, 5} = Workspace.command(ctx, :reviewer, 4, %{"action" => "approve_af"})
            assert {:ok, 6} = Workspace.command(ctx, :publisher, 5, %{"action" => "publish"})
            assert {:ok, 7} = Workspace.command(ctx, :participant, 6, %{"action" => "reassess"})
            assert {:ok, 8} = Workspace.command(ctx, :publisher, 7, %{"action" => "withdraw"})

            assert {:ok, %{status: :delivered, days: ^days, title: ^title, published: false}} =
                     Workspace.view(ctx, :participant)

            assert {:error, :denied} =
                     Workspace.command(ctx, :participant, 8, %{"action" => "regenerate"})

            assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "activate"})

            assert {:ok, %{status: :active, days: ^days, title: ^title}} =
                     Workspace.view(ctx, :participant)

          "recovery" ->
            recover_safety(ctx)

          "scoped_recovery" ->
            isolate_recovery(ctx, Demo.second_purchase())

          "purchases" ->
            isolate_purchases(ctx, Demo.second_purchase())

          "interruption" ->
            recover_settlement(ctx)

          "refund" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "b"
                     })

            assert {:ok, %{status: :wellness}} = Workspace.view(ctx, :participant)
            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "refund"})
            assert {:ok, %{status: :refund_pending}} = Workspace.view(ctx, :participant)

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 2, %{"action" => "generate"})

            assert {:ok, _} = Workspace.settle(ctx, 2)
            assert {:ok, %{status: :refunded, days: []}} = Workspace.view(ctx, :participant)
            assert {:ok, :closed} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)
            assert {:error, :stale} = Workspace.settle(ctx, 2)

          "health" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            {:ok, _} =
              NewYou.FP004Lab.write(
                ctx.subject,
                ctx.health,
                Demo.observation_input("synthetic-b")
              )

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

            assert {:ok, :held} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)

          _ ->
            exercise(ctx)
        end
      end)
    end

    defp recover_safety(ctx) do
      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{
                 "action" => "intake",
                 "choice" => "a"
               })

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "revise"})

      assert {:ok, 3} =
               Workspace.command(ctx, :participant, 2, %{
                 "action" => "intake",
                 "choice" => "a",
                 "exclude" => "oats"
               })

      assert {:error, :stale} =
               Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

      assert {:ok, 4} = Workspace.command(ctx, :participant, 3, %{"action" => "generate"})
      assert {:ok, %{days: days}} = Workspace.view(ctx, :participant)
      refute Enum.any?(days, fn d -> "Oats and apple" in d.meals end)
      assert {:ok, 5} = Workspace.command(ctx, :participant, 4, %{"action" => "activate"})

      assert {:ok, 6} =
               Workspace.command(ctx, :participant, 5, %{"action" => "safety_update"})

      assert {:ok, %{status: :safety_hold, days: []}} = Workspace.view(ctx, :participant)
      assert {:error, _} = Workspace.command(ctx, :participant, 6, %{"action" => "resume"})

      assert {:error, :correction_required} =
               Workspace.command(ctx, :participant, 6, %{"action" => "recheck"})

      assert {:error, :denied} =
               Workspace.command(ctx, :participant, 6, %{"action" => "refund"})

      assert {:ok, 7} =
               Workspace.command(ctx, :participant, 6, %{"action" => "correct_observation"})

      assert {:ok, 8} = Workspace.command(ctx, :participant, 7, %{"action" => "recheck"})
      assert {:ok, %{status: :paused}} = Workspace.view(ctx, :participant)
      assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "resume"})
    end

    # Recovery may advance only the protocol scope owned by its own purchase.
    defp isolate_recovery(ctx, other) do
      refute {ctx.scope, ctx.owner} == {other.scope, other.owner}

      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
      assert {:ok, %{status: :delivered} = untouched} = Workspace.view(ctx, :participant)

      recover_safety(other)

      assert {:ok, ^untouched} = Workspace.view(ctx, :participant)
      assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})
    end

    defp request_refund(ctx) do
      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "b"})

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "refund"})
    end

    defp isolate_purchases(ctx, other) do
      refute ctx.purchase_id == other.purchase_id
      refute ctx.health.right == other.health.right
      request_refund(ctx)
      assert {:ok, pending} = Workspace.view(ctx, :participant)
      assert {:ok, untouched} = Workspace.view(other, :participant)

      for role <- [:participant, :editor] do
        assert {:error, _} = Workspace.command(ctx, role, 2, %{"action" => "settle"})
      end

      assert {:error, :denied} = Workspace.settle(%{ctx | correction: other.correction}, 2)
      assert {:ok, ^pending} = Workspace.view(ctx, :participant)
      assert {:ok, ^untouched} = Workspace.view(other, :participant)

      for purchase <- [ctx, other] do
        assert {:ok, :held} = HeldRight.observe(purchase.session, purchase.grant)
        assert effects(purchase) == []
      end

      assert {:ok, 4} = Workspace.settle(ctx, 2)
      assert {:error, _} = Workspace.settle(ctx, 4)
      assert {:ok, :closed} = HeldRight.observe(ctx.session, ctx.grant)
      assert [%{acknowledged_at: at, amount_minor: 39_900}] = effects(ctx)
      refute is_nil(at)
      assert {:ok, :held} = HeldRight.observe(other.session, other.grant)
      assert {:ok, ^untouched} = Workspace.view(other, :participant)
      assert effects(other) == []
    end

    defp recover_settlement(ctx) do
      request_refund(ctx)
      form = commerce(ctx, :get)
      rejected = commerce(ctx, :post, "invalid")
      assert rejected.status == 409
      assert rejected.resp_body =~ "Changes weren’t saved."
      assert rejected.resp_body =~ "Nie gestoor nie."
      assert effects(ctx) == []

      interrupted = commerce(Map.put(ctx, :interrupt_after_prepare, true), :post, token(form))
      assert interrupted.status == 503
      assert interrupted.resp_body =~ "Settlement could not be confirmed."
      assert interrupted.resp_body =~ "Afhandeling kon nie bevestig word nie."
      assert interrupted.resp_body =~ ~s(href="/")
      refute interrupted.resp_body =~ "<form"
      refute interrupted.resp_body =~ "token"
      refute interrupted.resp_body =~ ctx.purchase_id
      refute interrupted.resp_body =~ "delivery_unavailable"
      refute interrupted.resp_body =~ "Changes weren’t saved."
      refute interrupted.resp_body =~ "Nie gestoor nie."

      assert [%{id: id, acknowledged_at: nil}] = effects(ctx)
      assert {:ok, %{status: :settling, version: 3}} = Workspace.view(ctx, :commerce)
      pending = commerce(ctx, :get)
      assert pending.resp_body =~ "Reconcile the pending correction"
      assert commerce(ctx, :post, token(pending)).status == 303
      assert {:ok, %{status: :refunded}} = Workspace.view(ctx, :participant)
      assert {:ok, :closed} = HeldRight.observe(ctx.session, ctx.grant)
      assert [%{id: ^id, acknowledged_at: at}] = effects(ctx)
      refute is_nil(at)
    end

    defp effects(ctx) do
      SyntheticCorrection
      |> Ash.Query.filter(source_id == ^ctx.purchase_id)
      |> Ash.read!(authorize?: false)
    end

    defp token(response) do
      [_, token] = Regex.run(~r/name="token" value="([^"]+)"/, response.resp_body)
      token
    end

    # Each HTTP request owns a separate connection from the paid fixture.
    defp commerce(ctx, method, token \\ nil) do
      Task.async(fn ->
        origin = "http://127.0.0.1:4000"
        body = if token, do: URI.encode_query(%{"action" => "settle", "token" => token})

        Plug.Test.conn(method, origin <> "/", body)
        |> Plug.Conn.put_req_header("origin", origin)
        |> Local.call({ctx, :commerce, "fictional lab key"})
      end)
      |> Task.await(:infinity)
    end

    defp exercise(ctx) do
      if System.get_env("FP005_SERVE") == "1" or System.get_env("FP005_BROWSER") == "1" do
        FP005Lab.Local.run(ctx)
      else
        assert {:ok, %{status: :intake, version: 0}} = Workspace.view(ctx, :participant)
        assert {:error, _} = Workspace.command(ctx, :participant, 0, %{"action" => "publish"})

        assert {:ok, _} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:error, :stale} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "generate"})

        assert {:ok, _} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
        assert {:ok, %{status: :delivered, days: days}} = Workspace.view(ctx, :participant)
        assert length(days) == 7 and Enum.all?(days, &(length(&1.meals) == 3))
        assert {:error, _} = Workspace.command(ctx, :participant, 2, %{"action" => "refund"})
        assert {:error, _} = Workspace.view(%{ctx | subject: Ecto.UUID.generate()}, :participant)

        for {action, v} <-
              Enum.with_index(~w(activate progress pause resume switch_locale switch_unit), 2) do
          assert {:ok, _} =
                   Workspace.command(ctx, :participant, v, %{
                     "action" => action,
                     "rating" => "good"
                   })
        end

        assert {:ok, %{status: :active, locale: :af, unit: :kcal, entries: 1}} =
                 Workspace.view(ctx, :participant)

        assert {:error, _} = Workspace.command(ctx, :participant, 8, %{"action" => "regenerate"})
        assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "reassess"})
        assert {:ok, 10} = Workspace.command(ctx, :participant, 9, %{"action" => "regenerate"})
        assert {:ok, %{history_count: 2, days: new_days}} = Workspace.view(ctx, :participant)
        refute hd(new_days).meals == hd(days).meals
        assert {:error, _} = Workspace.command(ctx, :participant, 10, %{"action" => "regenerate"})
        assert {:ok, _} = Workspace.command(ctx, :publisher, 10, %{"action" => "withdraw"})
        assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)

        assert {:error, _} =
                 Workspace.command(ctx, :participant, 11, %{
                   "action" => "progress",
                   "rating" => "hard"
                 })
      end
    end
  end
end
