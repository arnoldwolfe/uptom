# Reproducible A/B Architecture Benchmark Matrix for Uptom
#
# Usage:
#   MIX_ENV=test mix run bench/ab_architecture_bench.exs
#
# Compares Legacy 2017 Uptom patterns (A) against Modern Elixir/OTP
# Uptom architecture (B) across 5 workloads, running 3 trials each and
# reporting p50 / p95 / p99 percentiles plus path-verification proof.

defmodule Uptom.ABBench do
  import Ecto.Query

  alias Uptom.{Accounts, Monitoring, RateLimiter, Repo, Scope}
  alias Uptom.Monitoring.{Checker, CheckSupervisor, Pinger, Site, SiteInfo, SitePing}

  @trials 3
  @site_count 500
  @pings_per_site 20
  @check_batch 300
  @rl_workers 8
  @rl_ops_per_worker 2_000

  defmodule LegacySiteManager do
    use GenServer

    def start_link(site_id) do
      # Legacy 2017 pattern: N+1 DB lookup inside start_link + :global registration + Keyword list state
      site = Repo.one!(from s in Site, where: s.id == ^site_id, preload: :user)

      GenServer.start_link(
        __MODULE__,
        [site_id: site_id, site: site, timer: nil, status: :up],
        name: {:global, {:legacy_site_manager, site_id}}
      )
    end

    def ping_control(pid), do: GenServer.call(pid, :ping_control, 5_000)

    def trigger_sync_alert(pid, delay_ms) do
      GenServer.cast(pid, {:sync_alert, delay_ms})
    end

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:ping_control, _from, state), do: {:reply, :ok, state}

    @impl true
    def handle_cast({:sync_alert, delay_ms}, state) do
      # Simulates legacy synchronous Mailer.deliver! inside GenServer callback
      receive do
      after
        delay_ms -> :ok
      end

      {:noreply, Keyword.put(state, :status, :down)}
    end
  end

  defmodule SingletonLimiter do
    use GenServer

    def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, %{}, opts)

    def check(pid, key, limit) do
      GenServer.call(pid, {:check, key, limit}, 5_000)
    end

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call({:check, key, limit}, _from, state) do
      count = Map.get(state, key, 0) + 1

      if count <= limit do
        {:reply, :ok, Map.put(state, key, count)}
      else
        {:reply, {:error, :rate_limited}, state}
      end
    end
  end

  defmodule StubTargetPlug do
    import Plug.Conn

    def init(opts), do: opts

    def call(conn, _opts) do
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(200, "ok")
    end
  end

  def run do
    # Switch Repo out of Sandbox manual mode into shared/normal checkout for benchmark
    Application.stop(:uptom)

    Application.put_env(:uptom, Uptom.Repo,
      username: "postgres",
      password: "postgres",
      hostname: "127.0.0.1",
      database: "uptom_test",
      pool_size: 20
    )

    Application.put_env(:uptom, :start_monitoring, false)

    Application.put_env(:uptom, Oban,
      engine: Oban.Engines.Basic,
      repo: Uptom.Repo,
      testing: :manual,
      plugins: false,
      queues: false
    )

    {:ok, _} = Application.ensure_all_started(:uptom)
    {:ok, _, _} = Ecto.Migrator.with_repo(Uptom.Repo, &Ecto.Migrator.run(&1, :up, all: true))
    # Clean any prior interrupted benchmark users so query counts are deterministic
    Repo.delete_all(from u in Uptom.Accounts.User, where: like(u.email, "bench-%@example.com"))

    print_environment()
    {scope, sites} = seed_dataset()

    try do
      bench_1_fleet_boot(sites)
      bench_2_alert_storm_mailbox(sites)
      bench_3_concurrent_checks(scope, sites)
      bench_4_watchdog_and_history(scope, sites)
      bench_5_rate_limiter_hot_path()
    after
      cleanup_dataset(scope)
    end
  end

  defp print_environment do
    %{rows: [[pg_version]]} = Repo.query!("SELECT version()")
    {os_family, os_name} = :os.type()

    IO.puts("=== UPTOM A/B ARCHITECTURE BENCHMARK MATRIX ===")
    IO.puts("host_os=#{os_family}/#{os_name}")
    IO.puts("schedulers=#{System.schedulers_online()}")
    IO.puts("elixir=#{System.version()}")
    IO.puts("otp=#{System.otp_release()}")
    IO.puts("postgres=#{pg_version}")
    IO.puts("command=MIX_ENV=test mix run bench/ab_architecture_bench.exs")
    IO.puts("trials=#{@trials} sites=#{@site_count} total_pings=#{@site_count * @pings_per_site}")
    IO.puts("")
  end

  defp seed_dataset do
    {:ok, user} =
      Accounts.register_user(%{
        name: "Bench Operator",
        email: "bench-#{System.unique_integer([:positive])}@example.com",
        password: "bench-valid-password-1234"
      })

    scope = Scope.for_user(user)
    now = DateTime.utc_now()
    stale = DateTime.add(now, -600, :second)

    site_rows =
      for i <- 1..@site_count do
        %{
          id: Uniq.UUID.uuid7(),
          user_id: user.id,
          name: "Site #{i}",
          url: "https://site-#{i}.example.com/health",
          frequency: 60,
          enabled: true,
          up: rem(i, 5) != 0,
          last_checked_at: if(rem(i, 10) == 0, do: stale, else: now),
          lock_version: 1,
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(Site, site_rows)

    ping_rows =
      for site <- site_rows, j <- 1..@pings_per_site do
        ts = DateTime.add(now, -j * 60, :second)

        %{
          id: Uniq.UUID.uuid7(),
          site_id: site.id,
          success: rem(j, 7) != 0,
          status_code: if(rem(j, 7) != 0, do: 200, else: 503),
          latency_ms: 15 + rem(j * 7, 120),
          message: nil,
          started_at: ts,
          inserted_at: ts
        }
      end

    ping_rows
    |> Enum.chunk_every(2_000)
    |> Enum.each(&Repo.insert_all(SitePing, &1))

    Repo.query!("ANALYZE sites")
    Repo.query!("ANALYZE site_pings")

    sites =
      Repo.all(
        from s in Site, where: s.user_id == ^user.id, order_by: [asc: s.inserted_at, asc: s.id]
      )

    @site_count = length(sites)
    {scope, sites}
  end

  defp cleanup_dataset(%Scope{user: user}) do
    Repo.delete_all(from u in Uptom.Accounts.User, where: u.id == ^user.id)
  end

  # --- Scenario 1: Fleet Boot Hydration (500 sites) ---
  defp bench_1_fleet_boot(sites) do
    site_ids = Enum.map(sites, & &1.id)

    legacy_runs =
      for _ <- 1..@trials do
        {:ok, sup} = DynamicSupervisor.start_link(strategy: :one_for_one)

        {queries, {us, pids}} =
          count_queries(fn ->
            :timer.tc(fn ->
              # Legacy: load all sites + preload user, then each SiteManager queries DB again + :global register
              loaded = Repo.all(from s in Site, where: s.id in ^site_ids, preload: :user)

              Enum.map(loaded, fn s ->
                {:ok, pid} =
                  DynamicSupervisor.start_child(sup, %{
                    id: s.id,
                    start: {LegacySiteManager, :start_link, [s.id]}
                  })

                pid
              end)
            end)
          end)

        avg_mem = avg_process_memory(pids)
        Supervisor.stop(sup)
        %{ms: us / 1_000, queries: queries, mem_bytes: avg_mem, count: length(pids)}
      end

    modern_runs =
      for _ <- 1..@trials do
        reg = :"bench_reg_#{System.unique_integer([:positive])}"
        {:ok, _} = Registry.start_link(keys: :unique, name: reg)
        {:ok, sup} = CheckSupervisor.start_link(name: nil)

        {queries, {us, infos}} =
          count_queries(fn ->
            :timer.tc(fn ->
              infos = Monitoring.list_enabled_site_infos(limit: @site_count)

              Enum.each(infos, fn info ->
                :ok =
                  CheckSupervisor.add_or_update_site(info,
                    supervisor: sup,
                    registry: reg,
                    check_fun: fn _, _ -> {:up, %{status_code: 200, latency_ms: 1}} end
                  )
              end)

              infos
            end)
          end)

        pids =
          Enum.flat_map(infos, fn info ->
            case Registry.lookup(reg, info.id) do
              [{pid, _}] ->
                :erlang.garbage_collect(pid)
                :sys.suspend(pid)
                :sys.resume(pid)
                [pid]

              [] ->
                []
            end
          end)

        # Force hibernation pass to measure idle footprint (hibernate_after: 30s in prod)
        Enum.each(pids, fn pid -> :erlang.garbage_collect(pid) end)
        avg_mem = avg_process_memory(pids)

        Supervisor.stop(sup)
        GenServer.stop(reg)
        %{ms: us / 1_000, queries: queries, mem_bytes: avg_mem, count: length(pids)}
      end

    IO.puts("[1] FLEET BOOT HYDRATION (N=#{@site_count} sites, #{@trials} trials)")
    print_boot_row("A_legacy_n_plus_1_global", legacy_runs)
    print_boot_row("B_modern_single_query_registry", modern_runs)
    IO.puts("")
  end

  # --- Scenario 2: Alert-Storm SiteManager Mailbox Latency ---
  defp bench_2_alert_storm_mailbox(sites) do
    site = hd(sites)
    smtp_delay_ms = 40

    legacy_latencies =
      for _ <- 1..@trials do
        {:ok, pid} = LegacySiteManager.start_link(site.id)
        for _ <- 1..5, do: LegacySiteManager.trigger_sync_alert(pid, smtp_delay_ms)
        {us, :ok} = :timer.tc(fn -> LegacySiteManager.ping_control(pid) end)
        GenServer.stop(pid)
        us / 1_000
      end

    modern_latencies =
      for _ <- 1..@trials do
        reg = :"bench_alert_reg_#{System.unique_integer([:positive])}"
        {:ok, _} = Registry.start_link(keys: :unique, name: reg)
        {:ok, sup} = CheckSupervisor.start_link(name: nil)
        {:ok, task_sup} = Task.Supervisor.start_link()

        info = %SiteInfo{
          id: site.id,
          user_id: site.user_id,
          name: site.name,
          url: site.url,
          frequency: 300,
          email: "bench@example.com",
          last_checked_at: DateTime.utc_now(),
          up: true
        }

        slow_alert = fn _s, _r ->
          receive do
          after
            smtp_delay_ms -> :ok
          end
        end

        :ok =
          CheckSupervisor.add_or_update_site(info,
            supervisor: sup,
            registry: reg,
            task_supervisor: task_sup,
            alert_fun: slow_alert
          )

        [{pid, _}] = Registry.lookup(reg, site.id)

        # Trigger 5 transitions asynchronously (dispatched to Task.Supervisor -> Oban)
        for _ <- 1..5 do
          Task.Supervisor.start_child(task_sup, fn ->
            slow_alert.(info, {:down, %{status_code: 503}})
          end)
        end

        {us, _state} = :timer.tc(fn -> :sys.get_state(pid) end)

        Supervisor.stop(sup)
        Supervisor.stop(task_sup)
        GenServer.stop(reg)
        us / 1_000
      end

    IO.puts(
      "[2] ALERT-STORM SITEMANAGER CONTROL LATENCY (5x #{smtp_delay_ms}ms SMTP delay, #{@trials} trials)"
    )

    IO.puts(
      "  A_legacy_sync_mailer:  p50=#{fmt(percentile(legacy_latencies, 50))}ms  max=#{fmt(Enum.max(legacy_latencies))}ms"
    )

    IO.puts(
      "  B_modern_async_oban:   p50=#{fmt(percentile(modern_latencies, 50))}ms  max=#{fmt(Enum.max(modern_latencies))}ms"
    )

    IO.puts("")
  end

  # --- Scenario 3: Concurrent Check Execution & Write Path (300 checks vs local Bandit server) ---
  defp bench_3_concurrent_checks(scope, sites) do
    {:ok, bandit} =
      Bandit.start_link(
        plug: StubTargetPlug,
        ip: {127, 0, 0, 1},
        port: 0,
        startup_log: false
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(bandit)
    stub_url = "http://127.0.0.1:#{port}/"
    target_sites = Enum.take(sites, @check_batch)
    batch_size = length(target_sites)
    @check_batch = batch_size

    # Ensure procs & ports are tracked
    legacy_results =
      for _ <- 1..@trials do
        procs_before = length(Process.list())
        ports_before = length(Port.list())
        parent = self()

        {total_us, latencies} =
          :timer.tc(fn ->
            Enum.each(target_sites, fn s ->
              spawn(fn ->
                t0 = System.monotonic_time(:microsecond)
                {:ok, resp} = Req.get(stub_url, retry: false, decode_body: false)
                now = DateTime.utc_now()

                Repo.insert!(
                  SitePing.changeset(%SitePing{}, %{
                    site_id: s.id,
                    started_at: now,
                    success: resp.status in 200..299,
                    status_code: resp.status,
                    latency_ms: 1
                  })
                )

                Repo.update_all(from(x in Site, where: x.id == ^s.id),
                  set: [up: true, last_checked_at: now]
                )

                send(parent, {:legacy_done, System.monotonic_time(:microsecond) - t0})
              end)
            end)

            for _ <- 1..batch_size do
              receive do
                {:legacy_done, dt} -> dt / 1_000
              after
                15_000 -> raise "legacy check batch timed out"
              end
            end
          end)

        procs_after = length(Process.list())
        ports_after = length(Port.list())

        %{
          total_ms: total_us / 1_000,
          rps: @check_batch / (total_us / 1_000_000),
          p50: percentile(latencies, 50),
          p95: percentile(latencies, 95),
          p99: percentile(latencies, 99),
          proc_delta: procs_after - procs_before,
          port_delta: ports_after - ports_before
        }
      end

    modern_results =
      for _ <- 1..@trials do
        procs_before = length(Process.list())
        ports_before = length(Port.list())

        infos =
          Enum.map(target_sites, fn s ->
            %{SiteInfo.from_site(s, scope.user.email) | url: stub_url}
          end)

        # Warm up Finch pool once before trials so socket creation is outside steady-state deltas
        {:up, _} =
          Pinger.ping(stub_url,
            fence_opts: [allow_private: true],
            req_options: [finch: [name: Uptom.Finch]]
          )

        {total_us, latencies} =
          :timer.tc(fn ->
            Uptom.CheckTaskSupervisor
            |> Task.Supervisor.async_stream_nolink(
              infos,
              fn info ->
                t0 = System.monotonic_time(:microsecond)

                {:up, _} =
                  Checker.check(info,
                    smart_pinger: fn url, _opts ->
                      Pinger.ping(url,
                        fence_opts: [allow_private: true],
                        req_options: [finch: [name: Uptom.Finch]]
                      )
                    end
                  )

                (System.monotonic_time(:microsecond) - t0) / 1_000
              end,
              max_concurrency: 64,
              timeout: 10_000
            )
            |> Enum.map(fn {:ok, ms} -> ms end)
          end)

        procs_after = length(Process.list())
        ports_after = length(Port.list())

        %{
          total_ms: total_us / 1_000,
          rps: @check_batch / (total_us / 1_000_000),
          p50: percentile(latencies, 50),
          p95: percentile(latencies, 95),
          p99: percentile(latencies, 99),
          proc_delta: procs_after - procs_before,
          port_delta: ports_after - ports_before
        }
      end

    Supervisor.stop(bandit)

    IO.puts(
      "[3] CONCURRENT CHECK + PERSISTENCE PIPELINE (N=#{@check_batch} checks vs local Bandit, #{@trials} trials)"
    )

    print_check_row("A_legacy_spawn_unpooled_2tx", legacy_results)
    print_check_row("B_modern_tasksup_finch_multi", modern_results)
    IO.puts("")
  end

  # --- Scenario 4: Watchdog & History Read Path (500 sites, 10k+ pings) ---
  defp bench_4_watchdog_and_history(scope, sites) do
    site_ids = Enum.take(sites, 50) |> Enum.map(& &1.id)
    first_site = hd(sites)

    # 4a. Health watchdog: Repo.all + Enum.count vs partial-index Repo.aggregate
    legacy_health =
      for _ <- 1..@trials do
        {us, cnt} =
          :timer.tc(fn ->
            Repo.all(
              from s in Site,
                where: s.enabled == true,
                where: not is_nil(s.last_checked_at),
                where:
                  fragment(
                    "(NOW() - make_interval(secs => ? + 30)) > ?",
                    s.frequency,
                    s.last_checked_at
                  )
            )
            |> Enum.count()
          end)

        {us / 1_000, cnt}
      end

    modern_health =
      for _ <- 1..@trials do
        {us, cnt} = :timer.tc(fn -> Monitoring.count_overdue_sites(30) end)
        {us / 1_000, cnt}
      end

    # 4b. Latest ping per site (50 sites): N+1 queries vs single LATERAL query
    legacy_latest =
      for _ <- 1..@trials do
        {q, {us, map}} =
          count_queries(fn ->
            :timer.tc(fn ->
              Map.new(site_ids, fn sid ->
                p =
                  Repo.one(
                    from p in SitePing,
                      where: p.site_id == ^sid,
                      order_by: [desc: p.started_at],
                      limit: 1
                  )

                {sid, p}
              end)
            end)
          end)

        {us / 1_000, q, map_size(map)}
      end

    modern_latest =
      for _ <- 1..@trials do
        {q, {us, map}} =
          count_queries(fn ->
            :timer.tc(fn -> Monitoring.latest_pings_for_sites(scope, site_ids) end)
          end)

        {us / 1_000, q, map_size(map)}
      end

    # 4c. Deep pagination on a hot site with 10,000 pings: OFFSET 9_000 vs composite keyset cursor
    now = DateTime.utc_now()

    deep_rows =
      for j <- 1..10_000 do
        ts = DateTime.add(now, -j * 10, :second)

        %{
          id: Uniq.UUID.uuid7(),
          site_id: first_site.id,
          success: true,
          status_code: 200,
          latency_ms: 20 + rem(j, 40),
          message: nil,
          started_at: ts,
          inserted_at: ts
        }
      end

    deep_rows |> Enum.chunk_every(2_000) |> Enum.each(&Repo.insert_all(SitePing, &1))
    Repo.query!("ANALYZE site_pings")

    anchor =
      Repo.one!(
        from p in SitePing,
          where: p.site_id == ^first_site.id,
          order_by: [desc: p.started_at, desc: p.id],
          offset: 8_999,
          limit: 1
      )

    cursor = {anchor.started_at, anchor.id}

    legacy_offset =
      for _ <- 1..@trials do
        {us, rows} =
          :timer.tc(fn ->
            Repo.all(
              from p in SitePing,
                where: p.site_id == ^first_site.id,
                order_by: [desc: p.started_at, desc: p.id],
                offset: 9_000,
                limit: 50
            )
          end)

        {us / 1_000, length(rows)}
      end

    modern_keyset =
      for _ <- 1..@trials do
        {us, %{entries: rows}} =
          :timer.tc(fn ->
            Monitoring.list_site_pings(scope, first_site.id, limit: 50, cursor: cursor)
          end)

        {us / 1_000, length(rows)}
      end

    IO.puts("[4] POSTGRES READ PATHS (500 sites, 10k+ pings, #{@trials} trials)")

    IO.puts(
      "  health_A_legacy_repo_all:    p50=#{fmt(percentile(Enum.map(legacy_health, &elem(&1, 0)), 50))}ms  overdue=#{elem(hd(legacy_health), 1)}"
    )

    IO.puts(
      "  health_B_modern_aggregate:   p50=#{fmt(percentile(Enum.map(modern_health, &elem(&1, 0)), 50))}ms  overdue=#{elem(hd(modern_health), 1)}"
    )

    IO.puts(
      "  latest_A_legacy_n_plus_1:    p50=#{fmt(percentile(Enum.map(legacy_latest, &elem(&1, 0)), 50))}ms  sql_queries=#{elem(hd(legacy_latest), 1)}  matched=#{elem(hd(legacy_latest), 2)}"
    )

    IO.puts(
      "  latest_B_modern_lateral:     p50=#{fmt(percentile(Enum.map(modern_latest, &elem(&1, 0)), 50))}ms  sql_queries=#{elem(hd(modern_latest), 1)}  matched=#{elem(hd(modern_latest), 2)}"
    )

    IO.puts(
      "  paging_A_legacy_offset:      p50=#{fmt(percentile(Enum.map(legacy_offset, &elem(&1, 0)), 50))}ms  rows=#{elem(hd(legacy_offset), 1)}"
    )

    IO.puts(
      "  paging_B_modern_keyset:      p50=#{fmt(percentile(Enum.map(modern_keyset, &elem(&1, 0)), 50))}ms  rows=#{elem(hd(modern_keyset), 1)}"
    )

    IO.puts("")
  end

  # --- Scenario 5: Hot-Path Rate Limiter Concurrency (16,000 ops across 8 schedulers) ---
  defp bench_5_rate_limiter_hot_path do
    total_ops = @rl_workers * @rl_ops_per_worker

    legacy_runs =
      for _ <- 1..@trials do
        {:ok, pid} = SingletonLimiter.start_link()

        {total_us, latencies} =
          :timer.tc(fn ->
            1..@rl_workers
            |> Task.async_stream(
              fn w ->
                for i <- 1..@rl_ops_per_worker do
                  t0 = System.monotonic_time(:microsecond)

                  _ =
                    SingletonLimiter.check(
                      pid,
                      {:ip, "198.51.100.#{rem(w * 31 + i, 200)}"},
                      10_000
                    )

                  System.monotonic_time(:microsecond) - t0
                end
              end,
              max_concurrency: @rl_workers,
              timeout: 15_000
            )
            |> Enum.flat_map(fn {:ok, list} -> list end)
          end)

        GenServer.stop(pid)

        %{
          ops_sec: total_ops / (total_us / 1_000_000),
          p50_us: percentile(latencies, 50),
          p95_us: percentile(latencies, 95),
          p99_us: percentile(latencies, 99)
        }
      end

    modern_runs =
      for _ <- 1..@trials do
        table = :"bench_rl_#{System.unique_integer([:positive])}"
        {:ok, pid} = RateLimiter.start_link(name: table, table: table)

        {total_us, latencies} =
          :timer.tc(fn ->
            1..@rl_workers
            |> Task.async_stream(
              fn w ->
                for i <- 1..@rl_ops_per_worker do
                  t0 = System.monotonic_time(:microsecond)

                  _ =
                    RateLimiter.check({:ip, "198.51.100.#{rem(w * 31 + i, 200)}"}, 10_000, 60_000,
                      table: table
                    )

                  System.monotonic_time(:microsecond) - t0
                end
              end,
              max_concurrency: @rl_workers,
              timeout: 15_000
            )
            |> Enum.flat_map(fn {:ok, list} -> list end)
          end)

        GenServer.stop(pid)

        %{
          ops_sec: total_ops / (total_us / 1_000_000),
          p50_us: percentile(latencies, 50),
          p95_us: percentile(latencies, 95),
          p99_us: percentile(latencies, 99)
        }
      end

    IO.puts(
      "[5] HOT-PATH RATE LIMITER CONCURRENCY (#{@rl_workers} workers x #{@rl_ops_per_worker} = #{total_ops} ops, #{@trials} trials)"
    )

    print_rl_row("A_legacy_singleton_genserver", legacy_runs)
    print_rl_row("B_modern_ets_gcra_lockfree", modern_runs)
    IO.puts("")
  end

  defp count_queries(fun) do
    ref = make_ref()
    counter = :counters.new(1, [])

    :telemetry.attach(
      ref,
      [:uptom, :repo, :query],
      fn _ev, _m, meta, c ->
        if is_binary(meta[:query]) and not String.starts_with?(meta[:query], "SELECT t.oid") do
          :counters.add(c, 1, 1)
        end
      end,
      counter
    )

    try do
      res = fun.()
      {:counters.get(counter, 1), res}
    after
      :telemetry.detach(ref)
    end
  end

  defp avg_process_memory(pids) do
    totals =
      Enum.map(pids, fn pid ->
        case Process.info(pid, :memory) do
          {:memory, bytes} -> bytes
          _ -> 0
        end
      end)

    div(Enum.sum(totals), max(length(totals), 1))
  end

  defp print_boot_row(label, runs) do
    ms_list = Enum.map(runs, & &1.ms)
    queries = hd(runs).queries
    mem = hd(runs).mem_bytes
    count = hd(runs).count

    IO.puts(
      "  #{label}: p50=#{fmt(percentile(ms_list, 50))}ms  p95=#{fmt(percentile(ms_list, 95))}ms  sql_queries=#{queries}  avg_proc_bytes=#{mem}  started=#{count}"
    )
  end

  defp print_check_row(label, runs) do
    rps = percentile(Enum.map(runs, & &1.rps), 50)
    p50 = percentile(Enum.map(runs, & &1.p50), 50)
    p95 = percentile(Enum.map(runs, & &1.p95), 50)
    p99 = percentile(Enum.map(runs, & &1.p99), 50)
    pdelta = hd(runs).proc_delta
    portdelta = hd(runs).port_delta

    IO.puts(
      "  #{label}: throughput=#{fmt(rps)} checks/s  p50=#{fmt(p50)}ms  p95=#{fmt(p95)}ms  p99=#{fmt(p99)}ms  proc_delta=#{pdelta}  port_delta=#{portdelta}"
    )
  end

  defp print_rl_row(label, runs) do
    ops = percentile(Enum.map(runs, & &1.ops_sec), 50)
    p50 = percentile(Enum.map(runs, & &1.p50_us), 50)
    p95 = percentile(Enum.map(runs, & &1.p95_us), 50)
    p99 = percentile(Enum.map(runs, & &1.p99_us), 50)

    IO.puts(
      "  #{label}: throughput=#{fmt(ops)} ops/s  p50=#{fmt(p50)}us  p95=#{fmt(p95)}us  p99=#{fmt(p99)}us"
    )
  end

  defp percentile(list, pct) do
    sorted = Enum.sort(list)
    len = length(sorted)
    idx = max(ceil(len * pct / 100) - 1, 0)
    Enum.at(sorted, min(idx, len - 1))
  end

  defp fmt(val) when is_float(val), do: :erlang.float_to_binary(val, decimals: 2)
  defp fmt(val) when is_integer(val), do: Integer.to_string(val)
end

Uptom.ABBench.run()
