defmodule Uptom.Monitoring.SmartPinger do
  @moduledoc """
  Two-stage network-aware uptime prober.

  When an initial probe fails with a transport-level connection error (no HTTP status code),
  `SmartPinger` concurrently retries the target and probes a configurable reference URL
  under `Uptom.CheckTaskSupervisor`. If both fail with connection errors, it classifies
  the event as a local network issue (`{:error, ...}`) instead of false target downtime,
  and always shuts down any unused background probe task.
  """

  alias Uptom.Monitoring.Pinger

  @default_timeout_ms 5_000

  def ping(url, opts \\ []) when is_binary(url) do
    pinger = Keyword.get(opts, :pinger, &Pinger.ping/2)
    result = pinger.(url, opts)

    if connection_error?(result) do
      ping_with_network_check(url, opts, pinger)
    else
      result
    end
  end

  def connection_error?({:down, details}) when is_map(details) do
    not Map.has_key?(details, :status_code) or is_nil(details[:status_code])
  end

  def connection_error?(_), do: false

  defp ping_with_network_check(url, opts, pinger) do
    timeout_ms =
      Keyword.get(
        opts,
        :timeout_ms,
        Application.get_env(:uptom, :ping_timeout_ms, @default_timeout_ms)
      )

    netcheck_url =
      Keyword.get(
        opts,
        :netcheck_url,
        Application.get_env(:uptom, :netcheck_url, "https://1.1.1.1")
      )

    netcheck_opts = Keyword.get(opts, :netcheck_opts, opts)
    supervisor = Keyword.get(opts, :task_supervisor, Uptom.CheckTaskSupervisor)

    deadline_mono = System.monotonic_time(:millisecond) + timeout_ms

    target_task = Task.Supervisor.async_nolink(supervisor, fn -> pinger.(url, opts) end)

    netcheck_task =
      Task.Supervisor.async_nolink(supervisor, fn -> pinger.(netcheck_url, netcheck_opts) end)

    target_result = await_with_deadline(target_task, deadline_mono)

    if connection_error?(target_result) do
      netcheck_result = await_with_deadline(netcheck_task, deadline_mono)

      if connection_error?(netcheck_result) do
        {:error,
         %{message: "network_issue", latency_ms: Map.get(elem(target_result, 1), :latency_ms, 0)}}
      else
        target_result
      end
    else
      _ = Task.shutdown(netcheck_task, :brutal_kill)
      target_result
    end
  end

  defp await_with_deadline(task, deadline_mono) do
    remaining = max(deadline_mono - System.monotonic_time(:millisecond), 0)

    case Task.yield(task, remaining) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} ->
        result

      {:exit, reason} ->
        {:down, %{message: "task_exit:#{inspect(reason)}", latency_ms: 0}}

      nil ->
        {:down, %{message: "timeout", latency_ms: 0}}
    end
  end
end
