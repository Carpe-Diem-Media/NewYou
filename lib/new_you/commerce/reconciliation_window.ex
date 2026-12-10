defmodule NewYou.Commerce.ReconciliationWindow do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  postgres do
    table "commerce_reconciliation_windows"
    repo NewYou.Repo

    check_constraints do
      check_constraint [:source], "reconciliation_window_source",
        check: "source IN ('local_fixture', 'paystack_list')"

      check_constraint [:feed, :from_at, :until_at, :position, :terminal?, :fence, :due_at],
                       "reconciliation_window_shape",
                       check: """
                       feed IN ('payment', 'refund', 'dispute') AND from_at < until_at AND
                       until_at - from_at <= interval '1 day' AND position >= 0 AND fence >= 0 AND
                       CASE WHEN terminal THEN due_at IS NULL AND reason IS NULL
                            WHEN reason = 'exhausted' THEN
                              due_at IS NULL AND position > 0 AND mod(position, 1000) = 0
                            ELSE due_at IS NOT NULL END AND
                       failures BETWEEN 0 AND 6
                       """
    end

    custom_indexes do
      index [:due_at, :id], where: "NOT terminal", name: "reconciliation_window_due"
    end
  end

  if Mix.env() == :test do
    oban do
      triggers do
        trigger :read_page do
          action :read_page
          where expr(not terminal? and due_at <= now())
          scheduler_cron "* * * * *"
          queue :commerce_fixture_reconciliation
          read_action :due
          record_limit 20
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.ReadReconciliationPage
          scheduler_module_name NewYou.Commerce.Schedulers.ReadReconciliationPages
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

      create :open do
        public? false
        accept [:feed, :from_at, :until_at, :due_at, :source]
      end

      update :progress do
        public? false
        require_atomic? false

        accept [
          :position,
          :terminal?,
          :fence,
          :due_at,
          :failures,
          :reason,
          :boundary_digest,
          :previous_page_digest
        ]
      end

      action :read_page do
        public? false
        argument :primary_key, :map, allow_nil?: false, sensitive?: true
        run {NewYou.Commerce.FixtureReconciliationWork, operation: :read_page}
      end
    end

    policies do
      policy action([:read, :due, :read_page]) do
        authorize_if AshOban.Checks.AshObanInteraction
      end
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :source, :atom,
      allow_nil?: false,
      default: :local_fixture,
      constraints: [one_of: [:local_fixture, :paystack_list]]

    attribute :feed, :atom,
      allow_nil?: false,
      constraints: [one_of: [:payment, :refund, :dispute]]

    attribute :from_at, :utc_datetime_usec, allow_nil?: false
    attribute :until_at, :utc_datetime_usec, allow_nil?: false
    attribute :position, :integer, allow_nil?: false, default: 0
    attribute :terminal?, :boolean, allow_nil?: false, default: false, source: :terminal
    attribute :fence, :integer, allow_nil?: false, default: 0
    attribute :due_at, :utc_datetime_usec
    attribute :boundary_digest, :binary
    attribute :previous_page_digest, :binary

    attribute :failures, :integer, allow_nil?: false, default: 0

    attribute :reason, :atom,
      constraints: [
        one_of: [
          :timeout,
          :unavailable,
          :rate_limited,
          :invalid_page,
          :exhausted,
          :empty_boundary,
          :short_boundary
        ]
      ]
  end
end
