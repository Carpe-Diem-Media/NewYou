defmodule NewYou.Learning do
  @moduledoc "Synthetic learning workspaces scoped to a server-signed development session."
  use Ash.Domain, otp_app: :new_you, backwards_compatible_interface?: false

  alias NewYou.Learning.Workspace

  resources do
    resource Workspace
  end

  if Mix.env() in [:dev, :test] do
    def fetch(id) do
      Ash.get(Workspace, id, actor: %{workspace_id: id}, not_found_error?: false)
    end

    def create(id, data) do
      Ash.create(Workspace, %{id: id, data: data}, actor: %{workspace_id: id})
    end

    def save(id, %Workspace{} = workspace, data) do
      Ash.update(workspace, %{data: data}, actor: %{workspace_id: id})
    end
  else
    def fetch(_), do: {:error, :disabled}
    def create(_, _), do: {:error, :disabled}
    def save(_, _, _), do: {:error, :disabled}
  end
end
