defmodule NewYou.Content.AssessmentInterpretationApproval do
  @moduledoc "Immutable separate approval of the exact reviewed interpretation."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Content,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "content_assessment_interpretation_approvals"
    repo NewYou.Repo

    references do
      reference :review, on_delete: :restrict
    end

    custom_statements do
      statement :immutable_evidence do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON content_assessment_interpretation_approvals FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON content_assessment_interpretation_approvals;"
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
    belongs_to :review, NewYou.Content.AssessmentInterpretationReview,
      allow_nil?: false,
      attribute_writable?: true
  end

  identities do
    identity :decision, [:review_id]
  end
end
