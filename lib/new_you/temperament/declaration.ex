defmodule NewYou.Temperament.Declaration do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Temperament,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "temperament_declarations"
    repo NewYou.Repo

    check_constraints do
      check_constraint [:origin, :primary, :secondary], "temperament_declaration_shape",
        check: """
        origin IN ('self_reported', 'book_derived') AND
        "primary" IN ('red', 'yellow', 'green', 'blue') AND
        (secondary IS NULL OR (secondary IN ('red', 'yellow', 'green', 'blue') AND secondary <> "primary"))
        """
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :declare do
      public? false
      accept [:recipient_id, :purchase_id, :operation_id, :origin, :primary, :secondary]
    end

    destroy :erase do
      public? false
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :recipient_id, :uuid, allow_nil?: false
    attribute :purchase_id, :uuid, allow_nil?: false
    attribute :operation_id, :uuid, allow_nil?: false

    attribute :origin, :atom,
      allow_nil?: false,
      sensitive?: true,
      constraints: [one_of: [:self_reported, :book_derived]]

    attribute :primary, :atom,
      allow_nil?: false,
      sensitive?: true,
      constraints: [one_of: [:red, :yellow, :green, :blue]]

    attribute :secondary, :atom,
      sensitive?: true,
      constraints: [one_of: [:red, :yellow, :green, :blue]]

    create_timestamp :declared_at
  end

  identities do
    identity :operation, [:recipient_id, :operation_id]
    identity :owned_declaration, [:id, :recipient_id]
  end
end
