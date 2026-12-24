# Runbook: `deyis-core` Datastore Availability & Latency Alerts

## 1. Triage `DeyisCoreAvailabilityErrorBudgetBurnCritical` / `Warning`
1. Group `deyis_db_queries_total{outcome="error"}` by `operation` to isolate whether failures occur in read-only `sayings.sqlite` (`search_fts`, `fetch_daily`) or writable `user_state.sqlite` (`toggle_bookmark`, `record_view`).
2. Inspect structured JSON logs from `DeyisLogger` for SQLite error codes (`SQLITE_CORRUPT`, `SQLITE_BUSY`, `SQLITE_CANTOPEN`, `SQLITE_FULL`).
3. Verify bundled database integrity:
   ```bash
   sqlite3 Sources/DeyisCore/Resources/sayings.sqlite "PRAGMA integrity_check; PRAGMA user_version;"
   ```
4. If `user_state.sqlite` encounters `SQLITE_BUSY`, verify `PRAGMA busy_timeout = 2000` and `PRAGMA journal_mode = WAL` are configured in `UserStateStore`.

## 2. Triage `DeyisCoreLatencyErrorBudgetBurnCritical`
1. Break down `deyis_db_query_duration_seconds_bucket` by `operation`.
2. Run `EXPLAIN QUERY PLAN` on the affected SQL statement against `Sources/DeyisCore/Resources/sayings.sqlite` to verify FTS5 (`sayings_fts`) and secondary indexes (`idx_sayings_theme`, `idx_sayings_kind`) are used without full table scans.
3. Re-run `make verify-holdouts` and `make verify-size` to ensure the bundled DB remains vacuumed (`page_size = 4096`) and `<= 256 KB`.

## 3. Triage `DeyisCoreNoTraffic`
1. Confirm `DeyisTelemetry` collector is wired into `SayingsRepository` and `UserStateStore` and that `defer` emits metrics on every query path.
2. Check diagnostic export pipeline health if aggregate telemetry ingestion is enabled.
