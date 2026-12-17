defmodule NewYou.Temperament.AssessmentPublication do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_assessment_publications"
    repo NewYou.Repo

    references do
      reference :candidate, match_with: [digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint :stage, "temperament_publication_stage",
        check:
          "stage IN ('published','retired','withdrawn') AND grant_version > 0 AND actor_id <> author_id AND version > 0"
    end

    custom_indexes do
      index [:author_id, :stage, :version]
      index [:actor_id]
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

        accept [
          :candidate_id,
          :author_id,
          :digest,
          :version,
          :reviews,
          :stage,
          :actor_id,
          :grant_id,
          :grant_version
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

    attribute :stage, :atom,
      allow_nil?: false,
      constraints: [one_of: [:published, :retired, :withdrawn]]

    attribute :digest, :string, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :reviews, :map, allow_nil?: false
    attribute :author_id, :uuid, allow_nil?: false
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    create_timestamp :created_at
  end

  relationships do
    belongs_to :candidate, NewYou.Temperament.Candidate,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :transition, [:candidate_id, :stage]
  end
end
