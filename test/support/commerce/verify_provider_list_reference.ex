defmodule NewYou.Commerce.VerifyProviderListReference do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _opts, _context) do
    with id when is_binary(id) <- input.arguments.primary_key["attempt_id"],
         %{port: port, certificate: certificate} = listener <-
           Application.get_env(:new_you, :paystack_list_loopback),
         true <- port in 1..65_535 and is_binary(certificate),
         :ok <- NewYou.Commerce.HostedPaymentEvidence.verify_provider_list_due(id, listener) do
      :ok
    else
      _ -> {:error, "Provider list recovery remains open"}
    end
  end
end
