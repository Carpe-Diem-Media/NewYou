defmodule NewYou.Proof.RecoveryPreparation do
  @moduledoc false

  # WELL-167 cold-start experiment only. Master Gate authorized this
  # module-loading treatment for a temporary diagnostic CI job. It is removed
  # before final integration review. Without P815_COLD_ARM it does nothing.
  #
  # The treatment loads the declared modules of a bounded application set. It
  # runs no Recovery request, query, lock, write, proof issuance or message
  # establishment. Before loading, it fails closed when an application is not
  # loaded or declares no modules, or when a selected BEAM is missing, has no
  # readable abstract code or declares an on_load hook. A module that fails to
  # load also aborts the child. Each abort prints one fixed category, so an
  # incomplete treatment cannot be recorded as prepared.
  @apps ~w(ash ash_authentication ash_postgres ash_sql ash_state_machine db_connection
           ecto ecto_sql elixir joken jose new_you postgrex)a
  @arms %{"control" => :control, "treatment" => :treatment}
  @invalid ~w(missing_application missing_module unverifiable on_load load_failure)a
  @line ~r/\AP815_PREPARE (control|treatment) (\d{1,10}) (\d{1,10}) (\d{1,10}) (\d{1,5}) (\d{1,5}) (\d{1,5})\z/
  @invalid_line ~r/\AP815_PREPARE_INVALID (#{Enum.join(@invalid, "|")})\z/

  defmodule Invalid do
    @moduledoc false
    defexception [:category]
    @impl true
    def message(%{category: category}), do: "WELL-167 treatment invalid: #{category}"
  end

  def apps, do: @apps

  def prepare(arm \\ System.get_env("P815_COLD_ARM"))
  def prepare(nil), do: :ok

  def prepare(arm) do
    arm = Map.fetch!(@arms, arm)
    startup = startup_us()

    try do
      {guard, preload, declared, added} = run(arm)
      IO.puts("P815_PREPARE #{arm} #{startup} #{guard} #{preload} #{declared} #{added} 0")
      :ok
    rescue
      error in Invalid ->
        IO.puts("P815_PREPARE_INVALID #{error.category}")
        reraise error, __STACKTRACE__
    end
  end

  def parse(line) do
    cond do
      match = Regex.run(@line, line) ->
        [_, arm | values] = match

        [startup, guard, preload, declared, added, failures] =
          Enum.map(values, &String.to_integer/1)

        [
          %{
            arm: String.to_existing_atom(arm),
            startup_us: startup,
            guard_us: guard,
            preload_us: preload,
            declared: declared,
            added: added,
            failures: failures
          }
        ]

      match = Regex.run(@invalid_line, line) ->
        [%{invalid: String.to_existing_atom(Enum.at(match, 1))}]

      true ->
        []
    end
  end

  @doc false
  # Exposed for focused tests of the pre-load guard.
  def guard!(apps) do
    modules =
      Enum.flat_map(apps, fn app ->
        case Application.spec(app, :modules) do
          [_ | _] = modules -> modules
          _ -> invalid!(:missing_application)
        end
      end)
      |> Enum.uniq()

    Enum.each(modules, &verify_module!/1)
    modules
  end

  # VM start to preparation, covering Mix startup, compilation checks and
  # application boot.
  defp startup_us do
    System.convert_time_unit(
      System.monotonic_time() - :erlang.system_info(:start_time),
      :native,
      :microsecond
    )
  end

  defp run(:control), do: {0, 0, 0, 0}

  defp run(:treatment) do
    {guard, modules} = :timer.tc(fn -> guard!(@apps) end)
    before = length(:code.all_loaded())
    started = System.monotonic_time(:microsecond)
    result = Code.ensure_all_loaded(modules)
    elapsed = System.monotonic_time(:microsecond) - started
    added = length(:code.all_loaded()) - before
    if result != :ok, do: invalid!(:load_failure)
    {guard, elapsed, length(modules), added}
  end

  # Reads the BEAM file without loading it. Elixir and Erlang modules both
  # record on_load as an abstract-code attribute.
  defp verify_module!(module) do
    path = :code.which(module)
    if not is_list(path), do: invalid!(:missing_module)

    case :beam_lib.chunks(path, [:abstract_code]) do
      {:ok, {^module, [abstract_code: {:raw_abstract_v1, forms}]}} ->
        if Enum.any?(forms, &match?({:attribute, _, :on_load, _}, &1)), do: invalid!(:on_load)

      _ ->
        invalid!(:unverifiable)
    end
  end

  defp invalid!(category) when category in @invalid, do: raise(Invalid, category: category)
end
