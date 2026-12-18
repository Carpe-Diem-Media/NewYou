defmodule NewYou.FP004Lab.Domain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource NewYou.FP004Lab.Authority
    resource NewYou.FP004Lab.Policy
    resource NewYou.FP004Lab.Hold
    resource NewYou.FP004Lab.Event
  end
end

defmodule NewYou.FP004Lab.Authority do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_authorities"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :register do
      public? false
      accept [:subject_id, :session_id, :right_id, :purpose_id, :owner_id]
    end

    update :change do
      public? false

      accept [
        :session_id,
        :purpose_id,
        :right_id,
        :generation,
        :reviewed_generation,
        :suppressed,
        :review_id,
        :trigger_transition_id,
        :retired,
        :purpose_active,
        :used_purposes,
        :closed_at,
        :recovery_receipt
      ]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :subject_id, :uuid, allow_nil?: false, public?: false
    attribute :session_id, :uuid, allow_nil?: false, public?: false, sensitive?: true
    attribute :right_id, :uuid, allow_nil?: false, public?: false, sensitive?: true
    attribute :purpose_id, :uuid, allow_nil?: false, public?: false, sensitive?: true
    attribute :owner_id, :uuid, allow_nil?: false, public?: false, sensitive?: true
    attribute :generation, :integer, allow_nil?: false, default: 1, public?: false
    attribute :reviewed_generation, :integer, allow_nil?: false, default: 0, public?: false
    attribute :trigger_transition_id, :uuid, public?: false
    attribute :review_id, :uuid, public?: false, sensitive?: true
    attribute :purpose_active, :boolean, allow_nil?: false, default: true, public?: false

    attribute :used_purposes, {:array, :uuid},
      allow_nil?: false,
      default: [],
      public?: false,
      sensitive?: true

    attribute :closed_at, :utc_datetime_usec, public?: false
    attribute :recovery_receipt, :uuid, public?: false, sensitive?: true
    attribute :retired, :boolean, allow_nil?: false, default: false, public?: false
    attribute :suppressed, :boolean, allow_nil?: false, default: false, public?: false
  end

  identities do
    identity :subject, [:subject_id]
    identity :session, [:session_id]
  end
end

defmodule NewYou.FP004Lab.Event do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_events"

    foreign_key_names [
      {:parent_id, "fp004_lab_parent_subject", "wrong subject lineage"},
      {:activation_id, "fp004_lab_activation_trigger", "wrong subject activation"}
    ]

    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    update :disposition do
      public? false
      accept [:value, :field, :activation_id, :disposition, :disposition_version, :disposed_at]
    end

    create :record do
      public? false

      accept [
        :subject_id,
        :field,
        :activation_id,
        :operation_id,
        :kind,
        :value,
        :parent_id,
        :effective_at,
        :version,
        :operation_at,
        :reviewed_generation,
        :session_ref,
        :right_ref,
        :purpose_ref
      ]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :subject_id, :uuid, allow_nil?: false, public?: false

    attribute :field, :atom,
      constraints: [one_of: NewYou.FP004Lab.Intake.fields()],
      public?: false

    attribute :activation_id, :uuid, public?: false
    attribute :operation_id, :uuid, allow_nil?: false, public?: false

    attribute :kind, :atom,
      allow_nil?: false,
      constraints: [one_of: [:observation, :correction, :retraction]],
      public?: false

    attribute :source, :atom, default: :synthetic_self_report, allow_nil?: false, public?: false
    attribute :value, :string, public?: false, sensitive?: true

    attribute :disposition_version, :integer, public?: false
    attribute :disposed_at, :utc_datetime_usec, public?: false

    attribute :disposition, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :protected, :deferred, :restricted, :disposed]],
      public?: false

    attribute :parent_id, :uuid, public?: false
    attribute :effective_at, :utc_datetime_usec, allow_nil?: false, public?: false
    attribute :version, :integer, allow_nil?: false, public?: false
    attribute :operation_at, :utc_datetime_usec, allow_nil?: false, public?: false
    attribute :reviewed_generation, :integer, allow_nil?: false, public?: false
    attribute :session_ref, :string, allow_nil?: false, public?: false, sensitive?: true
    attribute :right_ref, :string, allow_nil?: false, public?: false, sensitive?: true
    attribute :purpose_ref, :string, allow_nil?: false, public?: false, sensitive?: true
    create_timestamp :recorded_at, type: :utc_datetime_usec, public?: false
  end

  identities do
    identity :operation, [:subject_id, :operation_id]
  end
end

defmodule NewYou.FP004Lab.Policy do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_policies"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :set do
      public? false
      accept [:subject_id, :family_id, :version, :mode, :reason, :purpose_id, :authority_id]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :subject_id, :uuid, allow_nil?: false
    attribute :family_id, :uuid, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :mode, :atom, allow_nil?: false, constraints: [one_of: [:remove, :restricted]]
    attribute :authority_id, :uuid, allow_nil?: false
    create_timestamp :issued_at, type: :utc_datetime_usec
    attribute :reason, :string, allow_nil?: false
    attribute :purpose_id, :uuid, sensitive?: true
  end

  identities do
    identity :family, [:subject_id, :family_id, :version]
  end
end

defmodule NewYou.FP004Lab.Hold do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_holds"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :place do
      public? false
      accept [:id, :subject_id, :family_id, :reason, :authority_id, :review_at]
    end

    update :release do
      public? false
      accept [:released_at]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false, writable?: true
    attribute :subject_id, :uuid, allow_nil?: false
    attribute :family_id, :uuid, allow_nil?: false
    attribute :authority_id, :uuid, allow_nil?: false
    create_timestamp :issued_at, type: :utc_datetime_usec
    attribute :reason, :string, allow_nil?: false
    attribute :review_at, :utc_datetime_usec, allow_nil?: false
    attribute :released_at, :utc_datetime_usec
  end
end
