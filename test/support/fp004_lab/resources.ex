defmodule NewYou.FP004Lab.Domain do
  use Ash.Domain, otp_app: :new_you, validate_config_inclusion?: false

  resources do
    resource NewYou.FP004Lab.ExportAdmission
    resource NewYou.FP004Lab.ExportObservation
    resource NewYou.FP004Lab.Authority
    resource NewYou.FP004Lab.Policy
    resource NewYou.FP004Lab.Hold
    resource NewYou.FP004Lab.Event
    resource NewYou.FP004Lab.FormReceipt
    resource NewYou.FP004Lab.DeletionRequest
    resource NewYou.FP004Lab.ExportRequest
    resource NewYou.FP004Lab.Representation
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
        :recovery_receipt,
        :deletion_request_id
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
    attribute :deletion_request_id, :uuid, public?: false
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

defmodule NewYou.FP004Lab.DeletionRequest do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_deletion_requests"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :request do
      public? false
      accept [:id, :subject_id, :authority_id, :generation, :requested_at, :event_ids, :copy_ids]
    end

    update :change do
      public? false

      accept [
        :state,
        :executed_at,
        :completed_at,
        :cancelled_at,
        :inventory_version,
        :confirmed_version
      ]
    end

    update :reauthorize do
      public? false
      accept [:generation, :inventory_version, :confirmed_version]
    end

    # Private fixture time travel, separate from the lifecycle action.
    update :age_fixture do
      public? false
      accept [:requested_at]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, writable?: true, allow_nil?: false
    attribute :subject_id, :uuid, allow_nil?: false
    attribute :authority_id, :uuid, allow_nil?: false
    attribute :generation, :integer, allow_nil?: false

    attribute :state, :atom,
      allow_nil?: false,
      default: :requested,
      constraints: [one_of: [:requested, :cancelled, :pending, :completed]]

    attribute :event_ids, {:array, :uuid}, allow_nil?: false
    attribute :copy_ids, {:array, :uuid}, allow_nil?: false
    attribute :inventory_version, :integer, default: 1, allow_nil?: false
    attribute :confirmed_version, :integer
    attribute :requested_at, :utc_datetime_usec, allow_nil?: false
    attribute :cancelled_at, :utc_datetime_usec
    attribute :executed_at, :utc_datetime_usec
    attribute :completed_at, :utc_datetime_usec
  end
end

defmodule NewYou.FP004Lab.Representation do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_representations"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :register do
      public? false
      accept [:id, :subject_id]
    end

    update :record_evidence do
      public? false
      accept [:ack_request_id, :ack_version, :retired_version, :status, :payload]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, writable?: true, allow_nil?: false
    attribute :subject_id, :uuid, allow_nil?: false
    attribute :payload, :string, default: "synthetic"

    attribute :status, :atom,
      default: :registered,
      allow_nil?: false,
      constraints: [one_of: [:registered, :unresolved, :failed, :retired]]

    attribute :ack_version, :integer
    attribute :retired_version, :integer
    attribute :ack_request_id, :uuid
  end
end

defmodule NewYou.FP004Lab.ExportRequest do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_lab_exports"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :request do
      public? false

      accept [
        :subject_id,
        :authority_id,
        :generation,
        :credential_digest,
        :projection_digest,
        :expires_at
      ]
    end

    update :change do
      public? false
      accept [:state, :capability_digest, :projection_digest, :released_at]
    end

    update :age_fixture do
      public? false
      accept [:expires_at]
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
    attribute :authority_id, :uuid, allow_nil?: false
    attribute :generation, :integer, allow_nil?: false
    attribute :credential_digest, :binary, allow_nil?: false, sensitive?: true
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false

    attribute :state, :atom,
      allow_nil?: false,
      default: :requested,
      constraints: [one_of: [:requested, :ready, :released, :revoked]]

    attribute :capability_digest, :binary, sensitive?: true
    attribute :projection_digest, :binary, sensitive?: true
    attribute :released_at, :utc_datetime_usec
  end
end

defmodule NewYou.FP004Lab.ExportAdmission do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_export_admissions"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :admit do
      public? false
      accept [:request_id, :binding]
    end

    update :advance do
      public? false
      accept [:phase]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :request_id, :uuid, allow_nil?: false
    attribute :binding, :binary, allow_nil?: false, sensitive?: true

    attribute :phase, :atom,
      allow_nil?: false,
      default: :admitted,
      constraints: [
        one_of: [
          :admitted,
          :interrupted_before_release,
          :interrupted_before_handoff,
          :marker_failed,
          :release_denied,
          :released,
          :handoff_denied,
          :pending,
          :observed,
          :unknown,
          :reconciled
        ]
      ]
  end
end

defmodule NewYou.FP004Lab.ExportObservation do
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.FP004Lab.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "fp004_export_observations"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :record do
      public? false
      accept [:admission_id, :kind, :outcome, :sink_receipt_id]
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :admission_id, :uuid, allow_nil?: false
    attribute :sink_receipt_id, :uuid
    attribute :kind, :atom, allow_nil?: false, constraints: [one_of: [:initial, :resolution]]

    attribute :outcome, :atom,
      allow_nil?: false,
      constraints: [
        one_of: [
          :none,
          :partial,
          :complete,
          :unknown,
          :interrupted_before_release,
          :interrupted_before_handoff,
          :marker_failed
        ]
      ]
  end

  identities do
    identity :admission, [:admission_id, :kind]
  end
end
