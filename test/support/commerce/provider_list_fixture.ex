defmodule NewYou.Commerce.ProviderListFixture do
  @moduledoc false

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Commerce.FixtureReconciliation
  alias NewYou.Repo

  def open(feed, from_at, until_at, now) do
    track(FixtureReconciliation.open_provider(feed, from_at, until_at, now))
  end

  def backfill(window, now), do: track(FixtureReconciliation.backfill_provider(window.id, now))

  defp track({:ok, window} = result) do
    ExUnit.Callbacks.on_exit(fn -> cleanup(window.id) end)
    result
  end

  defp track(error), do: error

  def expire_cooldown do
    Repo.query!("""
    UPDATE commerce_paystack_verify_gates
    SET unavailable_until = now()
    WHERE scope = 'voelgoedwinkel_test_list' AND token IS NULL
    """)

    :ok
  end

  defp cleanup(window_id) do
    Sandbox.unboxed_run(Repo, fn ->
      id = Ecto.UUID.dump!(window_id)

      Repo.query!(
        """
        DELETE FROM oban_jobs
        WHERE args->'primary_key'->>'id' IN (
          SELECT id::text FROM commerce_reconciliation_observations WHERE window_id = $1
        ) OR args->'primary_key'->>'id' = $2
        """,
        [id, window_id]
      )

      Repo.query!("DELETE FROM commerce_reconciliation_observations WHERE window_id = $1", [id])
      Repo.query!("DELETE FROM commerce_reconciliation_windows WHERE id = $1", [id])
    end)
  end
end
