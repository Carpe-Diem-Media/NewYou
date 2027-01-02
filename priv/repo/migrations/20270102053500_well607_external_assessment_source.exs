defmodule NewYou.Repo.Migrations.Well607ExternalAssessmentSource do
  @moduledoc """
  Retain neutral source constraints and explicitly admit the new external TEST
  source discriminator with immutable receipt provenance. Application owner
  validation, not this structural constraint, establishes receipt eligibility.
  """
  use Ecto.Migration

  def up do
    execute "LOCK TABLE temperament_candidates IN ACCESS EXCLUSIVE MODE"
    drop constraint(:temperament_candidates, :candidate_subject)

    create constraint(:temperament_candidates, :candidate_subject,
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
           )
  end

  def down do
    execute "LOCK TABLE temperament_candidates IN ACCESS EXCLUSIVE MODE"

    execute """
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM temperament_candidates WHERE subject->>'source' = 'external-test-v1') THEN
        RAISE EXCEPTION 'retained external Assessment source requires forward recovery';
      END IF;
    END $$;
    """

    drop constraint(:temperament_candidates, :candidate_subject)

    create constraint(:temperament_candidates, :candidate_subject,
             check: """
               digest ~ '^[a-f0-9]{64}$' AND
               (subject->>'source' = 'neutral-test-v1' AND subject->'version' = to_jsonb(version)
                AND jsonb_typeof(subject->'en') = 'object' AND jsonb_typeof(subject->'af') = 'object') IS TRUE
             """
           )
  end
end
