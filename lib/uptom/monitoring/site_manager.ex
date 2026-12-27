defmodule Uptom.Monitoring.SiteManager do
  @moduledoc """
  Per-site OTP actor that schedules periodic checks using monotonic timers.

  Keeps all blocking network, database, and email I/O off the GenServer mailbox by
  dispatching checks and alert enqueues under `Uptom.CheckTaskSupervisor`.
  Hydrates initial status from persisted `site.up` and hibernates when idle.
  """

  use GenServer, restart: :transient

  alias Uptom.Monitoring.{Checker, SiteInfo}
  alias Uptom.Workers.AlertWorker

  @hibernate_after_ms :timer.seconds(30)

  @enforce_keys [:site_id, :site, :status, :timer_ref, :in_flight_ref, :next_due_mono_ms]
  defstruct [
    :site_id,
    :site,
    :status,
    :timer_ref,
    :in_flight_ref,
    :next_due_mono_ms,
    check_fun: &Checker.check/2,
    alert_fun: &AlertWorker.enqueue/2,
    task_supervisor: Uptom.CheckTaskSupervisor,
    check_opts: []
  ]

  def start_link(%SiteInfo{} = site_info, opts \\ []) do
    registry = Keyword.get(opts, :registry, Uptom.SiteRegistry)
    name = Keyword.get(opts, :name, via_tuple(registry, site_info.id))
    init_args = Keyword.merge(opts, site: site_info)
    GenServer.start_link(__MODULE__, init_args, name: name, hibernate_after: @hibernate_after_ms)
  end

  def via_tuple(registry \\ Uptom.SiteRegistry, site_id) do
    {:via, Registry, {registry, site_id}}
  end

  def update_site(pid, %SiteInfo{} = site_info) when is_pid(pid) do
    GenServer.cast(pid, {:update_site, site_info})
  end

  @doc """
  Pure state transition reducer deciding the next status and whether an alert is required.
  """
  def transition(current_status, {:up, _details}) do
    {:up, current_status == :down}
  end

  def transition(current_status, {:down, _details}) do
    {:down, current_status == :up}
  end

  def transition(current_status, _other) do
    {current_status, false}
  end

  @impl true
  def init(opts) do
    site = Keyword.fetch!(opts, :site)
    initial_status = status_from_bool(site.up)

    state =
      %__MODULE__{
        site_id: site.id,
        site: site,
        status: initial_status,
        timer_ref: nil,
        in_flight_ref: nil,
        next_due_mono_ms: initial_due_mono_ms(site),
        check_fun: Keyword.get(opts, :check_fun, &Checker.check/2),
        alert_fun: Keyword.get(opts, :alert_fun, &AlertWorker.enqueue/2),
        task_supervisor: Keyword.get(opts, :task_supervisor, Uptom.CheckTaskSupervisor),
        check_opts: Keyword.get(opts, :check_opts, [])
      }
      |> schedule_timer()

    {:ok, state}
  end

  @impl true
  def format_status(status) do
    Map.update(status, :state, nil, &redact_state/1)
  end

  @impl true
  def handle_info(:work, %__MODULE__{in_flight_ref: ref} = state) when not is_nil(ref) do
    # Previous check is still running; reschedule next tick without overlapping checks.
    next_state =
      state
      |> advance_due_mono()
      |> schedule_timer()

    {:noreply, next_state}
  end

  def handle_info(:work, %__MODULE__{} = state) do
    check_fun = state.check_fun
    site = state.site
    check_opts = state.check_opts

    task =
      Task.Supervisor.async_nolink(state.task_supervisor, fn ->
        check_fun.(site, check_opts)
      end)

    next_state =
      %{state | in_flight_ref: task.ref}
      |> advance_due_mono()
      |> schedule_timer()

    {:noreply, next_state}
  end

  def handle_info({ref, result}, %__MODULE__{in_flight_ref: ref} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, apply_result(%{state | in_flight_ref: nil}, result)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %__MODULE__{in_flight_ref: ref} = state) do
    {:noreply, %{state | in_flight_ref: nil}}
  end

  def handle_info({ref, _ignored}, %__MODULE__{} = state) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, %__MODULE__{} = state) do
    {:noreply, state}
  end

  @impl true
  def handle_cast(
        {:update_site, %SiteInfo{id: site_id} = site},
        %__MODULE__{site_id: site_id} = state
      ) do
    next_state =
      %{state | site: site, next_due_mono_ms: initial_due_mono_ms(site)}
      |> schedule_timer()

    {:noreply, next_state}
  end

  def handle_cast({:update_site, _other}, state) do
    {:noreply, state}
  end

  defp apply_result(state, result) do
    {next_status, should_alert?} = transition(state.status, result)

    if should_alert? do
      dispatch_alert_async(state, result)
    end

    %{state | status: next_status}
  end

  defp dispatch_alert_async(state, result) do
    alert_fun = state.alert_fun
    site = state.site

    _ =
      Task.Supervisor.start_child(state.task_supervisor, fn ->
        alert_fun.(site, result)
      end)

    :ok
  end

  defp initial_due_mono_ms(%SiteInfo{last_checked_at: nil, frequency: _freq}) do
    System.monotonic_time(:millisecond)
  end

  defp initial_due_mono_ms(%SiteInfo{last_checked_at: %DateTime{} = last_at, frequency: freq}) do
    elapsed_ms = DateTime.diff(DateTime.utc_now(), last_at, :millisecond)
    remaining_ms = max(freq * 1_000 - elapsed_ms, 0)
    System.monotonic_time(:millisecond) + remaining_ms
  end

  defp advance_due_mono(%__MODULE__{site: %SiteInfo{frequency: freq}} = state) do
    %{state | next_due_mono_ms: System.monotonic_time(:millisecond) + freq * 1_000}
  end

  defp schedule_timer(%__MODULE__{timer_ref: old_ref, next_due_mono_ms: due_ms} = state) do
    if is_reference(old_ref), do: Process.cancel_timer(old_ref)
    delay_ms = max(due_ms - System.monotonic_time(:millisecond), 0)
    ref = Process.send_after(self(), :work, delay_ms)
    %{state | timer_ref: ref}
  end

  defp status_from_bool(true), do: :up
  defp status_from_bool(false), do: :down
  defp status_from_bool(nil), do: nil

  defp redact_state(%__MODULE__{site: %SiteInfo{} = site} = state) do
    %{state | site: %{site | email: "[REDACTED]"}}
  end

  defp redact_state(other), do: other
end
