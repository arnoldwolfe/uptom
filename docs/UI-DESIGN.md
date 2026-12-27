# Uptom — UI Design Law

This document defines the visual rules, token values, voice, and anti-references for Uptom.
Uptom is an endpoint uptime monitoring tool with public auth routes, a live monitored sites ledger (`/sites`), and a site ping inspector (`/sites/:id`).

## Tokens and Surface Hierarchy

All styling lives in `priv/static/css/app.css` as CSS custom properties.
Templates must use semantic classes rather than inline `style=` attributes.

| Role | Token | Value | Contrast against ground/surface |
|---|---|---|---|
| Ground | `--bg-ground` | `#f6f7f8` | Base canvas |
| Surface | `--bg-surface` | `#ffffff` | Tonal lift with 1px `#d4dbe2` hairline |
| Elevated header | `--bg-elevated` | `#eef1f4` | Table headers |
| Primary ink | `--ink-primary` | `#111820` | 17.8:1 on `#ffffff` |
| Secondary ink | `--ink-secondary` | `#42505e` | 8.1:1 on `#ffffff` |
| Brand accent | `--accent` | `#0f5f4c` | 7.6:1 with `#ffffff` ink |
| Status up | `--status-up` | `#0f6b43` | 6.4:1 on `#e3f5ec` |
| Status down | `--status-down` | `#a61e22` | 6.7:1 on `#fce8e9` |
| Status pending | `--status-pending` | `#4a5562` | 6.8:1 on `#ebeff3` |

## Type Scale and Font Pairing

Font selection follows how text is read:

- **Sans (`--font-sans`)**: page titles, labels, descriptions, empty states, and error explanations. Prose stays within a `65ch` cap.
- **Mono (`--font-mono`, `tabular-nums`)**: URLs, HTTP status codes, latencies, check intervals, UTC timestamps, and ledger counts.

| Role | Class | Size | Weight | Tracking |
|---|---|---|---|---|
| Micro-label | `.micro-label` | 11px | 600 | 0.06em uppercase |
| Table / mono data | `.mono-data` | 12px | 400 | normal |
| Body copy | `.body-copy` | 14px | 400 | normal |
| Metric value | `.metric-value` | 20px | 600 | normal |
| Page title | `.page-title` | 22px | 700 | -0.01em |

## Density and Page Shape

- Chrome band (`.chrome-band`): full-width hairline bar with `border-radius: 0`.
- Page shell (`UptomWeb.CoreComponents.page/1`): owns the single `<h1>` per view, eyebrow, subtitle, and action bar.
- Card padding (`--pad-card`): `16px`.
- Table row minimum height (`--row-height`): `44px`.
- Page gutter (`--gutter`): `24px`.

## Voice

- State what is missing in empty states. Example: `No sites are configured for this account.`
- State the failure and its cause in error messages. Never apologize. Never use exclamation marks or marketing words such as "magic".
- Carry an explicit unit on every numeric measurement (`ms`, `s`, `minute`, `hour`, `UTC`).
- Never expose internal enum atoms, database IDs, or Erlang error tuples in user-facing labels. Map all states through `UptomWeb.Formatters`.

## Anti-references

- **Legacy Materialize / Bootstrap marketing cards (2017 Uptom)**: thick drop shadows, bright saturated full-card status fills, CDN-loaded jQuery and Bootstrap bundles, and vague "Peace of Mind" copy. Tell: `.card.grow` with inline `<style>` tags and external CDN scripts.
- **Neon dark-mode NOC dashboards**: glowing cyan/magenta gradients, animated radar spinners, and low-contrast muted gray timestamps on black backgrounds. Tell: `box-shadow` glow effects and ink below 4.5:1 contrast.
- **Unbounded mono-everything terminals**: rendering prose explanations and form help in monospace without a measure cap. Tell: full-width monospace paragraphs exceeding 75 characters.

## Decisions Log

- **2026-12-27**: Replaced legacy Materialize/Bootstrap/jQuery CDN templates with zero-CDN token CSS, `page/1` shell, bounded LiveView ping streams (`limit: 50`), and a branded SVG/PNG/ICO favicon set generated from `priv/static/images/favicon.svg`.
