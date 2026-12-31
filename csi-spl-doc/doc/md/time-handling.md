# Time handling across the system

This page states the target for how every part of the spool system stores, sends, tests, schedules, and displays time. Every developer and agent follows these rules; for the December 2026 audit that found the current gaps, see [spec 207](../../specs/207-fleet-time/spec.md).

## 1. Goal and the six rules

Every stored, sent, logged, and compared time in the system is UTC in ISO 8601 format with a trailing `Z`, so machines across any time zone agree on the exact instant. Local time appears only on a person's screen when rendering a timestamp for human eyes.

1. **Stored and sent times are UTC, ISO 8601 with `Z`.** No local-zone timestamps, no fake `Z` on local time, and no session-zone SQL casts on UTC day buckets.
2. **Box clocks are synced and their drift is watched.** `rel-clock-sync` runs every five minutes (`csi-spl-orc/cnf/box-crons/box-crons.manifest`, `csi-spl-utl/src/bash/run/clock-sync-check.func.sh`).
3. **The box time zone is for display only.** No logic, window, filename, or parser may depend on the ambient box `TZ`.
4. **Tests pin `TZ`.** Test runners and individual tests never inherit the host's ambient `TZ`; tests that exercise non-UTC zones pin an explicit `TZ` for that case.
5. **Schedules (cron, timers) name their zone.** Debian's `cron` (`3.0pl1`) does not support `CRON_TZ`, so hour/day-specific jobs either use a systemd `.timer` with `OnCalendar=... UTC` or run on a frequent cron tick and gate inside the script with an explicit `TZ=<zone>` check.
6. **Local time appears only at the screen.** WUI display helpers and human-facing terminal lines format instants into local time at render time only.

## 2. Rules by layer

| layer | target rule | good example | bad example |
|---|---|---|---|
| Hub in Go | Default clocks return `time.Now().UTC()`; wire and seed formatting calls `.UTC().Format(time.RFC3339)` (or `RFC3339Nano`). | `time.Parse(time.DateOnly, d)` returns `time.UTC` (`csi-spl-api/src/go/spool-hub-api/internal/hub/roadmap_goal_docs.go`). | `o.Now = time.Now` (`csi-spl-api/src/go/spool-hub-api/internal/hub/server.go`). |
| Database | Columns use `TIMESTAMPTZ` / `TIMESTAMP WITH TIME ZONE`; day buckets cast with `AT TIME ZONE 'UTC'`. | `(minute_bucket AT TIME ZONE 'UTC')::date` (`csi-spl-orc/src/bash/run/spl-token-burn-relabel-vendor.func.sh`). | `(:'min_day')::timestamptz` without `AT TIME ZONE 'UTC'` (same file). |
| Web UI | Send UTC `Z` to the hub; render absolute times only through `date-iso.mjs` or `date-iso-zone.mjs`. | `isoDateTime(ts)` in `csi-spl-wui/src/utils/date-iso.mjs`. | `new Date(ts).toLocaleString()` in a component (made-up example). |
| Shell & Python | Use `date -u`, `TZ=UTC jq` for `fromdateiso8601`/`fromdate` (`jq-1.6` shifts DST dates otherwise), and `time.gmtime()` in Python. | `TZ=UTC jq -n '"2026-10-01T12:00:00Z" \| fromdateiso8601'` (verified pattern). | `jq` with `fromdateiso8601` and no `TZ=UTC` (`csi-spl-utl/src/bash/run/gh-runner-health.func.sh`). |
| Schedules | Use `OnCalendar=... UTC` timers, or an hourly crontab tick through `cron-zone-gate.sh <zone> '<schedule>'`; a `box-crons.manifest` row names its zone in the `zone` field (an hour/day row without one is refused). Never schedule in the hour a summer time change skips or repeats. | `0 * * * * ... cron-zone-gate.sh UTC '0 2 * * *' <job>` (`csi-spl-orc/src/bash/run/spl-cost-rollup-install-cron.func.sh`). | `0 2 * * * <job>` in a crontab: box time, moves with the box's zone. |
| Tests | Runners export `TZ=UTC`; display or DST tests set an explicit `TZ=...` per case. | `TZ=Europe/Helsinki` case in `date-iso.test.mjs` (target pattern). | `run-all-tests.sh` without `TZ=UTC` (`csi-spl-orc/src/bash/tests/run-all-tests.sh`). |
| Logs & file names | Log timestamps and dated file names use UTC (`date -u`, `TZ=UTC printf %()T`) with `Z`. | `TZ=UTC date -u +%Y%m%dT%H%M%SZ` (made-up example). | `printf -v _do_log_ts '%(%Y-%m-%d %H:%M:%S %Z)T'` without `TZ=UTC` (`csi-spl-orc/src/bash/run/run.sh`). |
| Agent messages | Spool payloads and message bodies carry UTC ISO 8601 `Z` timestamps. | `TZ=UTC printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1` (target pattern). | `printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1` without `TZ=UTC` (`csi-spl-orc/src/bash/features/spawn-agents/lib/spool-notify.inc.sh`). |

## 3. Showing time to a person

Every absolute date and time in the web UI goes through `csi-spl-wui/src/utils/date-iso.mjs` (`YYYY-MM-DD` and `YYYY-MM-DD HH:MM`, 24-hour). At startup, `csi-spl-wui/src/app.vue` wires `setZoneSource(() => String(session.claims?.time_zone || ''))` into `date-iso-core.mjs`.

1. **Picked workspace zone**: `viewerTimeZone()` returns the user's saved `time_zone` preference for the workspace when `isKnownTimeZone()` recognises it.
2. **Unknown or unset zone**: when no zone is picked or it is unknown, `viewerTimeZone()` returns `""` and `fields(d)` falls back to JavaScript `Date` local getters (`d.getFullYear()`, `d.getHours()`, etc.), which use the browser's time zone.
3. **Browser zone also unavailable**: places that need an explicit IANA string (`calendar-event-form.mjs`, `hours-recorder-boot.ts`, `TimeZoneSetting.vue`) fall back to `'UTC'` when `browserTimeZone()` returns `""`.
4. **Explicit-zone views**: calendar events with their own `time_zone` and scheduled tasks use `isoDateTimeIn` in `csi-spl-wui/src/utils/date-iso-zone.mjs`.

## 4. Daylight saving time

Named time zones change offset twice a year, creating one 23-hour day (spring forward) and one 25-hour day (fall back). Never assume a local day is 86,400 seconds or that every wall-clock `HH:MM` exists once.

- **23-hour and 25-hour days**: compute elapsed durations and day buckets in UTC, never by subtracting local calendar times.
- **Repeated or skipped hours**: in a named zone on fall-back, one wall-clock hour (for example `02:30`) occurs twice; on spring-forward, it does not exist.
- **Named-zone schedules**: gate on `TZ=<zone>` inside a frequent tick (at least every 5–15 minutes) and record a UTC-keyed or zone-date marker so a job fires once per day even across a DST shift.

## 5. Open questions (proposals)

The six rules leave three edge cases open; the following defaults are proposed until the owner decides otherwise:

1. **DST ambiguous or missing wall-clock times**: when resolving a wall-clock time in a named zone (calendar event or schedule), choose the first occurrence on a 25-hour day and advance past the missing hour on a 23-hour day, then store the resolved UTC instant.
2. **Disk logs vs screen output**: every log line and log filename written to disk uses UTC `Z` (Rule 1), because tools and agents read logs across boxes; only interactive terminal output uses local time (Rule 6).
3. **Member-configured quiet hours**: features tied to a person's wall clock (such as `laptop-box`) store and evaluate an explicit configured zone (`LAPTOP_TZ`) rather than UTC or ambient box `TZ`.

## 6. What does not follow the target yet

All 17 audit issues under epic `SPL-7966` were checked on the `prd` hub and are currently `todo`:

| issue | summary | hub status |
|---|---|---|
| `SPL-7978` | `[207 T01]` utl: pin `TZ=UTC` on `jq fromdateiso8601` in `gh-runner-health` | `todo` |
| `SPL-7979` | `[207 T02]` iac: pin `TZ=UTC` on `jq fromdate`/`fromdateiso8601` call sites | `todo` |
| `SPL-7980` | `[207 T03]` orc: pin `TZ=UTC` on `jq fromdate`/`fromdateiso8601` call sites | `todo` |
| `SPL-7981` | `[207 T04]` orc: fix fake-`Z` `printf` and local `date`/`strftime` in scripts | `todo` |
| `SPL-7982` | `[207 T05]` orc: add `AT TIME ZONE 'UTC'` to day-boundary casts in `spl-token-burn-relabel-vendor` | `todo` |
| `SPL-7983` | `[207 T06]` api: return UTC from default Go clocks and normalize RFC3339 formats | `todo` |
| `SPL-7984` | `[207 T07]` utl: pin zone on advisory hour window in `reboot-required-check` | `todo` |
| `SPL-7985` | `[207 T08]` orc: pin `LAPTOP_TZ` on `laptop-box` hours window and stopped date | `todo` |
| `SPL-7986` | `[207 T09]` iac: use UTC date in `weekly-full-scan`, `tf-destroy` backup, and `require-var` | `todo` |
| `SPL-7987` | `[207 T10]` orc: switch `run.sh` log stamps and `define-all-run-vars` log day to UTC `Z` | `todo` |
| `SPL-7988` | `[207 T11]` iac: pin `TZ=UTC` in test runner, pre-push gate, and CI workflow | `todo` |
| `SPL-7989` | `[207 T12]` orc: pin `TZ=UTC` in test runner and unpinned bash test fixtures | `todo` |
| `SPL-7990` | `[207 T13]` utl: pin `TZ=UTC` in `playwright-artifacts-sweep` test and utl test runs | `todo` |
| `SPL-7991` | `[207 T14]` wui: pin `TZ` in unit/e2e test scripts and display-zone unit tests | `todo` |
| `SPL-7992` | `[207 T15]` orc: name explicit zone on box crons, cost crons, and sysstat timer | `todo` |
| `SPL-7993` | `[207 T16]` iac: name explicit zone on `weekly-full-scan` cron schedule | `todo` |
| `SPL-8009` | `[207 T17]` utl: name explicit zone on `box-disk-guard` daily inventory cron | `todo` |

## 7. How a developer checks a change

Run the test suite for your module under a non-UTC zone to prove your change does not depend on ambient `TZ`, then run the standard module checks:

```bash
TZ=America/New_York bash csi-spl-api/src/bash/tests/run-all-tests.sh
TZ=America/New_York bash csi-spl-iac/src/bash/tests/run-all-tests.sh
TZ=America/New_York bash csi-spl-orc/src/bash/tests/run-all-tests.sh
cd csi-spl-wui && TZ=America/New_York pnpm run test:unit
cd csi-spl-iac && ./run -a do_check_dist_hygiene && ./run -a do_check_pre_push_lint
```
