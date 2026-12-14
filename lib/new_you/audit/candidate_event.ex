defmodule NewYou.Audit.CandidateEvent do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_candidate_events"
    repo NewYou.Repo

    check_constraints do
      check_constraint :stage, "candidate_event_stage", check: "stage IN ('reviewed','approved')"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :record do
        public? false
        accept [:review_id, :actor_id, :grant_id, :stage]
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
    attribute :review_id, :uuid, allow_nil?: false
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :stage, :atom, allow_nil?: false, constraints: [one_of: [:reviewed, :approved]]
    create_timestamp :created_at
  end

  identities do
    identity :receipt, [:review_id, :stage]
  end
end
