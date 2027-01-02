defmodule NewYou.Content.AssessmentInterpretation do
  @moduledoc "One immutable bounded interpretation package for the exact original Assessment candidate; no delivery authority."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Content,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "content_assessment_interpretations"
    repo NewYou.Repo

    references do
      reference :candidate,
        on_delete: :restrict,
        match_with: [candidate_digest: :digest, author_id: :author_id]
    end

    check_constraints do
      check_constraint [:version, :package, :digest], "assessment_interpretation_shape",
        check: """
        (version = 1 AND candidate_version > 0 AND method_version > 0 AND grant_version > 0
          AND digest ~ '^[a-f0-9]{64}$' AND method_digest ~ '^[a-f0-9]{64}$'
          AND authority_receipt_digest ~ '^[a-f0-9]{64}$' AND jsonb_typeof(authority_bindings) = 'object'
          AND package->>'source' = 'neutral-interpretation-test-v1'
          AND package->'version' = to_jsonb(version)
          AND jsonb_typeof(package->'en') = 'object' AND jsonb_typeof(package->'af') = 'object') IS TRUE
        """
    end

    custom_statements do
      statement :immutable_evidence do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretations FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON content_assessment_interpretations;"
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
          :author_id,
          :grant_id,
          :grant_version,
          :candidate_id,
          :candidate_version,
          :candidate_digest,
          :method_id,
          :method_version,
          :method_digest,
          :version,
          :digest,
          :package,
          :authority_receipt_digest,
          :authority_bindings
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
    attribute :author_id, :uuid, allow_nil?: false
    attribute :grant_id, :uuid, allow_nil?: false
    attribute :grant_version, :integer, allow_nil?: false
    attribute :candidate_version, :integer, allow_nil?: false
    attribute :candidate_digest, :string, allow_nil?: false, sensitive?: true
    attribute :method_id, :string, allow_nil?: false
    attribute :method_version, :integer, allow_nil?: false
    attribute :method_digest, :string, allow_nil?: false, sensitive?: true
    attribute :version, :integer, allow_nil?: false
    attribute :digest, :string, allow_nil?: false, sensitive?: true
    attribute :package, :map, allow_nil?: false, sensitive?: true
    attribute :authority_receipt_digest, :string, allow_nil?: false, sensitive?: true
    attribute :authority_bindings, :map, allow_nil?: false, sensitive?: true
    create_timestamp :created_at
  end

  relationships do
    belongs_to :candidate, NewYou.Temperament.Candidate,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :initial_candidate, [:candidate_id]
    identity :exact_subject, [:id, :digest, :author_id]
  end
end
