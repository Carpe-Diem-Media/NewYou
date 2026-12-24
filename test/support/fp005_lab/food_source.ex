defmodule FP005Lab.FoodDomain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource FP005Lab.FoodSource
  end
end

defmodule FP005Lab.FoodSource do
  @moduledoc """
  Disposable food discovery and reviewed menu revisions. A source locator is
  immutable. Import never approves a row, and a product match never supplies
  nutrient values. Only the synthetic nutrition reviewer can admit the exact
  SR Legacy observations in the checked-in menu.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: FP005Lab.FoodDomain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query
  alias FP005Lab.Catalogue

  postgres do
    table "fp005_food_sources"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :stage do
      public? false
      accept [:id, :source, :search_text, :barcode, :za, :evidence]
    end

    update :decide do
      public? false
      accept [:approved, :reviewer, :revision, :match_id, :match_revision]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, writable?: true
    attribute :source, :string, allow_nil?: false
    attribute :search_text, :string
    attribute :barcode, :string
    attribute :za, :boolean, allow_nil?: false
    attribute :evidence, :map, allow_nil?: false
    attribute :approved, :boolean, default: false, allow_nil?: false
    attribute :reviewer, :string
    attribute :revision, :integer, default: 0, allow_nil?: false
    attribute :match_id, :string
    attribute :match_revision, :integer
    update_timestamp :updated_at
  end

  @reviewer %{role: :nutrition_reviewer, id: "lab-nutrition"}
  @external_resource Path.expand("../../fp005_lab/usda_menu.json", __DIR__)
  @menu @external_resource |> File.read!() |> JSON.decode!() |> Map.new(&{&1["ingredient"], &1})
  @ingredients ~w(oats apple rice beans potato carrots yogurt pear chicken lentils)

  def menu, do: @menu

  def key(%{"source" => source, "release" => release, "native_id" => id}),
    do: Catalogue.digest({source, release, id})

  def pins, do: Map.new(Map.take(@menu, @ingredients), fn {name, food} -> {name, key(food)} end)

  def menu_rows do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    ids = Enum.map(Map.values(@menu), &key/1)

    __MODULE__
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.sort(:id)
    |> Ash.read(authorize?: false)
  end

  @doc "Load a local projection in restartable batches. A conflict stops the import."
  def ingest_file!(path) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    path
    |> File.stream!()
    |> Stream.map(&JSON.decode!/1)
    |> Stream.chunk_every(500)
    |> Enum.reduce(0, fn batch, count ->
      # Read and decode outside the checkout. An entire worldwide stream can
      # take longer than the sandbox ownership limit even on a healthy database.
      :ok = Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn -> ingest(batch) end)
      count + length(batch)
    end)
  end

  # Rerunning setup must never restore a withdrawn ingredient.
  def seed do
    :ok = ingest(Map.values(@menu))

    {:ok, rows} = menu_rows()

    for row <- rows, row.revision == 0 do
      {:ok, _} = review(@reviewer, row.id, 0, :approve)
    end

    :ok
  end

  @doc "Stage a bounded batch. Repeated identical observations are no-ops."
  def ingest(rows) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    with true <- Enum.all?(rows, &valid_locator?/1),
         incoming = Map.new(rows, &{key(&1), &1}),
         true <- map_size(incoming) == length(rows),
         ids = Map.keys(incoming),
         {:ok, stored} <-
           __MODULE__ |> Ash.Query.filter(id in ^ids) |> Ash.read(authorize?: false),
         true <- Enum.all?(stored, &(incoming[&1.id] == &1.evidence)) do
      pending = Map.drop(incoming, Enum.map(stored, & &1.id))

      stage(Enum.map(pending, &attributes_for/1))
    else
      false -> {:error, :conflict}
      _ -> {:error, :unavailable}
    end
  end

  defp attributes_for({id, row}) do
    fields =
      if row["source"] == "off",
        do: [row["name"], row["brand"]],
        else: [row["name"], row["ingredient"], row["native_id"]]

    text = fields |> Enum.join(" ") |> String.trim() |> String.downcase()

    %{
      id: id,
      source: row["source"],
      search_text: if(text != "", do: text),
      barcode: if(row["barcode"] != "", do: row["barcode"]),
      za: row["za"] || false,
      evidence: row
    }
  end

  defp valid_locator?(%{
         "source" => source,
         "release" => release,
         "native_id" => id,
         "name" => name
       }) do
    source in ["sr_legacy", "foundation", "fndds", "off"] and is_binary(name) and
      is_binary(release) and Regex.match?(~r/\A[0-9a-f]{64}\z/, release) and
      is_binary(id) and id != ""
  end

  defp valid_locator?(_), do: false

  defp stage([]), do: :ok

  defp stage(inputs) do
    case Ash.bulk_create(inputs, __MODULE__, :stage,
           authorize?: false,
           transaction: :all,
           return_errors?: true
         ) do
      %{status: :success} -> :ok
      _ -> {:error, :unavailable}
    end
  end

  def search(term, scope \\ :za) when scope in [:za, :global, :usda] and is_binary(term) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    query = String.downcase(String.trim(term))

    if query == "" do
      {:error, :empty}
    else
      __MODULE__
      |> Ash.Query.filter(
        fragment("to_tsvector('simple', ?) @@ plainto_tsquery('simple', ?)", search_text, ^query)
      )
      |> in_scope(scope)
      |> Ash.Query.sort(:id)
      |> Ash.Query.limit(20)
      |> Ash.read(authorize?: false)
    end
  end

  defp in_scope(q, :usda), do: Ash.Query.filter(q, source != "off")
  defp in_scope(q, :za), do: Ash.Query.filter(q, source == "off" and za == true)
  defp in_scope(q, :global), do: Ash.Query.filter(q, source == "off")

  def barcode(code) when is_binary(code) and code != "" do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    __MODULE__
    |> Ash.Query.filter(source == "off" and barcode == ^code)
    |> Ash.Query.sort(:id)
    |> Ash.read(authorize?: false)
  end

  def review(@reviewer, id, expected, decision) when decision in [:approve, :withdraw] do
    decide(fn ->
      with {:ok, %{revision: ^expected, evidence: food} = row} <- locked(id),
           true <- food == @menu[food["ingredient"]],
           approved = decision == :approve,
           true <- row.approved != approved do
        save(row, %{approved: approved})
      else
        {:ok, %{revision: actual}} when actual != expected -> {:error, :stale}
        _ -> {:error, :denied}
      end
    end)
  end

  def review(_, _, _, _), do: {:error, :denied}

  # Pin the approval revision under the target row lock; this is lineage, not ongoing approval.
  def match(@reviewer, product, target) when product != target do
    decide(fn ->
      with {:ok, %{source: "off", match_id: nil} = row} <- locked(product),
           {:ok, %{source: "sr_legacy", approved: true, revision: revision}} <- locked(target) do
        save(row, %{match_id: target, match_revision: revision})
      else
        _ -> {:error, :denied}
      end
    end)
  end

  def match(_, _, _), do: {:error, :denied}

  defp decide(fun) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    Ash.DataLayer.transaction(__MODULE__, fun, nil, %{type: :custom, metadata: %{}},
      rollback_on_error?: true
    )
  end

  defp locked(key) do
    __MODULE__
    |> Ash.Query.filter(id == ^key)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp save(row, attrs) do
    attrs = Map.merge(attrs, %{reviewer: @reviewer.id, revision: row.revision + 1})

    case Ash.update(row, attrs, action: :decide, authorize?: false) do
      {:ok, saved} -> saved
      _ -> {:error, :unavailable}
    end
  end

  @doc "Hold a shared lock through workspace commit so a withdrawal cannot race delivery."
  def resolve(pins) do
    with {:ok, rows} <- locked_pins(pins) do
      {:ok, for({name, %{approved: true, evidence: food}} <- rows, into: %{}, do: {name, food})}
    end
  end

  def approval_pins(pins) do
    with {:ok, rows} <- locked_pins(pins) do
      {:ok, for({name, %{approved: true, revision: rev}} <- rows, into: %{}, do: {name, rev})}
    end
  end

  def generation_inputs(pins, approvals) do
    with {:ok, rows} <- locked_pins(pins) do
      {foods, refusals} =
        Enum.reduce(pins, {%{}, %{}}, fn {name, _}, acc ->
          collect_input(acc, name, rows[name], approvals[name])
        end)

      {:ok, foods, refusals}
    end
  end

  defp collect_input(
         {foods, refusals},
         name,
         %{approved: true, revision: rev, evidence: food},
         rev
       ),
       do: {Map.put(foods, name, food), refusals}

  defp collect_input({foods, refusals}, name, nil, _),
    do: {foods, Map.put(refusals, name, :unavailable)}

  # A later approval is new current authority, not the old Request's authority.
  defp collect_input({foods, refusals}, name, _row, _),
    do: {foods, Map.put(refusals, name, :invalidated)}

  defp locked_pins(pins) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    ids = Map.values(pins)

    with true <- Ash.DataLayer.in_transaction?(__MODULE__),
         {:ok, rows} <-
           __MODULE__
           |> Ash.Query.filter(id in ^ids)
           |> Ash.Query.sort(:id)
           |> Ash.Query.lock("FOR SHARE")
           |> Ash.read(authorize?: false) do
      if Enum.all?(rows, &(pins[&1.evidence["ingredient"]] == &1.id)) do
        {:ok, Map.new(rows, &{&1.evidence["ingredient"], &1})}
      else
        {:error, :invalid_nutrition}
      end
    else
      _ -> {:error, :unavailable}
    end
  end

  def retained?(foods) do
    pins = Map.new(foods, fn {name, row} -> {name, key(row)} end)
    resolve(pins) == {:ok, foods}
  end
end

defmodule FP005Lab.FoodMigration do
  use Ecto.Migration
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Repo

  def change do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

    create table(:fp005_food_sources, primary_key: false) do
      add :id, :text, primary_key: true
      add :source, :text, null: false
      add :search_text, :text
      add :barcode, :text
      add :za, :boolean, null: false
      add :evidence, :map, null: false
      add :approved, :boolean, null: false, default: false
      add :reviewer, :text
      add :revision, :integer, null: false, default: 0
      add :match_id, references(:fp005_food_sources, type: :text)
      add :match_revision, :integer
      add :updated_at, :utc_datetime_usec, null: false
    end

    create index(:fp005_food_sources, ["to_tsvector('simple', search_text)"],
             using: :gin,
             name: :fp005_food_text
           )

    create index(:fp005_food_sources, ["to_tsvector('simple', search_text)"],
             using: :gin,
             name: :fp005_food_za,
             where: "za"
           )

    create index(:fp005_food_sources, [:barcode], where: "barcode IS NOT NULL")
  end

  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    Sandbox.mode(Repo, :auto)

    try do
      result = Ecto.Migrator.up(Repo, 20_261_219_000_007, __MODULE__, log: false)
      true = result in [:ok, :already_up]

      if System.get_env("FP005_WORKSPACE") == "1" do
        for key <- ["FP005_USDA", "FP005_OFF"], path = System.get_env(key) do
          FP005Lab.FoodSource.ingest_file!(path)
        end
      end

      FP005Lab.FoodSource.seed()
    after
      Sandbox.mode(Repo, :manual)
    end
  end
end
