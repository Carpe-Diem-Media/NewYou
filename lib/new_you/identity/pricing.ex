defmodule NewYou.Identity.Pricing do
  @moduledoc "Identity-owned authorization for protected Commerce pricing operations."

  @pricing_test_enabled Mix.env() == :test

  alias NewYou.Identity.{Account, PrivilegedAccess}

  @scopes %{
    read: :pricing_read,
    draft: :pricing_draft,
    approve: :pricing_approve,
    allocation_approve: :pricing_allocation_approve,
    withdraw: :pricing_withdraw
  }

  @doc "Checks the current authenticated session, step-up and scoped grant. When lock? is true, the caller must own a transaction and retains the locks until it completes."
  @spec authorize(NewYou.Identity.session_credentials(), atom(), boolean()) ::
          {:ok, %{actor_id: Ecto.UUID.t(), grant_id: Ecto.UUID.t(), version: integer()}}
          | {:error, :forbidden}
  def authorize(credentials, scope, lock? \\ false) do
    with true <- @pricing_test_enabled,
         {:ok, grant_scope} <- Map.fetch(@scopes, scope),
         {:ok, result} <- check(credentials, grant_scope, lock?) do
      {:ok, result}
    else
      _ -> {:error, :forbidden}
    end
  end

  @doc "Returns the authenticated current session's actor ID for denied-attempt attribution, or nil when the session is invalid. It grants no pricing authority."
  @spec authenticated_actor_id(NewYou.Identity.session_credentials()) :: Ecto.UUID.t() | nil
  def authenticated_actor_id(credentials),
    do: PrivilegedAccess.authenticated_actor_id(credentials)

  defp check(credentials, scope, true),
    do: PrivilegedAccess.authorize_pricing_locked(credentials, scope)

  defp check(credentials, scope, false) do
    case Ash.transact([Account], fn ->
           PrivilegedAccess.authorize_pricing_locked(credentials, scope)
         end) do
      {:ok, result} -> result
      _ -> {:error, :forbidden}
    end
  end

  defp check(_, _, _), do: {:error, :forbidden}
end
