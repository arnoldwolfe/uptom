defmodule Uptom.Monitoring.BootLoader do
  @moduledoc """
  Asynchronously hydrates `CheckSupervisor` from PostgreSQL in a single batched query
  without blocking the OTP application supervision tree during startup.
  """

  use GenServer, restart: :transient

  alias Uptom.Monitoring
  alias Uptom.Monitoring.CheckSupervisor

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    {:ok, opts, {:continue, :hydrate}}
  end

  @impl true
  def handle_continue(:hydrate, opts) do
    started = System.monotonic_time(:millisecond)
    sites = Monitoring.list_enabled_site_infos()
    Enum.each(sites, &CheckSupervisor.add_or_update_site(&1, opts))
    elapsed_ms = System.monotonic_time(:millisecond) - started

    :telemetry.execute(
      [:uptom, :boot_loader, :hydrated],
      %{count: length(sites), duration_ms: elapsed_ms},
      %{}
    )

    {:stop, :normal, opts}
  end
end
