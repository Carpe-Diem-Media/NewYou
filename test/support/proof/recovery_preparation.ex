defmodule NewYou.Proof.RecoveryPreparation do
  @moduledoc false

  # WELL-167 cold-start experiment only. Master Gate authorized this
  # module-loading treatment for a temporary diagnostic CI job. It is removed
  # before final integration review. Without P815_COLD_ARM it does nothing.
  #
  # The treatment loads the declared modules of a bounded application set. It
  # runs no Recovery request, query, lock, write, proof issuance or message
  # establishment. Every listed application has no on_load hook in its declared
  # modules. A module that fails to load aborts the child, so an incomplete
  # treatment cannot be recorded as prepared.
  @apps ~w(ash ash_authentication ash_postgres ash_sql ash_state_machine db_connection
           ecto ecto_sql elixir joken jose new_you postgrex)a
  @arms %{"control" => :control, "treatment" => :treatment}
  @line ~r/\AP815_PREPARE (control|treatment) (\d{1,10}) (\d{1,10}) (\d{1,5}) (\d{1,5}) (\d{1,5})\z/

  def apps, do: @apps

  def prepare(arm \\ System.get_env("P815_COLD_ARM"))
  def prepare(nil), do: :ok

  def prepare(arm) do
    arm = Map.fetch!(@arms, arm)
    startup = startup_us()
    {preload, declared, added, failures} = load(arm)
    IO.puts("P815_PREPARE #{arm} #{startup} #{preload} #{declared} #{added} #{failures}")
    if failures > 0, do: raise("WELL-167 treatment modules failed to load")
    :ok
  end

  def parse(line) do
    case Regex.run(@line, line) do
      [_, arm, startup, preload, declared, added, failures] ->
        [
          %{
            arm: String.to_existing_atom(arm),
            startup_us: String.to_integer(startup),
            preload_us: String.to_integer(preload),
            declared: String.to_integer(declared),
            added: String.to_integer(added),
            failures: String.to_integer(failures)
          }
        ]

      nil ->
        []
    end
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

  defp load(:control), do: {0, 0, 0, 0}

  defp load(:treatment) do
    modules = @apps |> Enum.flat_map(&(Application.spec(&1, :modules) || [])) |> Enum.uniq()
    before = length(:code.all_loaded())
    started = System.monotonic_time(:microsecond)
    result = Code.ensure_all_loaded(modules)
    elapsed = System.monotonic_time(:microsecond) - started
    added = length(:code.all_loaded()) - before

    failures =
      case result do
        :ok -> 0
        {:error, failed} -> length(failed)
      end

    {elapsed, length(modules), added, failures}
  end
end
