defmodule NewYou.Commerce.PaystackVerifyGate do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "commerce_paystack_verify_gates"
    repo NewYou.Repo

    check_constraints do
      check_constraint :scope, "paystack_verify_gate_scope",
        check: "scope IN ('voelgoedwinkel_test_verify', 'voelgoedwinkel_test_list')"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    update :acquire do
      public? false
      argument :token, :uuid, allow_nil?: false
      change filter(expr(unavailable_until <= now()))
      change set_attribute(:token, arg(:token))
      change atomic_update(:unavailable_until, expr(datetime_add(now(), 90, :second)))
    end

    update :complete do
      public? false
      argument :expected_token, :uuid, allow_nil?: false
      argument :delay, :integer, allow_nil?: false, constraints: [min: 0]
      change filter(expr(token == ^arg(:expected_token) and unavailable_until > now()))
      change atomic_update(:token, nil)
      change atomic_update(:unavailable_until, expr(datetime_add(now(), ^arg(:delay), :second)))
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :scope, :atom, primary_key?: true, allow_nil?: false
    attribute :token, :uuid, sensitive?: true
    attribute :unavailable_until, AshPostgres.TimestamptzUsec, allow_nil?: false
  end

  @scope :voelgoedwinkel_test_verify

  @doc false
  def acquire(scope \\ @scope) when scope in [@scope, :voelgoedwinkel_test_list] do
    with {:ok, gate} <- Ash.get(__MODULE__, scope, authorize?: false) do
      gate
      |> Ash.update(%{token: Ash.UUID.generate()}, action: :acquire, authorize?: false)
      |> case do
        {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> :paused
        result -> result
      end
    end
  end

  # Reserve one TEST window (60 s) beyond the maximum HTTP exchange budget
  # (12 s) before sending. Loss before persisting a response leaves this fence,
  # even though it cannot preserve an arbitrary hint that never committed.
  @doc false
  def ready?(%__MODULE__{scope: scope, token: token, unavailable_until: until})
      when is_binary(token) do
    not Ash.DataLayer.in_transaction?(__MODULE__) and
      match?(
        {:ok, %__MODULE__{token: ^token, unavailable_until: ^until}},
        Ash.get(__MODULE__, scope, authorize?: false, timeout: 1_000)
      ) and DateTime.diff(until, DateTime.utc_now(), :millisecond) >= 72_000
  end

  def ready?(_), do: false

  @doc false
  def complete(%__MODULE__{token: token} = gate, delay) do
    case Ash.update(gate, %{expected_token: token, delay: delay},
           action: :complete,
           authorize?: false
         ) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :unavailable}
    end
  end
end
