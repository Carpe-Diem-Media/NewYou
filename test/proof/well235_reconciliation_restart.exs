alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Commerce.{FixtureReconciliation, ReconciliationWindow}
alias NewYou.Repo

defmodule NewYou.Well235RestartSource do
  @moduledoc false

  def fetch_page(:payment, _, _, 0), do: {:ok, [%{"fixture_slot" => 1}], 1}
  def fetch_page(:payment, _, _, 1), do: {:ok, [%{"fixture_slot" => 2}], :terminal}
end

defmodule NewYou.Well235RestartProof do
  @moduledoc false

  alias NewYou.{Commerce, Entitlements}
  alias NewYou.Commerce.{FixtureDispute, ReconciliationObservation}

  require Ash.Query

  def run(%{"overlap_window_id" => id, "rows" => rows}) do
    {:ok, %{position: 0, terminal?: false, reason: :short_boundary}} =
      FixtureReconciliation.status(id)

    :ok =
      FixtureReconciliation.read_provider_page(id, DateTime.utc_now(), fn :payment, _, _, 0 ->
        {:ok, rows, :terminal}
      end)

    {:ok, %{position: 1, terminal?: true, complete?: true, unresolved: 0}} =
      FixtureReconciliation.status(id)
  end

  def run(%{"repeat_window_id" => id, "position" => position, "now" => iso, "rows" => rows}) do
    {:ok, now, 0} = DateTime.from_iso8601(iso)

    :ok =
      FixtureReconciliation.read_provider_page(id, now, fn :payment, _, _, ^position ->
        {:ok, rows, :terminal}
      end)

    {:ok, %{position: ^position, terminal?: false, reason: :invalid_page, complete?: false}} =
      FixtureReconciliation.status(id)
  end

  def run(%{"provider_window_id" => id, "position" => position}) do
    {:ok, %{position: ^position}} = FixtureReconciliation.status(id)

    :ok =
      FixtureReconciliation.read_provider_page(id, DateTime.utc_now(), fn :payment,
                                                                          _,
                                                                          _,
                                                                          ^position ->
        {:ok, [%{"id" => position + 1, "domain" => "test"}], position + 1}
      end)

    expected = position + 1

    {:ok, %{position: ^expected, unresolved: ^expected, complete?: false}} =
      FixtureReconciliation.status(id)
  end

  def run(%{"window_id" => id, "position" => position}) do
    Application.put_env(:new_you, :fixture_reconciliation_source, NewYou.Well235RestartSource)

    {:ok, %{position: ^position}} = FixtureReconciliation.status(id)

    %{failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({ReconciliationWindow, :read_page})

    expected = position + 1

    {:ok, %{position: ^expected, unresolved: ^expected, complete?: false}} =
      FixtureReconciliation.status(id)
  end

  def run(%{"observation_id" => id, "effect" => effect, "source_id" => source_id}) do
    observation = Ash.get!(ReconciliationObservation, id, authorize?: false)
    :ok = recover_observation(observation)
    deliver(effect, source_id)
  end

  defp recover_observation(%{attempts: 0, due_at: %DateTime{}}) do
    %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({ReconciliationObservation, :qualify})

    true = count >= 2
    :ok
  end

  defp recover_observation(observation) do
    FixtureReconciliation.qualify(observation.id, observation.due_at || DateTime.utc_now())
  end

  # Leave Commerce acknowledgement open across the first BEAM loss. This is
  # the same owner cut used by the known-reference recovery proof.
  defp deliver("grant", purchase_id) do
    {:ok, [id]} = Commerce.open_plan_payment_consequences(purchase_id)
    {:ok, %{state: :held_unconsumed}} = Entitlements.grant_paid_plan(id)
  end

  defp deliver("acknowledge", id) do
    {:ok, %{state: :held_unconsumed}} = Commerce.deliver_plan_payment_consequence(id)
  end

  defp deliver("withheld", id) do
    {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(id)
  end

  defp deliver("refund", id), do: :ok = Commerce.deliver_fixture_refund(id)

  defp deliver("dispute", payment_id) do
    case_record =
      FixtureDispute
      |> Ash.Query.filter(payment_id == ^payment_id)
      |> Ash.read_one!(authorize?: false)

    :ok = Commerce.deliver_fixture_dispute(case_record.id)
  end

  defp deliver("none", _), do: :ok
end

input = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  NewYou.Well235RestartProof.run(input)
  IO.puts("WELL235_COMPLETED")
after
  Sandbox.checkin(Repo)
end
