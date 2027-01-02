defmodule NewYou.Privacy.SyntheticDeletionScope do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Privacy,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "privacy_synthetic_deletion_scopes"
    repo NewYou.Repo

    check_constraints do
      check_constraint :health_storage_purpose, "privacy_synthetic_health_storage_purpose_shape",
        check: "health_storage_purpose IN ('unset', 'allowed', 'withdrawn')"

      check_constraint :safety_preparation_purpose, "privacy_synthetic_safety_preparation_shape",
        check: "safety_preparation_purpose IN ('unset', 'allowed', 'withdrawn')"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :register do
      public? false
      accept [:subject_id]
    end

    if Mix.env() == :test do
      update :allow_safety_preparation do
        public? false
        accept []

        change filter(
                 expr(
                   not suppressed? and safety_preparation_purpose == :unset and
                     health_storage_purpose != :withdrawn
                 )
               )

        change atomic_update(:safety_preparation_purpose, :allowed)
      end

      update :withdraw_safety_preparation do
        public? false
        accept []
        change atomic_update(:safety_preparation_purpose, :withdrawn)
      end

      update :allow_health_storage do
        public? false
        accept []
        change filter(expr(not suppressed? and health_storage_purpose == :unset))
        change atomic_update(:health_storage_purpose, :allowed)
      end

      update :withdraw_health_storage do
        public? false
        accept []
        change atomic_update(:health_storage_purpose, :withdrawn)
      end

      update :allow_attempts do
        public? false
        accept []
        change filter(expr(not suppressed? and attempt_purpose == :unset))
        change atomic_update(:attempt_purpose, :allowed)
      end

      update :withdraw_attempts do
        public? false
        accept []
        change atomic_update(:attempt_purpose, :withdrawn)
      end

      update :allow_declarations do
        public? false
        accept []
        change filter(expr(not suppressed? and declaration_purpose == :unset))
        change atomic_update(:declaration_purpose, :allowed)
      end

      update :withdraw_declarations do
        public? false
        accept []
        change atomic_update(:declaration_purpose, :withdrawn)
      end
    end

    update :suppress do
      public? false
      accept []
      change atomic_update(:suppressed?, true)
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :subject_id, :uuid, primary_key?: true, allow_nil?: false

    attribute :safety_preparation_purpose, :atom,
      allow_nil?: false,
      default: :unset,
      constraints: [one_of: [:unset, :allowed, :withdrawn]]

    attribute :health_storage_purpose, :atom,
      allow_nil?: false,
      default: :unset,
      constraints: [one_of: [:unset, :allowed, :withdrawn]]

    attribute :attempt_purpose, :atom,
      allow_nil?: false,
      default: :unset,
      constraints: [one_of: [:unset, :allowed, :withdrawn]]

    attribute :declaration_purpose, :atom,
      allow_nil?: false,
      default: :unset,
      constraints: [one_of: [:unset, :allowed, :withdrawn]]

    attribute :suppressed?, :boolean, allow_nil?: false, default: false, source: :suppressed
  end
end
