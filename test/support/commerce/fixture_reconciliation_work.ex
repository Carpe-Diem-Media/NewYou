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
        FixtureReconciliation.qualify(id, now)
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
