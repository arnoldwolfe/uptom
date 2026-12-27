# Uptom — A/B Performance Benchmark Matrix

This document records the measured comparison between legacy 2017 Uptom patterns (A) and the modernized Elixir/OTP Uptom architecture (B).

> **Warning:** Loopback benchmarks are controlled A/B baselines on development hardware. Never treat loopback numbers as production ceilings.

## Environment and Command

- **Host OS**: `unix/darwin` (8 BEAM schedulers)
- **Elixir / OTP**: Elixir `1.20.5`, Erlang/OTP `29`
- **Database**: PostgreSQL `19.0` (`aarch64-unknown-linux-gnu`)
- **Workload**: 500 monitored sites, 10,000 baseline ping rows (+ 10,000 hot-site rows for deep pagination), 300 concurrent loopback Bandit checks, 16,000 concurrent rate-limiter operations
- **Trials**: 3 runs per scenario
- **Command**:

```bash
MIX_ENV=test mix run bench/ab_architecture_bench.exs
```

## Measured A/B Matrix

| Scenario | Legacy 2017 Pattern (A) | Modern Architecture (B) | Measured Delta | Engineering Principle Applied |
|---|---|---|---|---|
| **1. Fleet Boot Hydration (500 sites)** | `412.63 ms` p50 (`421.22 ms` p95), `1,002` SQL queries, `3,976 B`/actor | `14.59 ms` p50 (`36.98 ms` p95), `1` SQL query, `2,808 B`/actor | **28.3x faster boot**, **1,002x fewer queries**, **29% less RAM/actor** | Single `select:` projection (`list_enabled_site_infos/0`), local `Registry` + `DynamicSupervisor`, compact `%SiteInfo{}` struct, `hibernate_after` |
| **2. Alert-Storm Actor Latency (5x 40 ms SMTP)** | `204.77 ms` p50 (`204.90 ms` max) | `0.01 ms` p50 (`0.02 ms` max) | **~20,000x faster control response** (zero mailbox stall) | Keep blocking I/O out of GenServer callbacks; dispatch alerts via `Task.Supervisor` into Oban `AlertWorker` |
| **3. Concurrent Check Pipeline (300 checks vs Bandit)** | `4,516 checks/s`, p50 `52.70 ms`, p95 `64.11 ms`, p99 `64.76 ms` | `3,505 checks/s`, p50 `16.49 ms`, p95 `22.84 ms`, p99 `24.24 ms` | **3.2x lower p50 latency**, **2.7x lower p99 latency**; -22% batch throughput (honest safety/atomicity cost) | Bounded `Task.Supervisor` concurrency (64), sharded `Finch` pool, `UrlFence`, `max_response_bytes`, atomic `Ecto.Multi`, post-commit PubSub |
| **4a. Dashboard Latest Pings (50 sites)** | `16.27 ms` p50, `50` SQL queries | `1.77 ms` p50, `1` SQL query | **9.2x faster**, **50x fewer SQL queries** | `unnest($1) CROSS JOIN LATERAL (... ORDER BY started_at DESC LIMIT 1)` with composite `(site_id, started_at, id)` index |
| **4b. Deep History Pagination (row 9,000 / 10,000)** | `3.88 ms` p50 (`OFFSET 9000`) | `3.12 ms` p50 (keyset cursor) | **20% faster at 10k rows**; stays O(log N) as table grows | Composite keyset pagination `(started_at, id)` instead of `OFFSET` |
| **4c. Health Watchdog (500 sites)** | `0.88 ms` p50 (`Repo.all` + `Enum.count`) | `0.97 ms` p50 (`Repo.aggregate(:count)`) | **Comparable latency at 500 rows; O(1) vs O(N) BEAM memory** | Partial index `(last_checked_at) WHERE enabled = true` + SQL `COUNT` aggregate |
| **5. Rate Limiter Hot Path (8 workers, 16k ops)** | `689,121 ops/s`, p50 `10 µs`, p95 `22 µs` (singleton GenServer) | `1,635,490 ops/s`, p50 `1 µs`, p95 `5 µs` (ETS GCRA) | **2.37x throughput**, **10x lower p50**, **4.4x lower p95** | Never route hot reads/writes through a singleton GenServer; use monotonic `:ets.select_replace/2` directly |

## Interpreting the Tradeoffs

- **Why Scenario 3 trades 22% peak batch throughput for 3.2x better p50/p99 latency**: Legacy `spawn/1` launches all 300 tasks at once against a 20-connection Postgres pool, queueing every task for 50–65 ms while skipping SSRF validation, response byte limits, transaction atomicity, and PubSub fan-out. Modern `Checker` bounds concurrency to 64, executes `UrlFence` and `max_response_bytes`, wraps both DB writes in `Ecto.Multi`, and broadcasts after commit. The result is predictable tail latency (`24.24 ms` p99 vs `64.76 ms`) and strict data integrity.
- **Why Scenario 4c matters even at identical millisecond latency**: At 500 sites, Postgres returns 17 overdue rows in under 1 ms either way. Under a real outage where 10,000 sites go overdue simultaneously, legacy `Repo.all` allocates 10,000 full Ecto structs on every `/health` probe, while `Repo.aggregate(:count)` returns a single integer.
- **Why Scenario 1 and 2 dominate operational reliability**: Eliminating 1,001 boot queries and removing synchronous SMTP calls from `SiteManager` callbacks prevents cascading restarts and mailbox pileups during real incidents.
