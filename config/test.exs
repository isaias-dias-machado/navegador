import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :navegador, Navegador.Repo,
  database:
    Path.expand("../data/navegador_test#{System.get_env("MIX_TEST_PARTITION")}.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :navegador, NavegadorWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "D9KNCUCq5C54U2FqSrFYVheNCal8L21rHdn04HSJyrrO+vjHzZxMfYfGJNcwTH9+",
  server: false

# In test we don't send emails
config :navegador, Navegador.Mailer, adapter: Swoosh.Adapters.Test

config :navegador, Navegador.MBWay,
  mbway_key: "test-mbway-key",
  anti_phishing_key: "test-anti-phishing-key",
  backoffice_key: "test-backoffice-key",
  request_options: [plug: {Req.Test, Navegador.MBWay}]

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
