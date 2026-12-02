defmodule NewYou.Privacy.FixtureCommercialPurpose do
  @moduledoc false

  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Privacy,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "privacy_fixture_commercial_purposes"
    repo NewYou.Repo

    references do
      reference :subject, on_delete: :delete
    end
  end

  actions do
    if Mix.env() == :test do
      read :read do
        primary? true
        public? false
      end

      create :allow do
        public? false
        accept [:subject_id, :case_id]
      end

      update :withdraw do
        public? false
        accept []
        change set_attribute(:withdrawn?, true)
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
    update_timestamp :updated_at
    attribute :case_id, :uuid, allow_nil?: false
    attribute :withdrawn?, :boolean, allow_nil?: false, default: false
  end

  relationships do
    belongs_to :subject, NewYou.Identity.Account do
      allow_nil? false
      attribute_writable? true
      public? false
    end
  end

  identities do
    identity :case_purpose, [:subject_id, :case_id]
  end
end
