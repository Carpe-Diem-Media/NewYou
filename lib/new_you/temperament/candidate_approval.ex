defmodule NewYou.Temperament.CandidateApproval do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_candidate_approvals"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :approve do
        public? false
        accept [:review_id]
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
    create_timestamp :created_at
  end

  relationships do
    belongs_to :review, NewYou.Temperament.CandidateReview,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :decision, [:review_id]
  end
end
