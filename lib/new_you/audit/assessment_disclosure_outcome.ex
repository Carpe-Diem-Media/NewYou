defmodule NewYou.Audit.AssessmentDisclosureOutcome do
  @moduledoc """
  One immutable server observation per E1 admission. A returned Plug send
  establishes only the server handoff. Browser receipt remains unknown.
  """
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_assessment_disclosure_outcomes"
    repo NewYou.Repo

    check_constraints do
      check_constraint :observation, "assessment_disclosure_observation",
        check: "observation IN ('response_sent','unknown')"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :settle do
        public? false
        accept [:disclosure_id, :observation]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :observation, :atom,
      allow_nil?: false,
      constraints: [one_of: [:response_sent, :unknown]]

    create_timestamp :recorded_at
  end

  relationships do
    belongs_to :disclosure, NewYou.Audit.AssessmentDisclosure do
      primary_key? true
      allow_nil? false
      attribute_writable? true
    end
  end
end
