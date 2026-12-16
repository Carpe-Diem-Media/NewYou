defmodule NewYou.Communications.AssessmentReminder do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Communications,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "communications_assessment_reminders"
    repo NewYou.Repo

    references do
      reference :attempt, on_delete: :delete
    end

    check_constraints do
      check_constraint :outcome, "assessment_reminder_outcome",
        check: "outcome IN ('posted', 'suppressed')"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :resolve do
        public? false
        accept [:attempt_id, :outcome]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :outcome, :atom, allow_nil?: false, constraints: [one_of: [:posted, :suppressed]]
  end

  relationships do
    belongs_to :attempt, NewYou.Temperament.Attempt do
      primary_key? true
      allow_nil? false
      attribute_writable? true
    end
  end
end
