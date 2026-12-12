defmodule NewYou.FP004Lab.Protocol.Domain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource NewYou.FP004Lab.Protocol.Scope
    resource NewYou.FP004Lab.Protocol.Version
    resource NewYou.FP004Lab.Protocol.Obligation
    resource NewYou.FP004Lab.Protocol.Evidence
    resource NewYou.FP004Lab.Protocol.Decision
  end
end

defmodule NewYou.FP004Lab.Protocol.Scope do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Protocol.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_protocol_scopes"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :setup do
      public? false
      accept [:scope, :owner]
    end

    update :change do
      public? false
      accept [:active_version, :highest_version, :current_decision_id]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :scope, :atom, allow_nil?: false
    attribute :owner, :atom, allow_nil?: false
    attribute :active_version, :integer
    attribute :highest_version, :integer, allow_nil?: false, default: 0
    attribute :current_decision_id, :uuid
  end

  identities do
    identity :scope, [:scope]
  end
end

defmodule NewYou.FP004Lab.Protocol.Version do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Protocol.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_protocol_versions"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    update :withdraw do
      public? false
      accept [:withdrawal_id]
      change filter(expr(is_nil(withdrawal_id)))
    end

    # A deterministic clock boundary for the rollback-only expiry proof.
    update :age_fixture do
      public? false
      accept [:expires_at]
    end

    create :approve do
      public? false
      accept [:scope, :version, :expires_at]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :scope, :atom, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false
    attribute :withdrawal_id, :uuid
  end

  identities do
    identity :version, [:scope, :version]
  end
end

defmodule NewYou.FP004Lab.Protocol.Decision do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Protocol.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_protocol_decisions"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :evaluate do
      public? false
      accept [:scope, :version, :fixture_case, :context, :outcome]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :scope, :atom, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :fixture_case, :atom, allow_nil?: false
    attribute :context, :atom, allow_nil?: false
    attribute :outcome, :atom, allow_nil?: false
  end

  identities do
    identity :basis, [:scope, :version, :fixture_case, :context]
  end
end

defmodule NewYou.FP004Lab.Protocol.Obligation do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Protocol.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_protocol_obligations"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :establish do
      public? false
      accept [:scope, :version, :event, :state]
    end

    update :fulfil do
      public? false
      accept [:state]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :scope, :atom, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :event, :atom, allow_nil?: false
    attribute :state, :atom, allow_nil?: false, default: :pending
  end

  identities do
    identity :source, [:scope, :version]
  end
end

defmodule NewYou.FP004Lab.Protocol.Evidence do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Protocol.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_protocol_evidence"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    destroy :remove_fixture do
      public? false
    end

    create :materialize do
      public? false
      accept [:obligation_id, :event]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :obligation_id, :uuid, allow_nil?: false
    attribute :event, :atom, allow_nil?: false
  end

  identities do
    identity :obligation, [:obligation_id]
  end
end
