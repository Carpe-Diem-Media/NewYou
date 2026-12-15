if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackRefundRound do
    @moduledoc """
    Runs the existing refund trigger for one due Commerce intent without opening a queue.

    The worker rechecks the locked intent and reserves its round before provider I/O.
    The durable intent is the recovery source if a queued job is missing or exhausted.
    """

    alias NewYou.Commerce.{PaystackRefundIntent, Workers.ReadPaystackRefund}

    def run(id, digest) when is_binary(digest) and byte_size(digest) == 32 do
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok,
            %PaystackRefundIntent{request_digest: ^digest, reconcile_after: %DateTime{} = due} =
              intent} <- Ash.get(PaystackRefundIntent, id, authorize?: false),
           :ok <- eligible(intent),
           true <- DateTime.compare(due, PaystackRefundIntent.recovery_now()) != :gt,
           %{valid?: true} = changeset <- AshOban.build_trigger(intent, :read_due) do
        job = Ecto.Changeset.apply_changes(changeset)
        args = job.args |> Jason.encode!() |> Jason.decode!()
        ReadPaystackRefund.perform(%{job | args: args, attempt: 1})
      else
        _ -> {:error, :refund_round_unavailable}
      end
    end

    def run(_, _), do: {:error, :refund_round_unavailable}

    if Mix.env() == :dev do
      defp eligible(%{allocation: :excess, state: :unresolved, reconcile_round: 0} = intent) do
        scope = intent.id <> ":" <> Base.encode16(intent.request_digest, case: :lower)

        if Application.get_env(:new_you, :campaign_binding) &&
             System.get_env("NEW_YOU_PAYSTACK_TEST_APPROVED_REFUND_AUTOMATIC_READS") == scope do
          :ok
        else
          :error
        end
      end

      defp eligible(_), do: :error
    else
      defp eligible(_), do: :ok
    end
  end
end
