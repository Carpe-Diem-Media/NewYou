if Mix.env() in [:dev, :test] do
  defmodule NewYou.Commerce.PaystackDisputeFence do
    @moduledoc false

    alias NewYou.Commerce.{
      PaystackDisputeCase,
      PaystackDisputeReceipt,
      PaystackRefundIntent,
      FixtureRefund,
      Purchase
    }

    require Ash.Query

    @unavailable {:error, :dispute_fence_unavailable}

    @doc false
    def refund_clear_locked?(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, false} <-
             PaystackDisputeCase
             |> Ash.Query.filter(payment_id == ^payment_id and state != :restored)
             |> Ash.exists(authorize?: false),
           {:ok, false} <-
             PaystackDisputeReceipt
             |> Ash.Query.filter(payment_id == ^payment_id and state == :pending)
             |> Ash.exists(authorize?: false) do
        {:ok, true}
      else
        {:ok, true} -> {:ok, false}
        _ -> @unavailable
      end
    end

    @doc false
    def correction_in_progress_locked?(payment_id) do
      with true <- Ash.DataLayer.in_transaction?(Purchase),
           {:ok, claims} <-
             PaystackRefundIntent
             |> Ash.Query.filter(
               payment_id == ^payment_id and state == :unresolved and not is_nil(claim_id)
             )
             |> Ash.Query.select([:allocation])
             |> Ash.read(authorize?: false) do
        Enum.reduce_while(claims, {:ok, false}, &claim_blocks?(&1, &2, payment_id))
      else
        _ -> @unavailable
      end
    end

    defp claim_blocks?(%{allocation: allocation}, {:ok, _}, payment_id) do
      case FixtureRefund
           |> Ash.Query.filter(
             payment_id == ^payment_id and allocation == ^allocation and state == :owed
           )
           |> Ash.exists(authorize?: false) do
        {:ok, true} -> {:halt, {:ok, true}}
        {:ok, false} -> {:cont, {:ok, false}}
        _ -> {:halt, @unavailable}
      end
    end

    @doc false
    def component_right_effect_locked(payment_id, component)
        when component in [:plan, :assessment] do
      with {:ok, effect} <- PaystackDisputeCase.right_effect_locked(payment_id),
           {:ok, processed?} <- processed_component_locked?(payment_id, component) do
        cond do
          effect in [:end, :suspend] -> {:ok, effect}
          processed? -> {:ok, :end}
          true -> {:ok, effect}
        end
      else
        _ -> @unavailable
      end
    end

    def component_right_effect_locked(_, _), do: @unavailable

    @doc false
    def component_visibility_effect(payment_id, component)
        when component in [:plan, :assessment] do
      with {:ok, effect} <- PaystackDisputeCase.visibility_effect(payment_id),
           {:ok, processed?} <- processed_component_locked?(payment_id, component) do
        cond do
          effect in [:end, :suspend] -> {:ok, effect}
          processed? -> {:ok, :end}
          true -> {:ok, effect}
        end
      else
        _ -> @unavailable
      end
    end

    def component_visibility_effect(_, _), do: @unavailable

    defp processed_component_locked?(payment_id, component) do
      FixtureRefund
      |> Ash.Query.filter(
        payment_id == ^payment_id and allocation == ^component and state == :processed
      )
      |> Ash.exists(authorize?: false)
    end
  end
end
