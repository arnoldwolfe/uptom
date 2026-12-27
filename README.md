# Uptom

Uptom is a website uptime monitoring application built with Elixir 1.20, OTP 29, Phoenix 1.8, LiveView, Bandit, Req, Oban, and PostgreSQL 19.

It supervises one isolated `SiteManager` actor per enabled site, verifies connection errors before alerting, persists ping history atomically, and pushes live status updates over tenant-scoped PubSub.

## Architecture

![Uptom System Architecture](docs/diagrams/architecture.svg)

Read the full architectural analysis in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), the measured A/B benchmark matrix in [docs/BENCHMARKS.md](docs/BENCHMARKS.md), and the visual design law in [docs/UI-DESIGN.md](docs/UI-DESIGN.md).

## Prerequisites

- `mise` with `.tool-versions` (`erlang 29.2.1`, `elixir 1.20.5-otp-29`, `nodejs 26.14.0`)
- PostgreSQL 19 listening on `127.0.0.1:5432`

## Setup and Run

1. Install dependencies and prepare the database:

   ```bash
   mix setup
   ```

2. Start the Phoenix server:

   ```bash
   mix phx.server
   ```

3. Open `http://localhost:4000` in a browser.

## Quality Gate

Run formatting and the full quality gate before committing changes:

```bash
mix format
mix precommit
```

`mix precommit` executes `hex.audit`, `compile --warnings-as-errors`, `deps.unlock --unused`, `format --check-formatted`, `credence`, `credo --strict`, `sobelow --exit --skip --strict`, `deps.audit`, and `test`.

## Benchmarks

Run the reproducible A/B benchmark matrix against PostgreSQL 19:

```bash
MIX_ENV=test mix run bench/ab_architecture_bench.exs
```

## Architecture Diagrams

Regenerate and layout-check the Excalidraw and SVG diagram artifacts from `docs/diagrams/architecture.diagram.json`:

```bash
npx --yes @excalidraw/cli diagram docs/diagrams/architecture.diagram.json --out docs/diagrams/architecture.excalidraw
npx --yes @excalidraw/cli check docs/diagrams/architecture.excalidraw --strict
npx --yes @excalidraw/cli render docs/diagrams/architecture.excalidraw --out docs/diagrams/architecture.svg --theme light --padding 24
```

## License

MIT. See [LICENSE](LICENSE).
