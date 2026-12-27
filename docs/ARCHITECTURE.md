# Uptom — System Architecture

This document explains how Uptom operates, its core strengths, its original weaknesses, and the tradeoffs that remain.

## System Overview

Uptom is a website uptime monitoring application built on Elixir, OTP, Phoenix 1.8, LiveView, Bandit, Req, Oban, and PostgreSQL 19.

The supervision tree isolates five responsibilities:

1. **Web Edge (`UptomWeb`)**: Bandit serves HTTP endpoints (`/health`, `/build.json`, auth routes) and real-time LiveView dashboards (`/sites`, `/sites/:id`).
2. **Domain Contexts (`Uptom.Accounts`, `Uptom.Monitoring`)**: Every site operation requires a `%Uptom.Scope{}` struct. `UrlFence` validates URLs and pins resolved IP addresses.
3. **OTP Monitoring Engine (`Uptom.Monitoring.*`)**: `BootLoader` hydrates enabled sites in one SQL query. `CheckSupervisor` (`DynamicSupervisor`) owns one `SiteManager` actor per enabled site, indexed by `Uptom.SiteRegistry`.
4. **Bounded Execution (`Uptom.CheckTaskSupervisor`)**: Each check runs via `Task.Supervisor.async_nolink/2`. `SmartPinger` verifies transport errors against a reference probe. `Checker` commits ping history and site status in one transaction, then broadcasts a slim delta.
5. **Durable Jobs (`Oban`)**: `AlertWorker` delivers transition emails with retries. `PingPrunerWorker` deletes expired ping rows in bounded batches on a daily schedule.

## Architectural Strengths

The original 2017 design chose four strong OTP patterns that remain the heart of Uptom:

- **Per-site actor isolation**: Each site owns its own `SiteManager` GenServer and timer cadence. One slow endpoint cannot stall checks for other sites.
- **Dynamic live topology**: Creating, editing, disabling, or deleting a site updates its running actor immediately without polling cron tables.
- **Two-stage network verification (`SmartPinger`)**: On connection failures without an HTTP status code, Uptom probes both the target and a reference endpoint in parallel. Local network outages return `{:error, %{message: "network_issue"}}` instead of firing false downtime alerts.
- **End-to-end watchdog (`/health`)**: The health endpoint counts enabled sites whose `last_checked_at` fell behind `frequency + 30s`. This catches silent scheduler stalls that a simple HTTP 200 check misses.

## Weaknesses Found in the 2017 Codebase and Modern Fixes

| Area | Legacy 2017 Weakness | Modern Elixir/OTP Fix |
|---|---|---|
| Boot & Supervision | `CheckSupervisor` ran `Repo.all` plus per-site `SiteInfo.get` (2N+1 queries) inside `start_link`, blocking boot. Used deprecated `Supervisor.Spec` and `:global` locking. | `BootLoader` runs one `select:` projection query (`list_enabled_site_infos/0`) asynchronously. `DynamicSupervisor` and local `Registry` replace `Supervisor.Spec` and `:global`. |
| Actor State & Timers | `SiteManager` stored a Keyword list and full Ecto data, used wall-clock `DateTime` math, ran unsupervised `spawn/1`, and never hibernated. | `SiteManager` uses a same-module `defstruct` with compact `%SiteInfo{}`, monotonic timers, `hibernate_after: 30_000`, `in_flight_ref` overlap guards, and `Task.Supervisor.async_nolink/2`. |
| Blocking Alert I/O | `SiteManager.handle_cast/2` called `Uptom.Mailer.deliver!/1` synchronously. Slow SMTP blocked the actor mailbox and crashed state on failure. | Pure `SiteManager.transition/2` detects state changes and dispatches `Oban.insert/1` off the GenServer mailbox into `Uptom.Workers.AlertWorker` (5 attempts, deduplicated). |
| Restart State Loss | `SiteManager` initialized `:status` to `nil`. A restart during downtime dropped the subsequent recovery alert. | `SiteManager.init/1` hydrates `:status` from persisted `site.up`. |
| SSRF & Unbounded HTTP | `HTTPotion` accepted any URL, allowing SSRF against `127.0.0.1` and `169.254.169.254`. Responses had no byte limit. `SmartPinger` leaked `netcheck_task` on retry success. | `UrlFence` validates IPv4/IPv6, strips root dots, blocks private/loopback/CGNAT/metadata/NAT64/IPv4-mapped ranges, and pins IPs. `Pinger` uses Req with `retry: false`, `redirect: false`, monotonic `total_ms` deadline, and `max_response_bytes`. `SmartPinger` calls `Task.shutdown/2`. |
| Atomicity & Ordering | `Checker` broadcast WebSocket events before DB writes and wrote `site_pings` and `sites` in two separate statements. | `Checker` commits both writes in one `Ecto.Multi` transaction and broadcasts a slim delta only after commit. |
| Tenant Authorization | `UserSocket` accepted anonymous sockets and `SiteChannel` allowed any user to join `"site:*"`. | All monitoring queries require `%Uptom.Scope{}`. PubSub topics use `"tenant:#{user_id}:site:#{site_id}"`. LiveView subscribes only after `connected?(socket)`. |
| Auth & Secrets | Coherence + bcrypt + plaintext session `creds` in DB. `Router.handle_errors` shipped raw cookies, headers, and params to Rollbar. | Argon2id (`argon2_elixir`) with pinned costs and `no_user_verify/0`. Session tokens store SHA-256 digests only. Lock-free ETS GCRA rate limits logins per IP before account. `ERL_CRASH_DUMP_SECONDS=0` disables crash dumps. |
| Unbounded Data Growth | `site_pings` grew forever with no retention policy and only a single-column `site_id` index. `/health` loaded every overdue `Site` struct into RAM. | Oban cron runs `PingPrunerWorker` in bounded batches. Composite `(site_id, started_at, id)` index serves `LATERAL` lookups and keyset pagination. Partial index serves `/health` `Repo.aggregate(:count)`. |

## Remaining Weaknesses and Scaling Boundaries

Every architecture carries explicit tradeoffs. Uptom keeps these boundaries visible:

1. **Single-node scheduler topology**: `Uptom.SiteRegistry` is local to one BEAM node. Running multiple web/worker nodes without partitioning will duplicate checks per site. To scale horizontally across nodes, partition site ownership with deterministic HRW (rendezvous) hashing over `Node.list()` or fence site leases in PostgreSQL.
2. **Per-target HTTP connections under IP pinning**: Req forbids combining `connect_options:` (required for custom TLS `hostname:` SNI over pinned IPs) with a named `:finch` pool. High-frequency checks against diverse hosts therefore create short-lived per-host pools instead of sharing one global Finch pool.
3. **DNS rebinding window between save and check**: `UrlFence` runs at check time immediately before connecting, which closes DNS rebinding during monitoring. Save-time syntax validation stays fast and deterministic, while check-time IP pinning enforces the hard network boundary.
4. **PostgreSQL write throughput on `site_pings`**: Writing one `Ecto.Multi` transaction per check scales cleanly to thousands of sites on one PostgreSQL 19 instance. Above tens of thousands of checks per second, batch ping inserts through a bounded coalescing writer or partition `site_pings` by day.
5. **Single-region vantage point**: `SmartPinger` probes one reference endpoint from the same host. Regional transit outages between the monitor host and a subset of the internet can still appear as target downtime until multi-region probes are added.
