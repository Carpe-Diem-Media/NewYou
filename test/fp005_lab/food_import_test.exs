if System.get_env("FP005_IMPORT") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.FoodImportTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, FoodSource, Workspace, WorkspaceStore}
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.Repo

    setup_all do
      Demo.migrate()
    end

    @global System.get_env("FP005_FULL_OFF") == "1"
    @tag timeout: if(@global, do: 1_800_000, else: 180_000)
    test "new connections find imported source evidence and generate from the admitted set only" do
      {elapsed, counts} =
        :timer.tc(fn ->
          for source <- ["FP005_USDA", "FP005_OFF"] do
            source |> System.fetch_env!() |> FoodSource.ingest_file!()
          end
        end)

      Sandbox.unboxed_run(Repo, fn ->
        expected = if @global, do: 4_755_629, else: 10_235
        assert counts == [13_620, expected]
        assert {:ok, total} = Ash.count(FoodSource, authorize?: false)
        assert total == Enum.sum(counts)
        IO.puts("Imported #{inspect(counts)} observations in #{elapsed} µs")
      end)

      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, [product]} = FoodSource.barcode("0075070350560")
        assert product.evidence["name"] =~ "Granola"
        refute product.approved

        assert {:error, _} =
                 FoodSource.review(
                   %{role: :nutrition_reviewer, id: "lab-nutrition"},
                   product.id,
                   0,
                   :approve
                 )

        assert {:ok, rows} = FoodSource.search("chocolate")
        assert length(rows) == 20 and Enum.all?(rows, & &1.za)
        assert {:ok, foods} = FoodSource.search("avocado", :usda)
        assert {:ok, [avocado]} = FoodSource.search("171705", :usda)
        assert avocado in foods
        assert avocado.evidence["native_id"] == "171705"
        measure("barcode", fn -> FoodSource.barcode("0075070350560") end)
        measure("ZA chocolate", fn -> FoodSource.search("chocolate") end)

        if @global do
          assert {:ok, products} = FoodSource.search("peanut butter", :global)
          assert Enum.any?(products, &(not &1.za))
          measure("global peanut butter", fn -> FoodSource.search("peanut butter", :global) end)
        end
      end)

      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        assert {:ok, 1} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
        assert {:ok, %{days: days}} = Workspace.view(ctx, :participant)
        assert length(days) == 7

        assert {:ok, selected} =
                 WorkspaceStore.run(ctx, :read, fn s, _ ->
                   {:ok, s.menus[hd(s.history)].provenance.foods}
                 end)

        assert map_size(selected) == 10
        assert Enum.all?(selected, fn {name, row} -> row == FoodSource.menu()[name] end)
      end)
    end

    defp measure(label, query) do
      times =
        for _ <- 1..31 do
          {us, {:ok, [_ | _]}} = :timer.tc(query)
          us
        end

      sorted = Enum.sort(times)

      IO.puts(
        "#{label} (31 queries): median #{Enum.at(sorted, 15)} µs, p95 #{Enum.at(sorted, 29)} µs"
      )
    end
  end
end
