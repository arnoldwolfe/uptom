import Config

config :uptom, Uptom.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "127.0.0.1",
  database: "uptom_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :uptom, UptomWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test-only-secret-key-base-uptom-000000000000000000000000000000000000000",
  server: false

config :uptom,
  start_monitoring: false,
  url_fence_allow_private: false

config :uptom, Oban, testing: :manual, plugins: false, queues: false
config :uptom, Uptom.Mailer, adapter: Swoosh.Adapters.Test
config :swoosh, :api_client, false

# Cheap Argon2id costs for fast test runs
config :argon2_elixir,
  argon2_type: 2,
  t_cost: 1,
  m_cost: 8,
  parallelism: 1

config :logger, level: :warning
config :phoenix, :plug_init_mode, :runtime
