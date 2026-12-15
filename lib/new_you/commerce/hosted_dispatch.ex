defmodule NewYou.Commerce.HostedDispatch do
  @moduledoc false

  require Ash.Query

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Commerce,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  def source_digest(snapshot),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(snapshot, [:deterministic]))

  postgres do
    table "commerce_hosted_dispatches"
    repo NewYou.Repo

    references do
      reference :purchase, on_delete: :restrict
    end

    custom_indexes do
      index [:verify_after], where: "verify_after IS NOT NULL", name: "hosted_dispatch_verify_due"
    end

    check_constraints do
      check_constraint :latest_verify_reason, "hosted_dispatch_latest_verify_reason",
        check: """
        latest_verify_reason IS NULL OR (integration = 'voelgoedwinkel' AND claim_id IS NOT NULL
          AND latest_verify_reason IN ('awaiting_payment_evidence', 'payment_failed',
                                       'insufficient_funds', 'checkout_abandoned'))
        OR (integration = 'voelgoedwinkel' AND environment = 'test' AND claim_id IS NOT NULL
          AND latest_verify_reason = 'verification_unavailable')
        OR (integration = 'local_fixture' AND claim_id IS NOT NULL AND latest_verify_reason IN
          ('awaiting_payment_evidence', 'payment_failed', 'insufficient_funds', 'checkout_abandoned',
           'verifying', 'verification_unavailable'))
        """

      check_constraint :initialize_diagnostic, "hosted_dispatch_initialize_diagnostic",
        check: """
        initialize_diagnostic IS NULL OR (integration = 'voelgoedwinkel' AND claim_id IS NOT NULL
          AND jsonb_typeof(initialize_diagnostic) = 'object' AND initialize_diagnostic @> '{"version":1}'
          AND octet_length(initialize_diagnostic::text) <= 1024)
        """

      check_constraint [
                         :fixture_port,
                         :fixture_certificate,
                         :claim_id,
                         :verify_round,
                         :verify_after
                       ],
                       "hosted_dispatch_verify_schedule",
                       check: """
                       verify_round BETWEEN 0 AND 6 AND
                       (fixture_port IS NULL OR (fixture_port BETWEEN 1 AND 65535 AND claim_id IS NOT NULL)) AND
                       (fixture_certificate IS NULL OR
                         (fixture_port IS NOT NULL AND octet_length(fixture_certificate) BETWEEN 1 AND 8192)) AND
                       (verify_after IS NULL OR fixture_port IS NOT NULL OR
                         (integration = 'voelgoedwinkel' AND claim_id IS NOT NULL))
                       """

      check_constraint [:provider, :integration, :environment, :channel],
                       "commerce_hosted_dispatches_test_scope",
                       check: """
                       provider = 'paystack' AND integration IN ('local_fixture', 'voelgoedwinkel') AND
                       environment = 'test' AND channel = 'card'
                       """

      check_constraint [:integration, :provider_capability],
                       "commerce_hosted_dispatches_integration_isolation",
                       check: """
                       (integration = 'local_fixture' AND provider_capability IS NULL) OR
                       (integration = 'voelgoedwinkel' AND fixture_code IS NULL AND fixture_port IS NULL AND
                         fixture_certificate IS NULL AND
                         (provider_capability IS NULL OR
                           (claim_id IS NOT NULL AND length(provider_capability) <= 504 AND provider_capability ~ '^XCP[.][A-Za-z0-9_-]+$')))
                       """

      check_constraint [:reference, :source_digest],
                       "commerce_hosted_dispatches_binding",
                       check: "reference ~ '^[0-9a-f]{32}$' AND octet_length(source_digest) = 32"

      check_constraint [:claim_id, :fixture_code], "commerce_hosted_dispatches_claim",
        check: """
        fixture_code IS NULL OR
          (claim_id IS NOT NULL AND fixture_code ~ '^[a-zA-Z0-9_-]{1,128}$')
        """
    end
  end

  if Mix.env() == :test do
    oban do
      triggers do
        trigger :verify_fixture_reference do
          action :verify_fixture_reference
          read_action :read_fixture_verify_candidates
          worker_read_action :read
          where expr(not is_nil(fixture_certificate) and verify_after <= now())
          scheduler_cron "* * * * *"
          queue :commerce_fixture
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.VerifyFixtureReference
          scheduler_module_name NewYou.Commerce.Schedulers.VerifyFixtureReference
        end

        trigger :verify_provider_list_reference do
          action :verify_provider_list_reference
          read_action :read_provider_list_candidates
          worker_read_action :read
          where expr(integration == :voelgoedwinkel and verify_after <= now())
          scheduler_cron "* * * * *"
          queue :commerce_fixture
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.VerifyProviderListReference
          scheduler_module_name NewYou.Commerce.Schedulers.VerifyProviderListReference
        end
      end
    end
  end

  if Mix.env() == :dev do
    oban do
      triggers do
        trigger :verify_paystack_test_reference do
          action :verify_paystack_test_reference

          where expr(integration == :voelgoedwinkel and verify_after <= now())

          scheduler_cron "* * * * *"
          queue :commerce
          log_errors? false
          log_final_error? false
          worker_module_name NewYou.Commerce.Workers.VerifyPaystackTestReference
          scheduler_module_name NewYou.Commerce.Schedulers.VerifyPaystackTestReference
        end
      end
    end
  end

  actions do
    read :read do
      primary? true
      public? false

      pagination do
        keyset? true
        required? false
      end
    end

    if Mix.env() == :test do
      read :read_fixture_verify_candidates do
        public? false

        pagination do
          keyset? true
          required? false
        end

        # The proof invokes the real scheduler synchronously. Limit its read
        # only in the process holding the owned fixture attempt.
        prepare fn query, _ ->
          case Process.get({__MODULE__, :verify_fixture_attempt}) do
            nil -> query
            attempt_id -> Ash.Query.filter(query, attempt_id == ^attempt_id)
          end
        end
      end

      read :read_provider_list_candidates do
        public? false
        pagination keyset?: true, required?: false

        prepare fn query, _ ->
          case Process.get({__MODULE__, :provider_list_attempt}) do
            nil -> query
            attempt_id -> Ash.Query.filter(query, attempt_id == ^attempt_id)
          end
        end
      end
    end

    create :bind do
      public? false

      accept [
        :attempt_id,
        :reference,
        :source_digest,
        :provider,
        :integration,
        :environment,
        :channel
      ]
    end

    update :claim do
      public? false

      accept if(Mix.env() == :test,
               do: [:fixture_port, :fixture_certificate, :verify_after],
               else: [:verify_after]
             )

      argument :claim_id, :uuid, allow_nil?: false
      change filter(expr(is_nil(claim_id)))
      change set_attribute(:claim_id, arg(:claim_id))
    end

    if Mix.env() in [:dev, :test] do
      update :defer_verify do
        public? false
        accept [:verify_after, :verify_round]

        if Mix.env() == :dev do
          change filter(
                   expr(
                     not is_nil(verify_after) or
                       (integration == :voelgoedwinkel and not is_nil(claim_id) and
                          verify_round == 0)
                   )
                 )

          change set_attribute(:latest_verify_reason, :awaiting_payment_evidence)
        else
          change filter(expr(not is_nil(verify_after)))
        end
      end

      if Mix.env() == :test do
        update :schedule_list_recovery do
          public? false
          accept [:verify_after]

          change filter(
                   expr(
                     integration == :voelgoedwinkel and environment == :test and
                       not is_nil(claim_id) and is_nil(verify_after) and verify_round == 0
                   )
                 )
        end

        update :reserve_fixture_verify do
          public? false
          accept [:verify_after, :verify_round]
          change filter(expr(integration == :local_fixture and not is_nil(claim_id)))
          change set_attribute(:latest_verify_reason, :verifying)
        end
      end

      update :respect_retry_after do
        public? false
        accept []
        argument :retry_after, AshPostgres.TimestamptzUsec, allow_nil?: false
        argument :reservation_due, AshPostgres.TimestamptzUsec, allow_nil?: false

        change filter(
                 expr(
                   verify_after == ^arg(:reservation_due) and verify_after < ^arg(:retry_after)
                 )
               )

        change set_attribute(:verify_after, arg(:retry_after))
      end

      update :close_verify do
        public? false
        accept []
        change set_attribute(:verify_after, nil)
      end
    end

    if Mix.env() in [:dev, :test] do
      @reason_integrations if(Mix.env() == :test,
                             do: [:local_fixture, :voelgoedwinkel],
                             else: [:voelgoedwinkel]
                           )

      update :retain_verify_reason do
        public? false
        accept [:latest_verify_reason]

        argument :reservation_due, AshPostgres.TimestamptzUsec, allow_nil?: false
        validate present(:latest_verify_reason)

        change filter(
                 expr(
                   integration in @reason_integrations and environment == :test and
                     verify_after == ^arg(:reservation_due)
                 )
               )
      end
    end

    if Mix.env() == :dev do
      action :verify_paystack_test_reference do
        public? false
        argument :primary_key, :map, allow_nil?: false, sensitive?: true
        run NewYou.Commerce.VerifyPaystackTestReference
      end
    end

    if Mix.env() == :test do
      action :verify_fixture_reference do
        public? false
        argument :primary_key, :map, allow_nil?: false
        run NewYou.Commerce.VerifyFixtureReference
      end

      action :verify_provider_list_reference do
        public? false
        argument :primary_key, :map, allow_nil?: false
        run NewYou.Commerce.VerifyProviderListReference
      end

      update :retain do
        public? false
        accept [:fixture_code]

        argument :expected_claim_id, :uuid, allow_nil?: false
        change filter(expr(claim_id == ^arg(:expected_claim_id) and is_nil(fixture_code)))
        validate present(:fixture_code)
      end
    end

    update :retain_initialize_failure do
      public? false
      accept [:initialize_diagnostic]
      argument :expected_claim_id, :uuid, allow_nil?: false
      validate present(:initialize_diagnostic)

      change filter(
               expr(
                 integration == :voelgoedwinkel and claim_id == ^arg(:expected_claim_id) and
                   is_nil(initialize_diagnostic) and is_nil(provider_capability)
               )
             )
    end

    update :retain_provider_capability do
      public? false
      accept [:provider_capability]

      argument :expected_claim_id, :uuid, allow_nil?: false

      change filter(
               expr(
                 integration == :voelgoedwinkel and claim_id == ^arg(:expected_claim_id) and
                   is_nil(provider_capability)
               )
             )

      validate present(:provider_capability)
    end
  end

  policies do
    if Mix.env() == :test do
      policy action([
               :read,
               :read_fixture_verify_candidates,
               :verify_fixture_reference,
               :read_provider_list_candidates,
               :verify_provider_list_reference
             ]) do
        authorize_if AshOban.Checks.AshObanInteraction
      end
    else
      if Mix.env() == :dev do
        policy action([:read, :verify_paystack_test_reference]) do
          authorize_if AshOban.Checks.AshObanInteraction
        end
      else
        policy always() do
          forbid_if always()
        end
      end
    end
  end

  attributes do
    attribute :reference, :string, allow_nil?: false, sensitive?: true
    attribute :source_digest, :binary, allow_nil?: false, sensitive?: true
    attribute :provider, :atom, allow_nil?: false, constraints: [one_of: [:paystack]]

    attribute :integration, :atom,
      allow_nil?: false,
      constraints: [one_of: [:local_fixture, :voelgoedwinkel]]

    attribute :environment, :atom, allow_nil?: false, constraints: [one_of: [:test]]
    attribute :channel, :atom, allow_nil?: false, constraints: [one_of: [:card]]
    attribute :claim_id, :uuid

    attribute :initialize_diagnostic, :map,
      sensitive?: true,
      constraints: [fields: NewYou.Commerce.PaystackResponse.fields()]

    attribute :fixture_port, :integer, constraints: [min: 1, max: 65_535]
    attribute :fixture_certificate, :binary, sensitive?: true
    attribute :verify_after, AshPostgres.TimestamptzUsec

    attribute :latest_verify_reason, :atom,
      constraints: [
        one_of: [
          :awaiting_payment_evidence,
          :payment_failed,
          :insufficient_funds,
          :checkout_abandoned,
          :verifying,
          :verification_unavailable
        ]
      ]

    attribute :verify_round, :integer,
      default: 0,
      allow_nil?: false,
      constraints: [min: 0, max: 6]

    attribute :fixture_code, :string,
      sensitive?: true,
      constraints: [trim?: false, max_length: 128]

    attribute :provider_capability, :string,
      sensitive?: true,
      constraints: [trim?: false, max_length: 504]
  end

  relationships do
    belongs_to :purchase, NewYou.Commerce.Purchase do
      source_attribute :attempt_id
      destination_attribute :attempt_id
      primary_key? true
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :scoped_reference, [:provider, :integration, :environment, :reference]
  end
end
