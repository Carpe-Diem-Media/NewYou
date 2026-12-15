defmodule NewYou.Audit.AssessmentDisclosure do
  @moduledoc "Admission to release one exact TEST payload. Browser receipt is unknown."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Audit,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "audit_assessment_disclosures"
    repo NewYou.Repo

    references do
      reference :candidate, match_with: [digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint :field_set, "assessment_disclosure_scope",
        check:
          "field_set IN ('approved_preview','review_input') AND locale IN ('en','af') AND grant_version > 0"
    end

    custom_indexes do
      index [:candidate_id]
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :admit do
        public? false

        accept [
          :candidate_id,
          :author_id,
          :actor_id,
          :grant_id,
          :grant_version,
          :digest,
          :locale,
          :field_set
        ]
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
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :author_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    attribute :digest, :string, allow_nil?: false
    attribute :locale, :string, allow_nil?: false, constraints: [match: ~r/\A(en|af)\z/]

    attribute :field_set, :atom,
      allow_nil?: false,
      constraints: [one_of: [:approved_preview, :review_input]]

    create_timestamp :created_at
  end

  relationships do
    has_one :outcome, NewYou.Audit.AssessmentDisclosureOutcome,
      destination_attribute: :disclosure_id

    belongs_to :candidate, NewYou.Temperament.Candidate,
      allow_nil?: false,
      attribute_writable?: true
  end
end
