defmodule NewYou.Programmes.Programme do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Programmes,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "programmes"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :establish do
        public? false
        accept [:id]
      end

      update :rename do
        public? false
        accept [:working_name]
      end

      update :change_eligibility do
        public? false
        accept [:empty, :published]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :empty, :boolean, default: true, allow_nil?: false
    attribute :published, :boolean, default: false, allow_nil?: false
    attribute :working_name, :string, sensitive?: true, constraints: [max_length: 120]
  end
end
