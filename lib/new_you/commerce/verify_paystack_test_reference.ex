defmodule NewYou.Commerce.VerifyPaystackTestReference do
  @moduledoc false

  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _opts, _context) do
    with true <- Mix.env() == :dev,
         id when is_binary(id) <- input.arguments.primary_key["attempt_id"],
         :ok <- NewYou.Commerce.HostedPaymentEvidence.verify_due(id) do
      :ok
    else
      _ -> {:error, "Paystack TEST reference remains open"}
    end
  end
end
