defmodule NewYou.Repo.Migrations.Well613ReportOwner do
  @moduledoc """
  Native fictional interpretation and immutable report candidate schema.
  Generated resource snapshots with protected populated downgrade.
  """

  use Ecto.Migration

  def up do
    create table(:temperament_assessment_reports, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :interpretation_digest, :text, null: false
      add :language_version, :text, null: false
      add :language_digest, :text, null: false
      add :source_digest, :text, null: false
      add :locale, :text, null: false
      add :generated_on, :date, null: false
      add :sections, :map, null: false

      add :result_id,
          references(:temperament_assessment_results,
            column: :id,
            name: "temperament_assessment_reports_result_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create unique_index(:temperament_assessment_reports, [:result_id],
             name: "temperament_assessment_reports_result_index"
           )

    alter table(:temperament_assessment_reports) do
      add :interpretation_id, :uuid, null: false
    end

    create table(:content_assessment_interpretation_publications, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :author_id, :uuid, null: false
      add :actor_id, :uuid, null: false
      add :grant_id, :uuid, null: false
      add :grant_version, :bigint, null: false
      add :digest, :text, null: false
      add :reviews, :map, null: false
      add :stage, :text, null: false

      add :created_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :interpretation_id, :uuid, null: false
    end

    create unique_index(
             :content_assessment_interpretation_publications,
             [:interpretation_id, :stage],
             name: "content_assessment_interpretation_publications_transition_index"
           )

    create table(:content_assessment_interpretation_approvals, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true

      add :created_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :review_id, :uuid, null: false
    end

    create unique_index(:content_assessment_interpretation_approvals, [:review_id],
             name: "content_assessment_interpretation_approvals_decision_index"
           )

    create table(:content_assessment_interpretation_reviews, primary_key: false) do
      add :id, :uuid, null: false, primary_key: true
    end

    alter table(:content_assessment_interpretation_approvals) do
      modify :review_id,
             references(:content_assessment_interpretation_reviews,
               column: :id,
               name: "content_assessment_interpretation_approvals_review_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :restrict
             )
    end

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_approvals FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    alter table(:content_assessment_interpretation_reviews) do
      add :actor_id, :uuid, null: false
      add :author_id, :uuid, null: false
      add :grant_id, :uuid, null: false
      add :grant_version, :bigint, null: false
      add :digest, :text, null: false
      add :scope, :text, null: false

      add :created_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :interpretation_id, :uuid, null: false
    end

    create unique_index(:content_assessment_interpretation_reviews, [:interpretation_id, :scope],
             name: "content_assessment_interpretation_reviews_exact_scope_index"
           )

    create table(:content_assessment_interpretations, primary_key: false) do
      add :id, :uuid, null: false, primary_key: true
    end

    alter table(:temperament_assessment_reports) do
      modify :interpretation_id,
             references(:content_assessment_interpretations,
               column: :id,
               name: "temperament_assessment_reports_interpretation_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :restrict
             )
    end

    create constraint(:temperament_assessment_reports, :assessment_report_complete_shape,
             check: """
               (locale IN ('en','af') AND interpretation_digest ~ '^[a-f0-9]{64}$'
               AND language_digest ~ '^[a-f0-9]{64}$' AND source_digest ~ '^[a-f0-9]{64}$'
               AND jsonb_typeof(sections) = 'object' AND sections ?& ARRAY[
               'primary_temperament','secondary_temperament','exact_score_breakdown','strengths','vulnerabilities',
               'stress_response','eating_and_health_patterns','communication_style','practical_health_strategies',
               'faith_reflection','next_recommended_product','limitations_and_disclaimer']) IS TRUE

             """
           )

    alter table(:content_assessment_interpretations) do
      add :author_id, :uuid, null: false
      add :grant_id, :uuid, null: false
      add :grant_version, :bigint, null: false
      add :candidate_version, :bigint, null: false
      add :candidate_digest, :text, null: false
      add :method_id, :text, null: false
      add :method_version, :bigint, null: false
      add :method_digest, :text, null: false
      add :version, :bigint, null: false
      add :digest, :text, null: false
      add :package, :map, null: false
      add :authority_receipt_digest, :text, null: false
      add :authority_bindings, :map, null: false

      add :created_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :candidate_id, :uuid, null: false
    end

    create unique_index(:content_assessment_interpretations, [:id, :digest, :author_id],
             name: "content_assessment_interpretations_exact_subject_index"
           )

    alter table(:content_assessment_interpretation_publications) do
      modify :interpretation_id,
             references(:content_assessment_interpretations,
               column: :id,
               with: [digest: :digest, author_id: :author_id],
               name: "content_assessment_interpretation_publications_interpretation_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :restrict
             )
    end

    create constraint(
             :content_assessment_interpretation_publications,
             :assessment_interpretation_publication_scope,
             check: """
               actor_id <> author_id AND grant_version > 0 AND stage IN ('published','withdrawn') AND jsonb_typeof(reviews) = 'object'
             """
           )

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_publications FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    alter table(:content_assessment_interpretation_reviews) do
      modify :interpretation_id,
             references(:content_assessment_interpretations,
               column: :id,
               with: [digest: :digest, author_id: :author_id],
               name: "content_assessment_interpretation_reviews_interpretation_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :restrict
             )
    end

    create constraint(
             :content_assessment_interpretation_reviews,
             :assessment_interpretation_review_scope,
             check: """
               actor_id <> author_id AND grant_version > 0 AND scope IN ('methodology','content','en','af','editorial')
             """
           )

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_reviews FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    create unique_index(:content_assessment_interpretations, [:candidate_id],
             name: "content_assessment_interpretations_initial_candidate_index"
           )

    alter table(:content_assessment_interpretations) do
      modify :candidate_id,
             references(:temperament_candidates,
               column: :id,
               with: [author_id: :author_id, candidate_digest: :digest],
               name: "content_assessment_interpretations_candidate_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :restrict
             )
    end

    create constraint(:content_assessment_interpretations, :assessment_interpretation_shape,
             check: """
               (version = 1 AND candidate_version > 0 AND method_version > 0 AND grant_version > 0
               AND digest ~ '^[a-f0-9]{64}$' AND method_digest ~ '^[a-f0-9]{64}$'
               AND authority_receipt_digest ~ '^[a-f0-9]{64}$' AND jsonb_typeof(authority_bindings) = 'object'
               AND package->>'source' = 'neutral-interpretation-test-v1'
               AND package->'version' = to_jsonb(version)
               AND jsonb_typeof(package->'en') = 'object' AND jsonb_typeof(package->'af') = 'object') IS TRUE

             """
           )

    execute("""
    CREATE FUNCTION temperament_report_exact_provenance() RETURNS trigger
    LANGUAGE plpgsql SET search_path = pg_catalog AS $$
    DECLARE
      source public.content_assessment_interpretations%ROWTYPE;
      result public.temperament_assessment_results%ROWTYPE;
      section_key text;
      section jsonb;
      locale_source jsonb;
      rank_groups jsonb;
      primary_section jsonb;
      secondary_section jsonb;
    BEGIN
      SELECT * INTO source FROM public.content_assessment_interpretations WHERE id=NEW.interpretation_id;
      SELECT * INTO result FROM public.temperament_assessment_results WHERE id=NEW.result_id;
      IF source.id IS NULL OR result.id IS NULL OR
         ROW(source.candidate_id,source.candidate_version,source.candidate_digest,source.method_id,source.method_version,source.method_digest)
         IS DISTINCT FROM ROW(result.candidate_id,result.candidate_version,result.candidate_digest,result.method_id,result.method_version,result.method_digest)
         OR NEW.locale IS DISTINCT FROM result.locale OR NEW.source_digest IS DISTINCT FROM result.source_digest
         OR NEW.interpretation_digest IS DISTINCT FROM source.digest
         OR NOT EXISTS (
           SELECT 1 FROM public.content_assessment_interpretation_publications p
           WHERE p.interpretation_id=source.id AND p.stage='published' AND p.digest=source.digest
             AND p.actor_id::text=source.authority_bindings->'publish'->>'actor_id'
             AND p.grant_id::text=source.authority_bindings->'publish'->>'grant_id'
             AND p.grant_version=(source.authority_bindings->'publish'->>'grant_version')::bigint
             AND (SELECT count(*) FROM jsonb_object_keys(p.reviews))=5
             AND 5=(SELECT count(*) FROM public.content_assessment_interpretation_reviews v
                   JOIN public.content_assessment_interpretation_approvals a ON a.review_id=v.id
                   JOIN public.audit_candidate_events reviewed ON reviewed.review_id=v.id AND reviewed.stage='reviewed'
                     AND reviewed.actor_id=v.actor_id AND reviewed.grant_id=v.grant_id
                   JOIN public.audit_candidate_events approved ON approved.review_id=v.id AND approved.stage='approved'
                     AND approved.actor_id=v.actor_id AND approved.grant_id=v.grant_id
                   WHERE v.interpretation_id=source.id AND v.digest=source.digest AND v.author_id=source.author_id
                     AND v.actor_id<>p.actor_id AND p.reviews->>v.scope=v.id::text
                     AND v.actor_id::text=source.authority_bindings->v.scope->>'actor_id'
                     AND v.grant_id::text=source.authority_bindings->v.scope->>'grant_id'
                     AND v.grant_version=(source.authority_bindings->v.scope->>'grant_version')::bigint
                     AND NOT EXISTS (SELECT 1 FROM public.temperament_candidate_reviews WHERE id=v.id)
                     AND NOT EXISTS (SELECT 1 FROM public.content_candidate_reviews WHERE id=v.id))
         )
         OR EXISTS (SELECT 1 FROM public.content_assessment_interpretation_publications
                          WHERE interpretation_id=source.id AND stage='withdrawn') THEN
        RAISE EXCEPTION 'report requires exact current result and interpretation' USING ERRCODE='23514';
      END IF;
      locale_source := source.package->NEW.locale;
      IF NEW.language_version IS DISTINCT FROM locale_source->>'language_version'
         OR NEW.language_digest IS DISTINCT FROM locale_source->>'digest'
         OR NEW.sections->'exact_score_breakdown' IS DISTINCT FROM result.projection
         OR (SELECT count(*) FROM jsonb_object_keys(NEW.sections)) <> 12 THEN
        RAISE EXCEPTION 'report language, score or mandatory section mismatch' USING ERRCODE='23514';
      END IF;
      FOR section_key, section IN SELECT key,value FROM jsonb_each(locale_source->'sections') LOOP
        IF NEW.sections->section_key IS DISTINCT FROM
          jsonb_build_object('text',section->>'text','reference',
            jsonb_build_object('id',source.id::text||'/'||NEW.locale||'/'||section_key,
              'digest',section->>'digest','locale',NEW.locale,'language_version',NEW.language_version,
              'interpretation_content_version',source.id::text||'/1')) THEN
          RAISE EXCEPTION 'report section does not match approved locale source' USING ERRCODE='23514';
        END IF;
      END LOOP;
      rank_groups := result.projection->'rank_groups';
      primary_section := CASE WHEN jsonb_array_length(rank_groups->0)=1
        THEN jsonb_build_object('state','resolved','axis',rank_groups->0->>0)
        ELSE jsonb_build_object('state','unresolved') END;
      secondary_section := CASE WHEN jsonb_array_length(rank_groups->0)=1 AND jsonb_array_length(rank_groups->1)=1
        THEN jsonb_build_object('state','resolved','axis',rank_groups->1->>0)
        ELSE jsonb_build_object('state','unresolved') END;
      IF NEW.sections->'primary_temperament' IS DISTINCT FROM primary_section
         OR NEW.sections->'secondary_temperament' IS DISTINCT FROM secondary_section THEN
        RAISE EXCEPTION 'report rank tie state must preserve exact result' USING ERRCODE='23514';
      END IF;
      RETURN NEW;
    END;
    $$;
    """)

    execute("""
    CREATE TRIGGER exact_report_provenance BEFORE INSERT ON temperament_assessment_reports FOR EACH ROW EXECUTE FUNCTION temperament_report_exact_provenance();
    """)

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_reports FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)

    execute("""
    CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretations FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();
    """)
  end

  def down do
    execute(
      "LOCK TABLE temperament_assessment_results, content_assessment_interpretations, content_assessment_interpretation_reviews, content_assessment_interpretation_approvals, content_assessment_interpretation_publications, temperament_assessment_reports IN ACCESS EXCLUSIVE MODE"
    )

    execute """
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM content_assessment_interpretations)
        OR EXISTS (SELECT 1 FROM content_assessment_interpretation_reviews)
        OR EXISTS (SELECT 1 FROM content_assessment_interpretation_approvals)
        OR EXISTS (SELECT 1 FROM content_assessment_interpretation_publications)
        OR EXISTS (SELECT 1 FROM temperament_assessment_reports)
      THEN RAISE EXCEPTION 'retained assessment interpretation evidence requires forward recovery';
      END IF;
    END $$;
    """

    execute("""
    DROP TRIGGER immutable_candidate ON content_assessment_interpretations;
    """)

    execute("""
    DROP TRIGGER immutable_candidate ON temperament_assessment_reports;
    """)

    execute("""
    DROP TRIGGER exact_report_provenance ON temperament_assessment_reports;
    """)

    execute("""
    DROP FUNCTION temperament_report_exact_provenance();
    """)

    drop_if_exists constraint(
                     :content_assessment_interpretations,
                     :assessment_interpretation_shape
                   )

    drop constraint(
           :content_assessment_interpretations,
           "content_assessment_interpretations_candidate_id_fkey"
         )

    alter table(:content_assessment_interpretations) do
      modify :candidate_id, :uuid
    end

    drop_if_exists unique_index(:content_assessment_interpretations, [:candidate_id],
                     name: "content_assessment_interpretations_initial_candidate_index"
                   )

    execute("""
    DROP TRIGGER immutable_candidate ON content_assessment_interpretation_reviews;
    """)

    drop_if_exists constraint(
                     :content_assessment_interpretation_reviews,
                     :assessment_interpretation_review_scope
                   )

    drop constraint(
           :content_assessment_interpretation_reviews,
           "content_assessment_interpretation_reviews_interpretation_id_fkey"
         )

    alter table(:content_assessment_interpretation_reviews) do
      modify :interpretation_id, :uuid
    end

    execute("""
    DROP TRIGGER immutable_candidate ON content_assessment_interpretation_publications;
    """)

    drop_if_exists constraint(
                     :content_assessment_interpretation_publications,
                     :assessment_interpretation_publication_scope
                   )

    drop constraint(
           :content_assessment_interpretation_publications,
           "content_assessment_interpretation_publications_interpretation_id_fkey"
         )

    alter table(:content_assessment_interpretation_publications) do
      modify :interpretation_id, :uuid
    end

    drop_if_exists unique_index(:content_assessment_interpretations, [:id, :digest, :author_id],
                     name: "content_assessment_interpretations_exact_subject_index"
                   )

    alter table(:content_assessment_interpretations) do
      remove :candidate_id
      remove :created_at
      remove :authority_bindings
      remove :authority_receipt_digest
      remove :package
      remove :digest
      remove :version
      remove :method_digest
      remove :method_version
      remove :method_id
      remove :candidate_digest
      remove :candidate_version
      remove :grant_version
      remove :grant_id
      remove :author_id
    end

    drop_if_exists constraint(:temperament_assessment_reports, :assessment_report_complete_shape)

    drop constraint(
           :temperament_assessment_reports,
           "temperament_assessment_reports_interpretation_id_fkey"
         )

    drop constraint(
           :temperament_assessment_reports,
           "temperament_assessment_reports_result_id_fkey"
         )

    alter table(:temperament_assessment_reports) do
      modify :interpretation_id, :uuid
    end

    drop table(:content_assessment_interpretations)

    drop_if_exists unique_index(
                     :content_assessment_interpretation_reviews,
                     [:interpretation_id, :scope],
                     name: "content_assessment_interpretation_reviews_exact_scope_index"
                   )

    alter table(:content_assessment_interpretation_reviews) do
      remove :interpretation_id
      remove :created_at
      remove :scope
      remove :digest
      remove :grant_version
      remove :grant_id
      remove :author_id
      remove :actor_id
    end

    execute("""
    DROP TRIGGER immutable_candidate ON content_assessment_interpretation_approvals;
    """)

    drop constraint(
           :content_assessment_interpretation_approvals,
           "content_assessment_interpretation_approvals_review_id_fkey"
         )

    alter table(:content_assessment_interpretation_approvals) do
      modify :review_id, :uuid
    end

    drop table(:content_assessment_interpretation_reviews)

    drop_if_exists unique_index(:content_assessment_interpretation_approvals, [:review_id],
                     name: "content_assessment_interpretation_approvals_decision_index"
                   )

    drop table(:content_assessment_interpretation_approvals)

    drop_if_exists unique_index(
                     :content_assessment_interpretation_publications,
                     [:interpretation_id, :stage],
                     name: "content_assessment_interpretation_publications_transition_index"
                   )

    drop table(:content_assessment_interpretation_publications)

    alter table(:temperament_assessment_reports) do
      remove :interpretation_id
    end

    drop_if_exists unique_index(:temperament_assessment_reports, [:result_id],
                     name: "temperament_assessment_reports_result_index"
                   )

    drop table(:temperament_assessment_reports)
  end
end
