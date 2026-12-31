defmodule NewYou.Identity.StudioDecision do
  @moduledoc false
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Identity,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "identity_studio_decisions"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :approve do
        public? false
        accept [:approver_id, :authority_id, :subject_id, :programme_id, :expires_at]
      end

      update :withdraw do
        public? false
        accept []
        change set_attribute(:withdrawn_at, &DateTime.utc_now/0)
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
    create_timestamp :approved_at
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false
    attribute :withdrawn_at, :utc_datetime_usec

    attribute :purpose, :string,
      allow_nil?: false,
      default: "test:programme_author:read,rename:security_review"
  end

  relationships do
    belongs_to :subject, NewYou.Identity.Account, allow_nil?: false, attribute_writable?: true
    belongs_to :approver, NewYou.Identity.Account, allow_nil?: false, attribute_writable?: true

    belongs_to :authority, NewYou.Identity.IdentityGrant,
      allow_nil?: false,
      attribute_writable?: true

    belongs_to :programme, NewYou.Programmes.Programme,
      allow_nil?: false,
      attribute_writable?: true
  end
end
