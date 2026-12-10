defmodule NewYou.Commerce.ReconciliationObservation do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  postgres do
    table "commerce_reconciliation_observations"
    repo NewYou.Repo

    references do
      reference :window, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:digest, :payload, :state, :due_at], "reconciliation_observation_shape",
        check: """
        octet_length(digest) = 32 AND attempts BETWEEN 0 AND 6 AND
        (payload IS NULL OR (jsonb_typeof(payload) = 'object' AND octet_length(payload::text) <= 512)) AND
        ((state = 'resolved' AND payload IS NOT NULL AND due_at IS NULL AND reason IS NULL) OR
         (state = 'unresolved' AND reason IS NOT NULL AND ((payload IS NULL) = (due_at IS NULL) OR (attempts = 6 AND due_at IS NULL))))
        """
    end

    custom_indexes do
      index [:due_at, :id], where: "due_at IS NOT NULL", name: "reconciliation_observation_due"

      index [:window_id, :inserted_at],
        where: "state = 'unresolved'",
        name: "reconciliation_observation_unresolved"
    end
  end

  if Mix.env() == :test do
    oban do
      triggers do
        trigger :qualify do
          action :qualify
          where expr(not is_nil(due_at) and due_at <= now())
          scheduler_cron "* * * * *"
          queue :commerce_fixture_reconciliation
          read_action :due
          record_limit 50
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.QualifyReconciliationObservation
          scheduler_module_name NewYou.Commerce.Schedulers.QualifyReconciliationObservations
        end
      end
    end

    actions do
      read :read do
        primary? true
        public? false
        pagination keyset?: true, required?: false
      end

      read :due do
        public? false
        pagination keyset?: true, required?: false
        prepare build(sort: [due_at: :asc, id: :asc])
      end

      create :capture do
        public? false
        accept [:window_id, :digest, :payload, :state, :reason, :due_at, :page_position]
        upsert? true
        upsert_identity :evidence
        upsert_fields []
        upsert_condition expr(false)
        return_skipped_upsert? true
      end

      update :classify do
        public? false
        require_atomic? false
        accept [:state, :reason, :attempts, :due_at]
      end

      action :qualify do
        public? false
        argument :primary_key, :map, allow_nil?: false, sensitive?: true
        run {NewYou.Commerce.FixtureReconciliationWork, operation: :qualify}
      end
    end

    policies do
      policy action([:read, :due, :qualify]) do
        authorize_if AshOban.Checks.AshObanInteraction
      end
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :digest, :binary, allow_nil?: false, sensitive?: true
    attribute :payload, :map, sensitive?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :unresolved,
      constraints: [one_of: [:unresolved, :resolved]]

    attribute :reason, :atom,
      constraints: [
        one_of: [
          :pending,
          :invalid_observation,
          :awaiting_source,
          :owner_unresolved,
          :contradictory_evidence,
          :owner_failure
        ]
      ]

    attribute :page_position, :integer, constraints: [min: 0]
    attribute :attempts, :integer, allow_nil?: false, default: 0
    attribute :due_at, :utc_datetime_usec
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :window, NewYou.Commerce.ReconciliationWindow, allow_nil?: false
  end

  calculations do
    calculate :provider_object_id, :string, expr(fragment("? ->> 'provider_object_id'", payload))
  end

  identities do
    identity :evidence, [:window_id, :digest]
  end
end
