defmodule NewYou.Proof.CommerceRecovery do
  @moduledoc false

  import Ecto.Query
  import ExUnit.Assertions

  alias NewYou.Repo

  def jobs(worker, source_id) do
    worker_name = inspect(worker)

    Repo.all(
      from job in Oban.Job,
        where: job.worker == ^worker_name,
        where: fragment("?->'primary_key'->>'id' = ?", job.args, ^source_id),
        order_by: job.id,
        select: {job.id, job.state}
    )
  end

  def drain!(trigger) do
    assert %{failure: 0, discard: 0, queues_not_drained: []} =
             AshOban.Test.schedule_and_run_triggers(trigger)

    :ok
  end
end
