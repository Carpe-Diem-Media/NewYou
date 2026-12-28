defmodule NewYou.Learning.Workspace do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Learning,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "learning_workspaces"
    repo NewYou.Repo
  end

  actions do
    if Mix.env() in [:dev, :test] do
      read :read do
        primary? true
        public? false
      end

      create :create do
        primary? true
        public? false
        accept [:id, :data]
      end

      update :save do
        primary? true
        public? false
        accept [:data]
        change optimistic_lock(:version)
      end
    end
  end

  policies do
    policy always() do
      authorize_if expr(id == ^actor(:workspace_id))
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :data, :map, allow_nil?: false, sensitive?: true
    attribute :version, :integer, allow_nil?: false, default: 1
  end
end
