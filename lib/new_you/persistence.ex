defmodule NewYou.Persistence do
  @moduledoc """
  Supervises `NewYou.Repo` together with the Oban runtime that queries it.

  The supervisor starts the Repo before Oban and shuts down Oban before the Repo.
  An unexpected Repo exit restarts both children in dependency order. A failure
  at the Oban child boundary restarts Oban alone while the restart budget permits.

  Administrative termination leaves the affected child stopped. If the Repo is
  stopped on its own, Oban's database-backed processes can fail and exhaust
  this group's restart budget, causing the root supervisor to replace the group.

  Restart intensity is stated explicitly at the OTP default. When this group exceeds it, the group
  exits and `NewYou.Supervisor` decides whether to restart it. The application stops only when that
  budget is also exhausted, so a persistent failure escalates rather than retrying without limit.
  """

  use Supervisor

  @doc """
  Starts the group as `NewYou.Persistence`. `oban_options` are passed unchanged to `Oban`, and
  `NewYou.Repo` starts from its application configuration.
  """
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(oban_options) do
    Supervisor.start_link(__MODULE__, oban_options, name: __MODULE__)
  end

  @impl Supervisor
  def init(oban_options) do
    children = [NewYou.Repo, {Oban, oban_options}]

    Supervisor.init(children, strategy: :rest_for_one, max_restarts: 3, max_seconds: 5)
  end
end
