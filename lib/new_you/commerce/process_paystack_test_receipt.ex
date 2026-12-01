defmodule NewYou.Commerce.ProcessPaystackTestReceipt do
  @moduledoc false

  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _opts, _context) do
    with true <- Mix.env() == :dev,
         id when is_binary(id) <- input.arguments.primary_key["id"],
         :ok <- NewYou.Commerce.apply_hosted_payment_evidence(id) do
      :ok
    else
      _ -> {:error, "Paystack TEST receipt remains unprocessed"}
    end
  end
end
