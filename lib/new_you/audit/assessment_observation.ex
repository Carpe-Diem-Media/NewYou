if Mix.env() == :test do
  defmodule NewYou.Audit.AssessmentObservation do
    @moduledoc """
    Project an already-read outcome for a verified fictional assessment admission.

    Explicit absence keeps the admission pending. A recorded handoff only says
    the server sent a response. Nothing here establishes receipt, access or delivery.
    """
    @type receipt :: %{
            disclosure_id: String.t(),
            observation: :response_sent | :unknown,
            recorded_at: DateTime.t()
          }

    @spec project(term(), term()) :: {:ok, :pending | receipt()} | {:error, :unavailable}
    def project(id, {:ok, nil}) when is_binary(id) and byte_size(id) == 36,
      do: {:ok, :pending}

    def project(
          id,
          {:ok,
           %{disclosure_id: id, observation: observation, recorded_at: %DateTime{} = recorded}}
        )
        when is_binary(id) and byte_size(id) == 36 and observation in [:response_sent, :unknown] do
      {:ok, %{disclosure_id: id, observation: observation, recorded_at: recorded}}
    end

    def project(_, _), do: {:error, :unavailable}
  end
end
