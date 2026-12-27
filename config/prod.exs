import Config

config :uptom, UptomWeb.Endpoint,
  cache_static_manifest: "priv/static/cache_manifest.json",
  force_ssl: [rewrite_on: [:x_forwarded_proto], hsts: true]

config :swoosh, api_client: Swoosh.ApiClient.Req
config :logger, level: :info
