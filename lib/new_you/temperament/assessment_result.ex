defmodule NewYou.Temperament.AssessmentResult do
  @moduledoc """
  Immutable raw result of one method-pinned accepted assessment attempt.
  The owning attempt remains the source of acceptance and pending fulfilment.
  This row is neither a report candidate, paid availability nor consumption.
  """

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_assessment_results"
    repo NewYou.Repo

    # The result has no independent subject or lawful post-erase relationship.
    references do
      reference :attempt, on_delete: :delete
    end

    custom_statements do
      statement :assessment_result_guard_function do
        after_tables ["temperament_attempts", "temperament_candidates"]

        up """
        CREATE FUNCTION temperament_assessment_result_guard() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          IF TG_OP = 'UPDATE' THEN
            RAISE EXCEPTION 'assessment result is immutable' USING ERRCODE = '23514';
          END IF;
          IF NOT EXISTS (
            SELECT 1 FROM temperament_attempts a JOIN temperament_candidates c
              ON c.id=a.candidate_id AND c.author_id=a.author_id AND c.digest=a.frozen_candidate_digest
            WHERE a.id=NEW.attempt_id AND a.accepted_at=NEW.accepted_at
              AND a.submission_operation_id=NEW.submission_operation_id
              AND a.candidate_id=NEW.candidate_id AND c.version=NEW.candidate_version
              AND a.frozen_candidate_digest=NEW.candidate_digest
              AND a.frozen_method_id=NEW.method_id AND a.frozen_method_version=NEW.method_version
              AND a.frozen_method_digest=NEW.method_digest AND a.frozen_source_digest=NEW.source_digest
              AND a.locale=NEW.locale AND a.frozen_revision=NEW.frozen_revision
          ) THEN
            RAISE EXCEPTION 'assessment result provenance does not match accepted input' USING ERRCODE = '23514';
          END IF;
          RETURN NEW;
        END;
        $$;
        """

        down "DROP FUNCTION temperament_assessment_result_guard();"
      end

      statement :assessment_result_guard_trigger do
        after_tables ["temperament_attempts", "temperament_candidates"]

        up "CREATE TRIGGER temperament_assessment_result_guard BEFORE INSERT OR UPDATE ON temperament_assessment_results FOR EACH ROW EXECUTE FUNCTION temperament_assessment_result_guard();"

        down "DROP TRIGGER temperament_assessment_result_guard ON temperament_assessment_results;"
      end
    end

    check_constraints do
      check_constraint [:candidate_digest, :method_digest, :source_digest, :projection],
                       "assessment_result_provenance",
                       check: """
                       (candidate_version > 0 AND method_version > 0 AND frozen_revision >= 0
                         AND locale IN ('en','af') AND candidate_digest ~ '^[a-f0-9]{64}$'
                         AND method_digest ~ '^[a-f0-9]{64}$' AND source_digest ~ '^[a-f0-9]{64}$'
                         AND jsonb_typeof(projection) = 'object' AND jsonb_typeof(projection->'raw') = 'object'
                         AND jsonb_typeof(projection->'fractions') = 'object'
                         AND jsonb_typeof(projection->'rank_groups') = 'array') IS TRUE
                       """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :prepare do
        public? false

        accept [
          :attempt_id,
          :submission_operation_id,
          :candidate_id,
          :candidate_version,
          :candidate_digest,
          :method_id,
          :method_version,
          :method_digest,
          :source_digest,
          :locale,
          :frozen_revision,
          :accepted_at,
          :projection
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
    attribute :submission_operation_id, :uuid, allow_nil?: false
    attribute :candidate_id, :uuid, allow_nil?: false
    attribute :candidate_version, :integer, allow_nil?: false
    attribute :candidate_digest, :string, allow_nil?: false, sensitive?: true
    attribute :method_id, :string, allow_nil?: false
    attribute :method_version, :integer, allow_nil?: false
    attribute :method_digest, :string, allow_nil?: false, sensitive?: true
    attribute :source_digest, :string, allow_nil?: false, sensitive?: true
    attribute :locale, :string, allow_nil?: false
    attribute :frozen_revision, :integer, allow_nil?: false
    attribute :accepted_at, AshPostgres.TimestamptzUsec, allow_nil?: false
    attribute :projection, :map, allow_nil?: false, sensitive?: true
  end

  relationships do
    belongs_to :attempt, NewYou.Temperament.Attempt,
      allow_nil?: false,
      attribute_writable?: true,
      public?: false
  end

  identities do
    identity :attempt, [:attempt_id]
  end
end
