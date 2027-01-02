defmodule NewYou.Safety.EvidenceBasis do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Safety,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "safety_evidence_bases"
    repo NewYou.Repo

    check_constraints do
      check_constraint [:catalogue_version, :revision, :digest], "safety_evidence_basis_shape",
        check: "catalogue_version = 'fixture_v1' AND revision > 0 AND digest ~ '^[0-9a-f]{64}$'"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :retain do
        public? false

        accept [
          :recipient_id,
          :purchase_id,
          :right_id,
          :payment_id,
          :catalogue_version,
          :revision,
          :digest
        ]
      end

      destroy :erase do
        public? false
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :recipient_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :purchase_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :right_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :payment_id, :uuid, allow_nil?: false, sensitive?: true
    attribute :catalogue_version, :atom, allow_nil?: false, constraints: [one_of: [:fixture_v1]]
    attribute :revision, :integer, allow_nil?: false, constraints: [min: 1]

    attribute :digest, :string,
      allow_nil?: false,
      sensitive?: true,
      constraints: [min_length: 64, max_length: 64, match: ~r/\A[0-9a-f]{64}\z/]

    create_timestamp :known_at, type: :utc_datetime_usec
  end

  identities do
    identity :exact_basis_revision, [
      :recipient_id,
      :purchase_id,
      :right_id,
      :payment_id,
      :catalogue_version,
      :revision
    ]
  end
end
