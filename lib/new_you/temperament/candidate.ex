defmodule NewYou.Temperament.Candidate do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_candidates"
    repo NewYou.Repo

    check_constraints do
      check_constraint :version, "candidate_version", check: "version > 0 AND grant_version > 0"

      check_constraint :subject, "candidate_subject",
        check: """
        digest ~ '^[a-f0-9]{64}$' AND
        (subject->'version' = to_jsonb(version)
         AND jsonb_typeof(subject->'en') = 'object' AND jsonb_typeof(subject->'af') = 'object'
         AND (subject->>'source' = 'neutral-test-v1'
              OR (subject->>'source' = 'external-test-v1'
                  AND jsonb_typeof(subject->'receipt') = 'object'
                  AND subject->'receipt'->>'ticket' = 'WELL-607'
                  AND subject->'receipt'->>'id' ~ '^[a-z][a-z0-9_-]{0,47}$'
                  AND subject->'receipt'->>'method_id' ~ '^[a-z][a-z0-9_-]{0,47}$'
                  AND jsonb_typeof(subject->'receipt'->'method_version') = 'number'
                  AND subject->'receipt'->>'method_version' ~ '^[1-9][0-9]{0,9}$'
                  AND jsonb_typeof(subject->'receipt'->'locale_digests') = 'object'
                  AND subject->'receipt'->'locale_digests'->>'en' ~ '^[a-f0-9]{64}$'
                  AND subject->'receipt'->'locale_digests'->>'af' ~ '^[a-f0-9]{64}$'
                  AND subject->'receipt'->>'packet_digest' ~ '^[a-f0-9]{64}$'
                  AND subject->'receipt'->>'method_digest' ~ '^[a-f0-9]{64}$'))) IS TRUE
        """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :submit do
        public? false
        accept [:id, :author_id, :grant_id, :grant_version, :digest, :version, :subject]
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
    attribute :author_id, :uuid, allow_nil?: false
    attribute :version, :integer, allow_nil?: false
    attribute :subject, :map, allow_nil?: false, sensitive?: true
    create_timestamp :created_at
  end

  identities do
    identity :version, [:author_id, :version]
    identity :subject, [:id, :digest, :author_id]
  end
end
