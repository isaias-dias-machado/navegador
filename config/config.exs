# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :navegador,
  ecto_repos: [Navegador.Repo],
  generators: [timestamp_type: :utc_datetime],
  campaign_target_cents: 2_500_000

config :navegador, Navegador.RateLimiter,
  limit: 5,
  window_ms: :timer.minutes(10)

config :navegador, Navegador.Reconciliation,
  enabled: false,
  interval: :timer.hours(6)

# Configures the endpoint
config :navegador, NavegadorWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: NavegadorWeb.ErrorHTML, json: NavegadorWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Navegador.PubSub,
  live_view: [signing_salt: "VQMVFZrk"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :navegador, Navegador.Mailer, adapter: Swoosh.Adapters.Local

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason
config :phoenix, :filter_parameters, ["key", "mobileNumber"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
