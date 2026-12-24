# Deyiş Core — Service Level Objectives & Error Budget Policy

## Service Scope
`deyis-core` is the offline-first SQLite3 + FTS5 datastore and user-state engine inside the Deyiş iOS application. Even on-device, slow or failing queries break the instantaneous editorial experience.

## User-Journey SLIs & SLOs (Rolling 30-Day Window)

| SLI | Formula (`Good / Total`) | 30-Day Target | Error Budget |
| :--- | :--- | :---: | :---: |
| **Datastore Availability** | `deyis_db_queries_total{outcome!="error"} / deyis_db_queries_total` | **99.9%** | `0.1%` (`43.2m` equiv.) |
| **Datastore Latency** | `deyis_db_query_duration_seconds_bucket{outcome="ok", le="0.005"} / deyis_db_query_duration_seconds_bucket{outcome="ok", le="+Inf"}` | **99.9%** | `0.1%` queries `> 5ms` |

## Instrumentation Prerequisites
- Histogram `deyis_db_query_duration_seconds` MUST expose explicit bucket `le="0.005"` (5 ms) and record durations with a monotonic clock (`ContinuousClock`).
- Counter `deyis_db_queries_total` and histogram `deyis_db_query_duration_seconds` MUST emit in `defer` across all outcomes (`ok`, `not_found`, `error`) with strictly bounded labels `{operation, outcome}`.
- Query text, saying IDs, and user identifiers are strictly prohibited from metric labels and scrubbed from structured logs.

## Error Budget Policy
- **> 50% 30-day budget consumed:** Halt non-reliability feature launches; prioritize SQLite query plan inspection, FTS5 index optimization, and `user_state.sqlite` WAL contention analysis.
- **> 100% 30-day budget exhausted:** Freeze feature merges until a reliability fix restores budget burn below `1.0x`, and write a brief blameless postmortem for any regression consuming > 20% of the monthly budget.
- **Alertmanager Inhibition:** `severity="critical"` inhibits `severity="warning"` for matching `{service, slo}` labels.
