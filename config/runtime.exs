import Config

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  pool_size =
    case Integer.parse(System.get_env("POOL_SIZE") || "10") do
      {n, ""} when n > 0 -> n
      other -> raise "invalid POOL_SIZE: #{inspect(other)}"
    end

  config :uptom, Uptom.Repo,
    url: database_url,
    pool_size: pool_size,
    socket_options: if(System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: [])

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      Generate one with: mix phx.gen.secret
      """

  if byte_size(secret_key_base) < 64 do
    raise "SECRET_KEY_BASE must be at least 64 bytes"
  end

  host = System.get_env("PHX_HOST") || raise "environment variable PHX_HOST is missing"

  port =
    case Integer.parse(System.get_env("PORT") || "4000") do
      {n, ""} when n in 1..65_535 -> n
      other -> raise "invalid PORT: #{inspect(other)}"
    end

  config :uptom, UptomWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port,
      http_options: [compress: false],
      http_2_options: [max_concurrent_streams: 100],
      thousand_island_options: [transport_options: [backlog: 16_384]]
    ],
    secret_key_base: secret_key_base,
    server: true

  config :uptom,
    build_commit: System.get_env("BUILD_COMMIT", "unknown"),
    built_at: System.get_env("BUILT_AT", "unknown")
end
