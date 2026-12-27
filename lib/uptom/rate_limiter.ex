defmodule Uptom.RateLimiter do
  @moduledoc """
  Supervised ETS-backed monotonic GCRA rate limiter.

  Hot-path checks read and update the public ETS table directly with
  `:ets.select_replace/2` so callers never serialize through the owner GenServer.
  """

  use GenServer

  @default_table :uptom_rate_limiter
  @default_max_entries 50_000
  @default_sweep_interval_ms 60_000

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  Checks and charges a GCRA bucket using monotonic milliseconds.

  Checks return `:ok` or `{:error, :rate_limited, retry_after_ms}`.
  Fails open with a telemetry event when the table reaches `@max_entries`.
  """
  def check(key, limit, window_ms, opts \\ [])
      when is_integer(limit) and limit > 0 and is_integer(window_ms) and window_ms > 0 do
    table = Keyword.get(opts, :table, @default_table)
    max_entries = Keyword.get(opts, :max_entries, @default_max_entries)
    now_ms = Keyword.get_lazy(opts, :now_ms, fn -> System.monotonic_time(:millisecond) end)

    case :ets.whereis(table) do
      :undefined ->
        :ok

      tid ->
        emission_interval = max(div(window_ms, limit), 1)
        burst_offset = emission_interval * limit
        do_gcra(tid, key, now_ms, emission_interval, burst_offset, max_entries)
    end
  end

  @doc """
  Checks an untrusted IP bucket before charging a tenant or account bucket.
  """
  def check_login(ip_key, account_key, opts \\ []) do
    ip_limit = Keyword.get(opts, :ip_limit, 30)
    ip_window_ms = Keyword.get(opts, :ip_window_ms, 60_000)
    account_limit = Keyword.get(opts, :account_limit, 10)
    account_window_ms = Keyword.get(opts, :account_window_ms, 60_000)

    with :ok <- check({:ip, ip_key}, ip_limit, ip_window_ms, opts) do
      check({:account, account_key}, account_limit, account_window_ms, opts)
    end
  end

  @doc """
  Deletes expired GCRA entries using `:ets.select_delete/2`.
  """
  def sweep(table \\ @default_table, now_ms \\ System.monotonic_time(:millisecond)) do
    case :ets.whereis(table) do
      :undefined ->
        0

      tid ->
        match_spec = [{{:_, :"$1"}, [{:<, :"$1", now_ms}], [true]}]
        :ets.select_delete(tid, match_spec)
    end
  end

  @impl true
  def init(opts) do
    table = Keyword.get(opts, :table, @default_table)
    sweep_interval_ms = Keyword.get(opts, :sweep_interval_ms, @default_sweep_interval_ms)

    tid =
      :ets.new(table, [
        :named_table,
        :public,
        :set,
        {:read_concurrency, true},
        {:write_concurrency, true}
      ])

    schedule_sweep(sweep_interval_ms)
    {:ok, %{table: table, tid: tid, sweep_interval_ms: sweep_interval_ms}}
  end

  @impl true
  def handle_info(:sweep, state) do
    _ = sweep(state.table)
    schedule_sweep(state.sweep_interval_ms)
    {:noreply, state}
  end

  defp schedule_sweep(interval_ms) do
    Process.send_after(self(), :sweep, interval_ms)
  end

  defp do_gcra(tid, key, now_ms, emission_interval, burst_offset, max_entries) do
    case :ets.lookup(tid, key) do
      [] ->
        insert_new_bucket(tid, key, now_ms, emission_interval, burst_offset, max_entries)

      [{^key, tat}] ->
        advance_bucket(tid, key, tat, now_ms, emission_interval, burst_offset)
    end
  end

  defp insert_new_bucket(tid, key, now_ms, emission_interval, burst_offset, max_entries) do
    if :ets.info(tid, :size) >= max_entries do
      :telemetry.execute([:uptom, :rate_limiter, :overflow], %{count: 1}, %{outcome: :fail_open})
      :ok
    else
      initial_tat = now_ms + emission_interval

      if :ets.insert_new(tid, {key, initial_tat}) do
        :ok
      else
        do_gcra(tid, key, now_ms, emission_interval, burst_offset, max_entries)
      end
    end
  end

  defp advance_bucket(tid, key, tat, now_ms, emission_interval, burst_offset) do
    allow_at = tat - burst_offset

    if now_ms < allow_at do
      {:error, :rate_limited, allow_at - now_ms}
    else
      new_tat = max(tat, now_ms) + emission_interval
      match_spec = [{{key, tat}, [], [{{{:const, key}, new_tat}}]}]
      replace_or_retry(tid, key, match_spec, now_ms, emission_interval, burst_offset)
    end
  end

  defp replace_or_retry(tid, key, match_spec, now_ms, emission_interval, burst_offset) do
    case :ets.select_replace(tid, match_spec) do
      1 -> :ok
      0 -> retry_advance(tid, key, now_ms, emission_interval, burst_offset)
    end
  end

  defp retry_advance(tid, key, now_ms, emission_interval, burst_offset) do
    case :ets.lookup(tid, key) do
      [{^key, updated_tat}] ->
        advance_bucket(tid, key, updated_tat, now_ms, emission_interval, burst_offset)

      [] ->
        :ok
    end
  end
end
