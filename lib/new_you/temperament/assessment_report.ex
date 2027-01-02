defmodule NewYou.Temperament.AssessmentReport do
  @moduledoc "Exact immutable complete TEST report candidate, never participant delivery."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_assessment_reports"
    repo NewYou.Repo

    references do
      reference :result, on_delete: :delete
      reference :interpretation, on_delete: :restrict
    end

    check_constraints do
      check_constraint [:sections, :locale, :interpretation_digest],
                       "assessment_report_complete_shape",
                       check: """
                       (locale IN ('en','af') AND interpretation_digest ~ '^[a-f0-9]{64}$'
                         AND language_digest ~ '^[a-f0-9]{64}$' AND source_digest ~ '^[a-f0-9]{64}$'
                         AND jsonb_typeof(sections) = 'object' AND sections ?& ARRAY[
                         'primary_temperament','secondary_temperament','exact_score_breakdown','strengths','vulnerabilities',
                         'stress_response','eating_and_health_patterns','communication_style','practical_health_strategies',
                         'faith_reflection','next_recommended_product','limitations_and_disclaimer']) IS TRUE
                       """
    end

    custom_statements do
      statement :exact_report_provenance_function do
        after_tables [
          "temperament_assessment_results",
          "content_assessment_interpretations",
          "content_assessment_interpretation_publications",
          "content_assessment_interpretation_reviews",
          "content_assessment_interpretation_approvals"
        ]

        up """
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
        """

        down "DROP FUNCTION temperament_report_exact_provenance();"
      end

      statement :exact_report_provenance_trigger do
        after_tables [
          "temperament_assessment_results",
          "content_assessment_interpretations",
          "content_assessment_interpretation_publications",
          "content_assessment_interpretation_reviews",
          "content_assessment_interpretation_approvals"
        ]

        up "CREATE TRIGGER exact_report_provenance BEFORE INSERT ON temperament_assessment_reports FOR EACH ROW EXECUTE FUNCTION temperament_report_exact_provenance();"

        down "DROP TRIGGER exact_report_provenance ON temperament_assessment_reports;"
      end

      statement :immutable_evidence do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_assessment_reports FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON temperament_assessment_reports;"
      end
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
          :result_id,
          :interpretation_id,
          :interpretation_digest,
          :language_version,
          :language_digest,
          :source_digest,
          :locale,
          :generated_on,
          :sections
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
    attribute :interpretation_digest, :string, allow_nil?: false, sensitive?: true
    attribute :language_version, :string, allow_nil?: false
    attribute :language_digest, :string, allow_nil?: false, sensitive?: true
    attribute :source_digest, :string, allow_nil?: false, sensitive?: true
    attribute :locale, :string, allow_nil?: false
    attribute :generated_on, :date, allow_nil?: false
    attribute :sections, :map, allow_nil?: false, sensitive?: true
  end

  relationships do
    belongs_to :result, NewYou.Temperament.AssessmentResult,
      allow_nil?: false,
      attribute_writable?: true

    belongs_to :interpretation, NewYou.Content.AssessmentInterpretation,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :result, [:result_id]
  end
end
