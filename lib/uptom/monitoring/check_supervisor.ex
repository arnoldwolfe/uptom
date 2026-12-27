defmodule Uptom.Monitoring.CheckSupervisor do
  @moduledoc """
  DynamicSupervisor owning one `SiteManager` process per enabled monitored site.
  """

  use DynamicSupervisor

  alias Uptom.Monitoring.{SiteInfo, SiteManager}

  def start_link(opts \\ []) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> DynamicSupervisor.start_link(__MODULE__, opts)
      name -> DynamicSupervisor.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(_opts) do
    # Size restart intensity for per-site isolation so one crash-looping monitor
    # cannot exhaust the default 3-in-5s budget and tear down healthy siblings.
    DynamicSupervisor.init(strategy: :one_for_one, max_restarts: 50, max_seconds: 10)
  end

  @doc """
  Starts a `SiteManager` for `site_info` or updates the running process via Registry lookup.
  """
  def add_or_update_site(%SiteInfo{} = site_info, opts \\ []) do
    supervisor = Keyword.get(opts, :supervisor, __MODULE__)
    registry = Keyword.get(opts, :registry, Uptom.SiteRegistry)

    case Registry.lookup(registry, site_info.id) do
      [{pid, _}] ->
        SiteManager.update_site(pid, site_info)
        :ok

      [] ->
        spec = {SiteManager, {site_info, opts}}

        case DynamicSupervisor.start_child(supervisor, child_spec_for(spec)) do
          {:ok, _pid} ->
            :ok

          {:error, {:already_started, pid}} ->
            SiteManager.update_site(pid, site_info)
            :ok

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  @doc """
  Terminates the `SiteManager` for `site_id` if running.
  """
  def remove_site(site_id, opts \\ []) when is_binary(site_id) do
    supervisor = Keyword.get(opts, :supervisor, __MODULE__)
    registry = Keyword.get(opts, :registry, Uptom.SiteRegistry)

    case Registry.lookup(registry, site_id) do
      [{pid, _}] ->
        DynamicSupervisor.terminate_child(supervisor, pid)

      [] ->
        :ok
    end
  end

  def count_active(supervisor \\ __MODULE__) do
    %{active: active} = DynamicSupervisor.count_children(supervisor)
    active
  end

  defp child_spec_for({SiteManager, {site_info, opts}}) do
    %{
      id: {:site_manager, site_info.id},
      start: {SiteManager, :start_link, [site_info, opts]},
      restart: :transient
    }
  end
end
