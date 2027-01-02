defmodule NewYou.Content.AssessmentInterpretationPublication do
  @moduledoc "Separate exact interpretation release and withdrawal evidence; no participant publication."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Content,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "content_assessment_interpretation_publications"
    repo NewYou.Repo

    references do
      reference :interpretation,
        on_delete: :restrict,
        match_with: [digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint [:stage, :actor_id, :author_id],
                       "assessment_interpretation_publication_scope",
                       check:
                         "actor_id <> author_id AND grant_version > 0 AND stage IN ('published','withdrawn') AND jsonb_typeof(reviews) = 'object'"
    end

    custom_statements do
      statement :immutable_evidence do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_publications FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON content_assessment_interpretation_publications;"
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
          :author_id,
          :actor_id,
          :grant_id,
          :grant_version,
          :digest,
          :reviews,
          :stage,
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
    uuid_v7_primary_key :id
    attribute :author_id, :uuid, allow_nil?: false
    attribute :actor_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    attribute :digest, :string, allow_nil?: false, sensitive?: true
    attribute :reviews, :map, allow_nil?: false
    attribute :stage, :atom, allow_nil?: false, constraints: [one_of: [:published, :withdrawn]]
    create_timestamp :created_at
  end

  relationships do
    belongs_to :interpretation, NewYou.Content.AssessmentInterpretation,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :transition, [:interpretation_id, :stage]
  end
end
