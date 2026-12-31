import Config

if System.get_env("NEWYOU_EXECUTION_LANE") &&
     (config_env() != :test || System.get_env("PHX_SERVER") ||
        System.get_env("NEW_YOU_PORT") || System.get_env("NEWYOU_DOT_DB_RECORD") ||
        System.get_env("NEWYOU_DOT_DB_RECORD_SHA256") ||
        Enum.any?(System.get_env(), fn {name, _} ->
          String.starts_with?(name, [
            "NEWYOU_CAMPAIGN_",
            "DEVCORE_CAMPAIGN_",
            "NEWYOU_PAYSTACK_",
            "PAYSTACK_"
          ])
        end)) do
  raise ArgumentError, "Dual verification cannot use DEV, production, campaign or persistent endpoints"
end

campaign = NewYou.CampaignBinding.load!(config_env())

# Enable only in DEV for the approved synthetic error verification.
config :sentry,
  dsn: if(config_env() == :dev and is_nil(campaign), do: System.get_env("NEWYOU_SENTRY_DSN")),
  environment_name: "development",
  in_app_module_allow_list: [NewYouWeb],
  release: nil,
  send_client_reports: false,
  before_send: {NewYouWeb.SentryEvent, :sanitize}

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/new_you start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if config_env() != :test and System.get_env("PHX_SERVER") do
  config :new_you, NewYouWeb.Endpoint, server: true
end

if config_env() in [:dev, :test] do
  repo_config =
    if campaign do
      NewYou.CampaignBinding.arm_expiry!(campaign)
      NewYou.CampaignBinding.probe!(campaign)
      config :new_you, :campaign_binding, campaign
      config :new_you, :identity_registration_expiry_enabled, false
      NewYou.CampaignBinding.repo_options(campaign)
    else
      NewYou.LocalConfig.repo(config_env())
    end

  if config_env() == :test, do: NewYou.LocalConfig.verify_disposable_test!(repo_config)
  config :new_you, NewYou.Repo, repo_config
end

if config_env() == :dev and is_nil(campaign) do
  worktree? = File.regular?(Path.expand("../.git", __DIR__))
  port = NewYou.LocalConfig.port(worktree?, System.get_env("NEW_YOU_PORT"))

  config :new_you, NewYouWeb.Endpoint,
    http: [ip: {127, 0, 0, 1}, port: port],
    url: [host: "127.0.0.1", port: port]

  # Reload browser tabs when matching files change.
  config :new_you, NewYouWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/new_you_web/router\.ex$"E,
        ~r"lib/new_you_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if campaign do
  # Set only for the separately approved campaign receiver operation.
  config :new_you,
         NewYouWeb.Endpoint,
         NewYou.CampaignBinding.receiver_options(
           System.get_env("NEWYOU_CAMPAIGN_SIGNED_RECEIVER") == "true"
         )
end

if config_env() == :prod do
  platform_name = System.get_env("PLATFORM_NAME")

  if is_nil(platform_name) or String.trim(platform_name) == "" or
       String.trim(platform_name) in ["Development Platform", "Test Platform"] do
    raise "environment variable PLATFORM_NAME must contain the approved public platform name"
  end

  config :new_you, :platform_name, platform_name

  config :new_you, NewYouWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4220"))]

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :new_you, NewYou.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :new_you, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :new_you, NewYouWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  config :ash,
    keyset_signing_secret:
      :crypto.mac(
        :hmac,
        :sha256,
        System.get_env("SECRET_KEY_BASE") ||
          raise("environment variable SECRET_KEY_BASE is missing"),
        "ash keyset signing"
      )

  config :new_you,
    identity_token_signing_secret: System.get_env("NEWYOU_IDENTITY_TOKEN_SIGNING_SECRET")

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :new_you, NewYouWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :new_you, NewYouWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end

# Envelope keys are injected by the environment and are never written to the database.
case NewYou.Communications.Keyring.from_environment(
       System.get_env("COMMUNICATIONS_ENVELOPE_ACTIVE_KEY_VERSION"),
       System.get_env("COMMUNICATIONS_ENVELOPE_KEYS_JSON")
     ) do
  {:ok, keyring} -> config :new_you, :communications_keyring, keyring
  :error -> :ok
end

case NewYou.Communications.Keyring.from_environment(
       System.get_env("NEWYOU_IDENTITY_MFA_ACTIVE_KEY_VERSION"),
       System.get_env("NEWYOU_IDENTITY_MFA_KEYS_JSON")
     ) do
  {:ok, %{active: active, keys: keys}} ->
    config :new_you, :identity_mfa_keyring, %{active_version: active, keys: keys}

  :error ->
    :ok
end
