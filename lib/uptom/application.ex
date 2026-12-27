defmodule Uptom.Application do
  @moduledoc """
  OTP supervision tree for Uptom.
  """

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        Uptom.Telemetry,
        Uptom.Repo,
        {Phoenix.PubSub, name: Uptom.PubSub},
        {Finch,
         name: Uptom.Finch,
         pools: %{
           default: [
             size: 32,
             count: max(System.schedulers_online(), 4),
             conn_max_idle_time: 30_000
           ]
         }},
        Uptom.RateLimiter,
        {Oban, Application.fetch_env!(:uptom, Oban)},
        {Registry, keys: :unique, name: Uptom.SiteRegistry},
        {Task.Supervisor, name: Uptom.CheckTaskSupervisor},
        Uptom.Monitoring.CheckSupervisor
      ] ++ boot_loader_child() ++ [UptomWeb.Endpoint]

    opts = [strategy: :one_for_one, name: Uptom.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    UptomWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp boot_loader_child do
    if Application.get_env(:uptom, :start_monitoring, true) do
      [Uptom.Monitoring.BootLoader]
    else
      []
    end
  end
end
