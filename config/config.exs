import Config

config :uptom,
  ecto_repos: [Uptom.Repo],
  generators: [timestamp_type: :utc_datetime_usec, binary_id: true],
  brand_name: "Uptom",
  from_email: "alerts@uptom.local",
  start_monitoring: true,
  ping_retention_days: 30,
  netcheck_url: "https://1.1.1.1",
  ping_timeout_ms: 5_000,
  ping_max_response_bytes: 65_536

config :uptom, UptomWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: UptomWeb.ErrorHTML, json: UptomWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Uptom.PubSub,
  live_view: [signing_salt: "uptomLV2026salt"]

config :uptom, Uptom.Mailer, adapter: Swoosh.Adapters.Local

config :uptom, Oban,
  engine: Oban.Engines.Basic,
  repo: Uptom.Repo,
  queues: [alerts: 10, maintenance: 2],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(30)},
    {Oban.Plugins.Cron,
     crontab: [
       {"0 3 * * *", Uptom.Workers.PingPrunerWorker}
     ]}
  ]

# Argon2id pinned costs (overridden to fast parameters in config/test.exs)
config :argon2_elixir,
  argon2_type: 2,
  t_cost: 3,
  m_cost: 16,
  parallelism: 2

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

config :phoenix, :json_library, JSON
config :phoenix, :filter_parameters, ["password", "token", "secret", "authorization", "cookie"]

import_config "#{config_env()}.exs"
