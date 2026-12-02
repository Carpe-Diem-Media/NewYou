defmodule NewYou.Commerce.FixtureReconciliationWork do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias NewYou.Commerce.FixtureReconciliation

  @impl true
  def run(input, opts, _context) do
    %{"id" => id} = Ash.ActionInput.get_argument(input, :primary_key)
    now = DateTime.utc_now()

    case opts[:operation] do
      :read_page ->
        case Application.get_env(:new_you, :fixture_reconciliation_source) do
          nil -> :ok
          source -> FixtureReconciliation.read_page(id, now, &source.fetch_page/4)
        end

      :qualify ->
        FixtureReconciliation.qualify(id, now)
    end
  end
end
