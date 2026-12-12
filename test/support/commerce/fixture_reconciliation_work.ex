defmodule NewYou.Commerce.FixtureReconciliationWork do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias NewYou.Commerce.{FixtureReconciliation, PaystackListPage, ReconciliationWindow}

  @impl true
  def run(input, opts, _context) do
    %{"id" => id} = Ash.ActionInput.get_argument(input, :primary_key)
    now = DateTime.utc_now()

    case opts[:operation] do
      :read_page ->
        read_page(id, now)

      :qualify ->
        NewYou.Repo.without_query_telemetry(fn -> qualify(id, now) end)
    end
  end

  defp qualify(id, now) do
    alias NewYou.Commerce.{HostedPaymentEvidence, PaystackListEvidence, ReconciliationObservation}

    candidate = Ash.get(ReconciliationObservation, id, authorize?: false)

    with :ok <- FixtureReconciliation.qualify(id, now) do
      with {:ok, %{due_at: %DateTime{} = due_at}} <- candidate,
           true <- DateTime.compare(due_at, now) != :gt,
           %{port: port, certificate: certificate} = listener
           when port in 1..65_535 and is_binary(certificate) <-
             Application.get_env(:new_you, :paystack_list_loopback),
           {:ok,
            %{state: :unresolved, reason: :awaiting_source, due_at: %DateTime{}} = observation} <-
             Ash.get(ReconciliationObservation, id, authorize?: false),
           {:ok, binding_id} <- PaystackListEvidence.excess_recovery(observation) do
        HostedPaymentEvidence.verify_excess(binding_id, id, listener)
      end

      :ok
    end
  end

  defp read_page(id, now) do
    case Ash.get(ReconciliationWindow, id, authorize?: false) do
      {:ok, %{source: :local_fixture}} -> read_fixture(id, now)
      {:ok, %{source: :paystack_list}} -> read_provider(id, now)
      _ -> {:error, :unavailable}
    end
  end

  defp read_fixture(id, now) do
    case Application.get_env(:new_you, :fixture_reconciliation_source) do
      nil -> :ok
      source -> FixtureReconciliation.read_page(id, now, &source.fetch_page/4)
    end
  end

  defp read_provider(id, now) do
    case Application.get_env(:new_you, :paystack_list_loopback) do
      %{port: port, certificate: certificate} = listener
      when port in 1..65_535 and is_binary(certificate) ->
        reader = fn feed, from_at, until_at, position ->
          PaystackListPage.fetch(feed, from_at, until_at, position, listener)
        end

        FixtureReconciliation.read_provider_page(id, now, reader)

      _ ->
        :ok
    end
  end
end
