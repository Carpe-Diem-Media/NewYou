defmodule NewYou.Temperament.CandidateReview do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_candidate_reviews"
    repo NewYou.Repo

    references do
      reference :candidate, match_with: [digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint :scope, "candidate_independent_review",
        check:
          "author_id <> actor_id AND grant_version > 0 AND scope IN ('methodology','content','en','af','editorial')"
    end

    custom_indexes do
      index [:actor_id]
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :review do
        public? false

        accept [
          :id,
          :actor_id,
          :author_id,
          :grant_id,
          :grant_version,
          :candidate_id,
          :digest,
          :scope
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
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    attribute :digest, :string, allow_nil?: false, constraints: [match: ~r/\A[a-f0-9]{64}\z/]
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :author_id, :uuid, allow_nil?: false

    attribute :scope, :atom,
      allow_nil?: false,
      constraints: [one_of: [:methodology, :content, :en, :af, :editorial]]

    create_timestamp :created_at
  end

  relationships do
    belongs_to :candidate, NewYou.Temperament.Candidate,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :delegation, [:candidate_id, :grant_id]
  end
end
