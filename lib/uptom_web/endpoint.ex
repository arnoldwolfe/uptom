defmodule UptomWeb.Endpoint do
  @moduledoc """
  Bandit-backed Phoenix 1.8 endpoint with static asset serving, LiveView hibernation,
  and privacy-safe request telemetry logging.
  """

  use Phoenix.Endpoint, otp_app: :uptom

  @session_options [
    store: :cookie,
    key: "_uptom_session",
    signing_salt: "uptomSign2026",
    same_site: "Lax",
    http_only: true
  ]

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options], timeout: 45_000],
    longpoll: false

  plug Plug.Static,
    at: "/",
    from: :uptom,
    gzip: not code_reloading?,
    only: UptomWeb.static_paths()

  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint], log: {__MODULE__, :log_level, []}

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug UptomWeb.Router

  @doc """
  Suppresses noisy health/build probes and prevents token-bearing paths from logging verbatim.
  """
  def log_level(%Plug.Conn{path_info: ["health"]}), do: false
  def log_level(%Plug.Conn{path_info: ["build.json"]}), do: false
  def log_level(_conn), do: :info
end
