defmodule NewYou.Content.AssessmentInterpretationReview do
  @moduledoc "Independent interpretation review, distinct from questionnaire review."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Content,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "content_assessment_interpretation_reviews"
    repo NewYou.Repo

    references do
      reference :interpretation,
        on_delete: :restrict,
        match_with: [digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint [:scope, :actor_id, :author_id], "assessment_interpretation_review_scope",
        check:
          "actor_id <> author_id AND grant_version > 0 AND scope IN ('methodology','content','en','af','editorial')"
    end

    custom_statements do
      statement :immutable_evidence do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_reviews FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON content_assessment_interpretation_reviews;"
      end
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
          :id,
          :actor_id,
          :author_id,
          :grant_id,
          :grant_version,
          :digest,
          :scope,
          :interpretation_id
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
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :author_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    attribute :digest, :string, allow_nil?: false, sensitive?: true

    attribute :scope, :atom,
      allow_nil?: false,
      constraints: [one_of: [:methodology, :content, :en, :af, :editorial]]

    create_timestamp :created_at
  end

  relationships do
    belongs_to :interpretation, NewYou.Content.AssessmentInterpretation,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :exact_scope, [:interpretation_id, :scope]
  end
end
