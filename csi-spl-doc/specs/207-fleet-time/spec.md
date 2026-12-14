# Spec 207 — Fleet Time: One Clock Rule Across the Boxes

- **Epic**: SPL-7966
- **Origin**: owner HUM-10, t1 `fe1786b9` msg `5a5cf1e5` and t1 `58819329` msg `c0863011` (2026-12-14)
- **Topic**: `/t/58819329-10f5-4960-bce8-b03f31bd4675` ("Time across the boxes")
- **Audit issue**: SPL-7976
- **Audit tree**: `708c98d11` (`origin/master`)
- **Status**: Audit complete; rows filed under SPL-7966 (`SPL-7978`..`SPL-7993`), awaiting owner agreement before lane placement.

## 1. The six fleet time rules

Agreed in discussion `58819329` and recorded on epic `SPL-7966`:

1. **Stored and sent times are UTC, ISO 8601 with `Z`.** No local-zone timestamps, no fake `Z` on local time, no session-zone SQL casts on UTC day buckets.
2. **Box clocks are synced and their drift is watched.** Already enforced on every box by `rel-clock-sync` (`csi-spl-utl/src/bash/run/clock-sync-check.func.sh`, `do_os_clock_sync_check`):
   - `git grep -n 'rel-clock-sync' csi-spl-orc/cnf/box-crons/box-crons.manifest | wc -l` -> 1
3. **The box time zone is for display only.** The satellite box keeps `Europe/Helsinki` (owner rule `366057e2`); no logic, window, filename or parser may depend on the ambient box TZ.
4. **Tests pin `TZ`.** Test runners and individual tests never inherit the host's ambient TZ; tests that exercise non-UTC zones pin an explicit `TZ` for that case.
5. **Schedules (cron, timers) name their zone.** Debian's `cron` (`3.0pl1`, vixie cron) does not support `CRON_TZ`: hour/day-specific jobs either use a systemd `.timer` with `OnCalendar=... UTC` or run on a frequent cron tick and gate inside the script with an explicit `TZ=<zone>` check (the pattern already used by `spl-box-restart-run.func.sh` and `spl-owner-digest-post.func.sh`).
6. **Local time appears only at the screen.** WUI display helpers (`date-iso.mjs`, `last-data-clock`, `accessDateOf`) format stored UTC `Z` instants into the viewer's browser zone at render time only.

## 2. Audit findings (read-only grep on `708c98d11`)

Every finding below was measured across `csi-spl-orc`, `csi-spl-iac`, `csi-spl-utl`, `csi-spl-api`, `csi-spl-wui`, and `csi-spl-rdb` on `origin/master` (`708c98d11`).

### 2.1 `jq-1.6` `fromdateiso8601` / `fromdate` without `TZ=UTC` (Rules 1, 3, 4)

On Debian's `jq-1.6`, `fromdateiso8601` and `fromdate` shift parsed UTC timestamps by `+3600` seconds on DST dates whenever `TZ` is a DST zone (`Europe/Helsinki`, `America/New_York`). Verified on this box (`jq-1.6`): `TZ=UTC jq -n '"2026-10-01T12:00:00Z" | fromdateiso8601'` prints `1790856000`, while under `TZ=Europe/Helsinki` and `TZ=America/New_York` it prints `1790859600`. This is the direct cause of tests passing on a UTC host and failing on a `Europe/Helsinki` host (`gh-runner-health.tst.sh`, `check-ci-gate-stuck.tst.sh`, and `spl-token-burn-grok-backfill.tst.sh` all pass under `TZ=UTC` and fail under `TZ=Europe/Helsinki`).

- `git grep -n -E 'fromdateiso8601|fromdate\b' csi-spl-utl | grep -v 'TZ=UTC' | wc -l` -> 1
- `git grep -n -E 'fromdateiso8601|fromdate\b' csi-spl-iac | grep -v 'TZ=UTC' | wc -l` -> 6
- `git grep -n -E 'fromdateiso8601|fromdate\b' csi-spl-orc | grep -v 'TZ=UTC' | wc -l` -> 41

### 2.2 Fake `Z` timestamp and local `date` / `strftime` in stored or sent output (Rule 1)

- `spool-notify.inc.sh` formats local time with a literal `Z` suffix (`printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1` without `TZ=UTC`):
  `git grep -n "printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T'" csi-spl-orc | grep -v TZ=UTC | wc -l` -> 1
- `latency-probe.py` sends local `time.strftime("%H:%M:%S")` in probe message bodies:
  `git grep -n 'time\.strftime("%H:%M:%S")' csi-spl-orc | wc -l` -> 1
- `tax-sync-cron.sh` computes the default year with local `date +%Y`:
  `git grep -n 'TAX_SYNC_YEAR:-$(date +%Y)' csi-spl-orc | wc -l` -> 1
- `tmux-sort-windows.sh` writes local `date +%T.%3N` to its debug log:
  `git grep -n 'date +%T\.%3N' csi-spl-orc | wc -l` -> 1
- `csi-spl-iac` scripts and actions use local `date` without `-u` for report dates, ISO stamps, backup filenames, and log prefixes:
  `git grep -n -E 'date (\+%F|-d "\$date -7 days" \+%F|-Is|"\+%Y%m%d_%H%M%S"|"\+%Y-%m-%d %H:%M:%S %Z")' csi-spl-iac/src/bash/run csi-spl-iac/src/bash/scripts csi-spl-iac/lib/bash/funcs | wc -l` -> 6
- All four byte-identical `run.sh` copies format archive stamps, log timestamps, and log day filenames with local `printf %()T`, and `define-all-run-vars.func.sh` rotates `LOG_FILE` on local `date "+%Y%m%d"`:
  - `git grep -n -E 'printf -v (ts|_do_log_ts|_do_log_day) ' src/bash/run/run.sh csi-spl-orc/src/bash/run/run.sh csi-spl-iac/src/bash/run/run.sh csi-spl-utl/src/bash/run/run.sh | wc -l` -> 12
  - `git grep -n 'date "+%Y%m%d"' csi-spl-orc/lib/bash/funcs/define-all-run-vars.func.sh | wc -l` -> 1

### 2.3 SQL day-boundary casts without `AT TIME ZONE 'UTC'` (Rule 1)

- `csi-spl-rdb` migrations are clean: every timestamp column uses `TIMESTAMPTZ` / `TIMESTAMP WITH TIME ZONE` and no `now()` is cast to a zone-less type:
  - `git grep -in '\btimestamp\b' csi-spl-rdb/src/sql/postgres/spool-hub/ | grep -iv 'with time zone' | grep -v ':[0-9]*:[[:space:]]*--' | wc -l` -> 0
  - `git grep -n -E '\bnow\(\)\s*::\s*(date|timestamp\b)' csi-spl-rdb/src/sql/postgres/spool-hub/ | wc -l` -> 0
- `csi-spl-orc/src/bash/run/spl-token-burn-relabel-vendor.func.sh` casts `d.day_bucket`, `d.day_bucket + 1`, `:'min_day'`, and `(:'max_day')::date + 1` to `::timestamptz` without `AT TIME ZONE 'UTC'` (depending on `psql`'s session `TimeZone`), while its own `INSERT` uses `(e.minute_bucket AT TIME ZONE 'UTC')::date`:
  - `git grep -n -E 'day_bucket(\s*\+\s*1\))?::timestamptz|(min_day|max_day).*::timestamptz' csi-spl-orc/src/bash/run/spl-token-burn-relabel-vendor.func.sh | wc -l` -> 6

### 2.4 Go default clocks and `Format(time.RFC3339)` without `.UTC()` (Rules 1, 4)

- Default clocks in `hub`, `hubclient`, and `spool` return `time.Now()` (local location) instead of `time.Now().UTC()`:
  `git grep -n -E 'o\.Now = time\.Now|Now: time\.Now|return time\.Now\(\)$' csi-spl-api/src/go/spool-hub-api/internal/hub/server.go csi-spl-api/src/go/spool-hub-api/internal/hubclient/hubclient.go csi-spl-api/src/go/spool-hub-api/internal/spool/spool.go | wc -l` -> 4
- Downstream callers format those timestamps with `.Format(time.RFC3339)` / `.Format(time.RFC3339Nano)` without `.UTC()` (including `topic_free.go` and `topic_pause.go`, which feed `at.Format(time.RFC3339Nano)` into deterministic `uid.FromSeed` hashes, and `hubclient/queue_health.go`, which runs on boxes).
- `internal/hub/fleet_load_test.go` formats `time.Now().Add(...)` without `.UTC()`:
  `git grep -n 'time\.Now()\.Add([^)]*)\.Format(time\.RFC3339)' csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_load_test.go | wc -l` -> 2

### 2.5 Hour-window and local-date logic on ambient box TZ (Rules 1, 3)

- `reboot-required-check.func.sh` evaluates its advisory hour window using local `date +%H`:
  `git grep -n 'REBOOT_CHECK_HOUR:-$(date +%H)' csi-spl-utl | wc -l` -> 1
- Laptop-box window and `stopped` day marker read `date -d "@$NOW"` in ambient box TZ instead of a configured `LAPTOP_TZ`:
  `git grep -n 'date -d "@' csi-spl-orc/lib/bash/funcs/spl-laptop-box.func.sh csi-spl-orc/src/bash/features/laptop-box/laptop-box-ctl.sh csi-spl-orc/src/bash/run/spl-laptop-box-tick.func.sh | wc -l` -> 5

### 2.6 Test runners and fixtures do not pin `TZ` (Rule 4)

- None of the module test runners, `csi-spl-wui/package.json`, or `10_ci-quality.yml` set `TZ=`:
  `git grep -n 'TZ=' csi-spl-orc/src/bash/tests/run-all-tests.sh csi-spl-iac/src/bash/tests/run-all-tests.sh csi-spl-api/src/bash/tests/run-all-tests.sh csi-spl-wui/package.json .github/workflows/10_ci-quality.yml | wc -l` -> 0
- `csi-spl-wui` production code already obeys Rules 1 and 6 (`accessUntilOfDate` sends UTC `Z`, `accessDateOf` / `date-iso.mjs` render local time at the screen); only its test scripts and display-zone unit tests lack an explicit `TZ` pin.

### 2.7 Schedules without an explicit zone (Rule 5)

- No crontab installer sets `CRON_TZ` (and Debian vixie `cron` `3.0pl1` does not support it):
  `git grep -n 'CRON_TZ' csi-spl-orc csi-spl-iac csi-spl-utl | wc -l` -> 0
- Hour/day-specific rows in `box-crons.manifest` carry no zone:
  `git grep -n -E '^[a-z0-9-]+\s*[|]\s*[^*]' csi-spl-orc/cnf/box-crons/box-crons.manifest | grep -v '@reboot' | grep -v -E '[|] [0-9,*/-]+ \* \* \* \*' | wc -l` -> 13
- Cost rollup and cost-labels translate cron installers convert UTC to box-local hour at install time (explicitly drifting on DST):
  `git grep -n 'date -d "\$(date -u +%F) \$utc UTC"' csi-spl-orc/src/bash/run | wc -l` -> 2
- `setup-box-sysstat.func.sh` pins `OnCalendar=*:00/10` without `UTC`:
  `git grep -n 'SYSSTAT_ONCALENDAR:-\*:00/10' csi-spl-orc/src/bash/run/setup-box-sysstat.func.sh | wc -l` -> 1
- `install-weekly-full-scan-cron.func.sh` installs `0 21 * * 5` in box-local time:
  `git grep -n 'line="0 21 \* \* 5 ' csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh | wc -l` -> 1

## 3. Refactoring rows (epic SPL-7966)

Ordered cheapest-and-riskiest first; each row is one small lane-sized fix scoped to one module.

| row | issue | area | files | rule broken | fix | test or red control |
|---|---|---|---|---|---|---|
| T01 | SPL-7978 | `csi-spl-utl` | `csi-spl-utl/src/bash/run/gh-runner-health.func.sh` | 1, 3, 4 | Prefix `jq` invocation using `fromdateiso8601` with `TZ=UTC`. | `TZ=Europe/Helsinki` and `TZ=America/New_York bash csi-spl-utl/src/bash/tests/gh-runner-health.tst.sh` (red before, green after). |
| T02 | SPL-7979 | `csi-spl-iac` | `csi-spl-iac/src/bash/run/{check-ci-gate-stuck,gcp-hub-unrouted-check,gcp-purge-prd-backups,report-ci-gate,report-ci-red-note}.func.sh` | 1, 3, 4 | Prefix all `jq` invocations using `fromdate` / `fromdateiso8601` with `TZ=UTC`. | `TZ=Europe/Helsinki bash csi-spl-iac/src/bash/tests/check-ci-gate-stuck.tst.sh` (red before, green after). |
| T03 | SPL-7980 | `csi-spl-orc` | `csi-spl-orc/lib/bash/funcs/spl-box-{health,quota}.func.sh`, `src/bash/features/{spawn-agents/scripts/topic-status-card.sh,watchdog/situations/{lib.inc.sh,s5.sh}}`, `src/bash/run/{apply-gh-runner-cpu-budget,report-delivery-throughput,route-ci-overflow,spl-asks-open,spl-asks-tick,spl-calendar-import-outlook,spl-dispatch-lease,spl-done-claim-check,spl-evlog-groups,spl-fleet-stopped-alarm,spl-orch-inbox,spl-orch-load-report,spl-peer-poll,spl-spawn-claim,spl-spawn-group-put,spl-spawn-place,spl-spawn-queue,spl-token-burn-collect}.func.sh`, `src/bash/tests/spl-token-burn-grok-backfill.tst.sh` | 1, 3, 4 | Prefix all `jq` invocations using `fromdate` / `fromdateiso8601` with `TZ=UTC`. | `TZ=Europe/Helsinki bash csi-spl-orc/src/bash/tests/spl-token-burn-grok-backfill.tst.sh` (red before, green after) plus `TZ=Europe/Helsinki` run of touched suites. |
| T04 | SPL-7981 | `csi-spl-orc` | `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-notify.inc.sh`, `src/bash/scripts/{latency-probe.py,tax-sync-cron.sh}`, `src/bash/features/spawn-agents/scripts/tmux-sort-windows.sh` | 1 | Add `TZ=UTC` before `printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1`; use `time.gmtime()` ISO 8601 `Z` in `latency-probe.py`; use `date -u +%Y` in `tax-sync-cron.sh` and `date -u +%FT%T.%3NZ` in `tmux-sort-windows.sh`. | Unit test under `TZ=Europe/Helsinki` asserting `spool_notify_held_dropped` stamps UTC `Z` within 2s of `date -u` (red before fix). |
| T05 | SPL-7982 | `csi-spl-orc` | `csi-spl-orc/src/bash/run/spl-token-burn-relabel-vendor.func.sh` | 1 | Rewrite all day-boundary `::timestamptz` casts (`day_bucket`, `min_day`, `max_day`) to use `AT TIME ZONE 'UTC'`. | Test under `PGTZ=Europe/Helsinki` proving a `23:30Z` event stays in its UTC day bucket (red before fix). |
| T06 | SPL-7983 | `csi-spl-api` | `csi-spl-api/src/go/spool-hub-api/internal/hub/{server.go,topic_free.go,topic_pause.go,fleet_load_test.go}`, `internal/hubclient/{hubclient.go,queue_health.go}`, `internal/spool/{spool.go,retired.go}`, `cmd/spool/hub.go`, `internal/store/{fleet_tokens.go,workspace_cancel.go}`, `internal/wire/fleet_tokens.go` | 1, 4 | Make default `Now` clocks return `time.Now().UTC()`; call `.UTC().Format(time.RFC3339/RFC3339Nano)` at wire, deterministic UUID-seed, and test boundaries. | Go tests under `TZ=Europe/Helsinki` asserting `Z` suffix and identical `uid.FromSeed` UUIDs across `TZ=UTC` vs `TZ=Europe/Helsinki`. |
| T07 | SPL-7984 | `csi-spl-utl` | `csi-spl-utl/src/bash/run/reboot-required-check.func.sh` | 3 | Read advisory hour with `TZ=${REBOOT_CHECK_TZ:-UTC} date +%H` and document `REBOOT_CHECK_TZ`. | Case in `reboot-required-check.tst.sh` under `TZ=America/New_York` vs `TZ=Europe/Helsinki` asserting `REBOOT_CHECK_TZ` controls the window. |
| T08 | SPL-7985 | `csi-spl-orc` | `csi-spl-orc/lib/bash/funcs/spl-laptop-box.func.sh`, `src/bash/features/laptop-box/laptop-box-ctl.sh`, `src/bash/run/spl-laptop-box-tick.func.sh` | 1, 3 | Add `LAPTOP_TZ` (default `UTC`, stored in `laptop-box.env`) and pass `TZ="$LAPTOP_TZ"` to every `date -d` call for hours window and `stopped` date. | Case in `spl-laptop-box-tick.tst.sh` under `TZ=UTC` and `TZ=America/New_York` with `LAPTOP_TZ=Europe/Helsinki`. |
| T09 | SPL-7986 | `csi-spl-iac` | `csi-spl-iac/src/bash/run/{check-weekly-full-scan,tf-destroy-local-step-bucket}.func.sh`, `src/bash/scripts/weekly-full-scan-cron.sh`, `lib/bash/funcs/require-var.func.sh` | 1 | Switch all local `date` calls to `date -u` (ISO 8601 `Z` for timestamps, UTC `%F` / `%Y%m%dT%H%M%SZ` for filenames). | Case in `check-weekly-full-scan.tst.sh` at `23:30Z` under `TZ=Europe/Helsinki` asserting UTC date filename (red before fix). |
| T10 | SPL-7987 | `csi-spl-orc` | `src/bash/run/run.sh`, `csi-spl-orc/src/bash/run/run.sh`, `csi-spl-iac/src/bash/run/run.sh`, `csi-spl-utl/src/bash/run/run.sh`, `csi-spl-orc/lib/bash/funcs/define-all-run-vars.func.sh` | 1 | Prefix `printf %()T` with `TZ=UTC` (`%Y-%m-%dT%H:%M:%SZ` and `%Y%m%d`) and use `date -u +%Y%m%d` in `define-all-run-vars.func.sh`; keep all four `run.sh` copies byte-identical. | Update `run-log-nofork.tst.sh` and `run-log.tst.sh` to assert UTC `Z` output under `TZ=Europe/Helsinki`. |
| T11 | SPL-7988 | `csi-spl-iac` | `csi-spl-iac/src/bash/tests/{run-all-tests.sh,run-log-nofork.tst.sh}`, `src/bash/run/check-pre-push.func.sh`, `.github/workflows/10_ci-quality.yml` | 4 | Export `TZ=UTC` in `run-all-tests.sh`, `do_check_pre_push`, and `10_ci-quality.yml`; keep explicit `TZ=Europe/Helsinki` cases in `run-log-nofork.tst.sh`. | Run `run-all-tests.sh` under `TZ=America/New_York` and assert `TZ=UTC` is exported to child tests. |
| T12 | SPL-7989 | `csi-spl-orc` | `csi-spl-orc/src/bash/tests/{run-all-tests.sh,spl-numbered-id-check.tst.sh,spl-laptop-box-install.tst.sh,dispatch-rotate.tst.sh}` | 4 | Export `TZ=UTC` in `run-all-tests.sh` and pin `TZ=UTC` / `date -u` on unpinned test fixture calls. | Run the touched tests under `TZ=America/New_York` and `TZ=Europe/Helsinki` (green after). |
| T13 | SPL-7990 | `csi-spl-utl` | `csi-spl-utl/src/bash/tests/playwright-artifacts-sweep.tst.sh` | 4 | Pin `TZ=UTC` in `playwright-artifacts-sweep.tst.sh` (`TZ=UTC date -d '30 hours ago'`). | Run `playwright-artifacts-sweep.tst.sh` under `TZ=America/New_York` and `TZ=Europe/Helsinki`. |
| T14 | SPL-7991 | `csi-spl-wui` | `csi-spl-wui/package.json`, `tests/unit/{date-iso.test.mjs,last-data-clock.test.mjs,channel-feed.test.mjs}` | 4 | Pin `TZ=UTC` in `package.json` test scripts and run explicit `TZ=Europe/Helsinki` sub-cases in display-time unit tests. | Run WUI unit tests under `TZ=America/New_York` and `TZ=UTC`; both pass identically. |
| T15 | SPL-7992 | `csi-spl-orc` | `csi-spl-orc/cnf/box-crons/box-crons.manifest`, `src/bash/run/{install-box-crons,spl-cost-rollup-install-cron,spl-cost-labels-translate-install-cron,setup-box-sysstat}.func.sh` | 5 | Add explicit zone gating (hourly/5-min tick + `TZ=<zone>` guard, or systemd `.timer` with `OnCalendar=... UTC`) for hour/day manifest rows and the two cost cron installers (removing install-time local conversion); set `OnCalendar=*:00/10 UTC` in `setup-box-sysstat.func.sh`. | Unit tests for `install-box-crons`, cost-rollup/translate crons, and `setup-box-sysstat` asserting explicit zone and DST stability. |
| T16 | SPL-7993 | `csi-spl-iac` | `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh` | 5 | Replace box-local `0 21 * * 5` with a zoned schedule (systemd `.timer` with `OnCalendar=Fri *-*-* 19:00:00 UTC` or hourly tick gated on explicit `TZ`). | Update `check-weekly-full-scan.tst.sh` to assert explicit zone in the installed schedule (red before fix). |
