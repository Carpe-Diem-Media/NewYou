defmodule NewYou.Temperament.ProfileSelection do
  @moduledoc false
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
    end

    custom_indexes do
      index [:recipient_id, :id]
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
    create_timestamp :selected_at
  end

  relationships do
    belongs_to :declaration, NewYou.Temperament.Declaration do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
  end
end
