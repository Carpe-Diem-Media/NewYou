defmodule NewYou.Temperament.ProfileSelection do
  @moduledoc "Immutable explicit profile selection ledger; one tagged source and one recipient-owned choice."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_profile_selections"
    repo NewYou.Repo

    references do
      reference :declaration, match_with: [recipient_id: :recipient_id], on_delete: :delete
      reference :availability, match_with: [recipient_id: :recipient_id], on_delete: :delete
    end

    check_constraints do
      check_constraint [:choice_kind, :declaration_id, :availability_id],
                       "profile_selection_source",
                       check:
                         "(choice_kind IN ('legacy', 'keep') AND declaration_id IS NOT NULL AND availability_id IS NULL) OR (choice_kind = 'digital' AND declaration_id IS NULL AND availability_id IS NOT NULL)"
    end

    custom_statements do
      statement :profile_selection_immutable do
        up "CREATE TRIGGER immutable_candidate BEFORE UPDATE ON temperament_profile_selections FOR EACH ROW EXECUTE FUNCTION public.well328_immutable_candidate();"
        down "DROP TRIGGER immutable_candidate ON temperament_profile_selections;"
      end
    end

    custom_indexes do
      index [:recipient_id, :id]
      index [:availability_id, :recipient_id]
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :select_profile do
      public? false
      accept [:recipient_id, :operation_id, :declaration_id]
    end

    if Mix.env() == :test do
      create :confirm_profile do
        public? false
        accept [:recipient_id, :operation_id, :choice_kind, :declaration_id, :availability_id]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    integer_primary_key :id
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :operation_id, :uuid, allow_nil?: false

    attribute :choice_kind, :atom,
      allow_nil?: false,
      default: :legacy,
      constraints: [one_of: [:legacy, :keep, :digital]]

    create_timestamp :selected_at
  end

  relationships do
    belongs_to :declaration, NewYou.Temperament.Declaration do
      allow_nil? true
      attribute_writable? true
    end

    belongs_to :availability, NewYou.Temperament.AssessmentAvailability do
      allow_nil? true
      attribute_writable? true
    end
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
    identity :owned_selection, [:id, :recipient_id]
  end
end
