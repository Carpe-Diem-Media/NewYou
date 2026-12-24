defmodule FP005Lab.FoodConsole do
  @moduledoc "Disposable nutrition listener. No purchase or participant context."
  use Phoenix.Component
  alias FP005Lab.FoodSource

  @reviewer %{role: :nutrition_reviewer, id: "lab-nutrition"}
  @scopes [
    {"usda", "USDA name or FDC ID"},
    {"za", "South African product or brand"},
    {"global", "All loaded products"},
    {"barcode", "Exact barcode across loaded products"}
  ]

  def view(query_string, token) do
    params = URI.decode_query(query_string)
    scope = Map.get(params, "scope", "usda")
    query = String.trim(Map.get(params, "query", ""))

    with true <-
           String.valid?(query) and byte_size(query) <= 320 and not String.contains?(query, <<0>>),
         true <- List.keymember?(@scopes, scope, 0),
         {:ok, results} <- search(scope, query),
         {:ok, menu} <- FoodSource.menu_rows() do
      {:ok,
       %{
         role: :nutrition,
         locale: :en,
         menu: menu,
         token: token,
         scope: scope,
         query: query,
         results: results
       }}
    else
      false -> {:error, :invalid}
      error -> error
    end
  end

  defp search(_, ""), do: {:ok, []}
  defp search("usda", query), do: FoodSource.search(query, :usda)
  defp search("za", query), do: FoodSource.search(query, :za)
  defp search("global", query), do: FoodSource.search(query, :global)
  defp search("barcode", query), do: FoodSource.barcode(query)

  def command(revision, %{"action" => "approve", "row_id" => id}),
    do: FoodSource.review(@reviewer, id, revision, :approve)

  def command(revision, %{"action" => "withdraw", "row_id" => id}),
    do: FoodSource.review(@reviewer, id, revision, :withdraw)

  def command(0, %{"action" => "match", "row_id" => id, "target" => target}) do
    with {:ok, rows} <- FoodSource.menu_rows(),
         true <- Enum.any?(rows, &(&1.id == target and &1.approved)) do
      FoodSource.match(@reviewer, id, target)
    else
      false -> {:error, :denied}
      error -> error
    end
  end

  def command(_, _), do: {:error, :denied}

  def panel(assigns) do
    assigns = assign(assigns, :scopes, @scopes)

    ~H"""
    <h1>Food catalogue</h1>
    <p class="intro">Review menu foods and link products. Links never supply nutrition values.</p>
    <div class="stack" style="overflow-wrap: anywhere; grid-template-columns: minmax(0, 1fr)">
      <form class="card inline-form" method="get" data-action="search">
        <div class="field">
          <label for="scope">Search by</label>
          <select id="scope" name="scope">
            <option :for={{value, label} <- @scopes} value={value} selected={value == @view.scope}>
              {label}
            </option>
          </select>
        </div>
        <div class="field">
          <label for="query">Name, ID or barcode</label>
          <input type="text" id="query" name="query" value={@view.query} maxlength="80" required />
        </div>
        <button>Search</button>
      </form>
      <section :if={@view.query != ""} id="results" class="card">
        <h2>Results for “{@view.query}”</h2>
        <p :if={@view.results == []}>No foods found. Check the spelling or try another search.</p>
        <article :for={row <- @view.results}>
          <hr class="divider" />
          <.facts row={row} />
          <p :if={row.match_id}>Linked to {ingredient(@view.menu, row.match_id)}</p>
          <form :if={row.source == "off" and is_nil(row.match_id)} method="post" data-action="match">
            <input type="hidden" name="token" value={@view.token.(row.revision)} />
            <input type="hidden" name="action" value="match" />
            <input type="hidden" name="row_id" value={row.id} />
            <label>
              Approved menu food
              <select name="target" required>
                <option value="">Choose a food</option>
                <option :for={food <- @view.menu} :if={food.approved} value={food.id}>
                  {food.evidence["ingredient"]}
                </option>
              </select>
            </label>
            <button>Link product</button>
          </form>
        </article>
      </section>
      <section class="card">
        <h2>Menu foods ({length(@view.menu)})</h2>
        <article :for={row <- @view.menu} data-food={row.evidence["ingredient"]}>
          <hr class="divider" />
          <span class="status">{if row.approved, do: "Approved", else: "Withdrawn"} · Revision {row.revision}</span>
          <.facts row={row} />
          <% action = if row.approved, do: "withdraw", else: "approve" %>
          <form method="post" data-action={action <> "-" <> row.evidence["ingredient"]}>
            <input type="hidden" name="token" value={@view.token.(row.revision)} />
            <input type="hidden" name="action" value={action} />
            <input type="hidden" name="row_id" value={row.id} />
            <button class="secondary">{if row.approved, do: "Withdraw", else: "Reapprove"} {row.evidence[
              "ingredient"
            ]}</button>
          </form>
        </article>
      </section>
    </div>
    """
  end

  defp ingredient(menu, id) do
    Enum.find_value(menu, "unknown food", fn row ->
      if row.id == id, do: row.evidence["ingredient"]
    end)
  end

  defp facts(assigns) do
    ~H"""
    <h3>{if @row.evidence["name"] == "", do: "Unnamed product", else: @row.evidence["name"]}</h3>
    <p :if={@row.source == "off"} class="meta">
      {@row.evidence["brand"]} · Barcode {@row.barcode || "missing"} · Open Food Facts row {@row.evidence[
        "native_id"
      ]}
    </p>
    <p :if={@row.source != "off"} class="meta">
      USDA {@row.source} · FDC {@row.evidence["native_id"]}
    </p>
    <p :if={@row.source != "off"}>Per 100 g · {macros(@row.evidence["nutrients"])}</p>
    <p :if={@row.source == "off"}>For matching only. No nutrient values imported.</p>
    """
  end

  defp macros(nil), do: "Nutrition facts missing"

  defp macros(values) do
    Enum.map_join(
      [
        {"kj", "kJ"},
        {"kcal", "kcal"},
        {"protein", "g protein"},
        {"carbs", "g carbohydrate"},
        {"fat", "g fat"}
      ],
      " · ",
      fn {key, unit} ->
        if value = values[key], do: "#{value} #{unit}", else: "#{key} missing"
      end
    )
  end
end
