# Hub Postgres tests: any box time zone, any locale (SPL-8166)

Part of [spec 016](spec.md). Issue SPL-8166, epic SPL-2402.

## 1. The rule

The API store suite (`csi-spl-api/src/bash/tests/hub-pg.tst.sh`, and any
command run under `csi-spl-api/src/bash/hub-live-stack.sh`) passes in every
box time zone and locale: Europe/Helsinki, Europe/Amsterdam and UTC, each
with the box's own locale and with `C.UTF-8`. Nothing pins `TZ` or `LC_ALL`
around the tests to make that true (owner, t1 0a0f7eb2 msgs 366057e2,
4ec3b9a6, 5645805a: one cluster across zones, internal time in UTC, display
time per user).

- **Time.** `OpenPostgres` (`internal/store/postgres.go`, `pinSessionUTC`)
  sets every store connection's session `timezone` to UTC, whatever the
  server default or the DSN says; the connections copied from the pool config
  inherit it. A timestamptz `date_trunc`, `::date` or `::timestamp`, and
  rdb 0199's `minute_bucket` CHECK, then read the same on every box. The
  per-user display zone (`internal/auth/time_zone.go`) is unchanged.
- **Order.** A text sort whose order a caller sees, and that mirrors a Go
  byte-order sort in the Memory store, names its collation:
  `ORDER BY ... COLLATE "C"` (as `view_postgres.go` already did for tag
  slugs).

## 2. The failure

The test cluster is made by `initdb` with no locale and no time zone, so it
takes the box's own. A box with local Postgres server binaries reproduces it;
the docker fallback (`postgres:16-alpine`) is UTC with musl byte order and
hides it. Measured 2026-12-16 on origin/master 7d04801c59, PostgreSQL 17.12,
n=1 per cell, the four failing tests:

| cell | DB encoding, collation, zone | AIPaidMonthRead, WorkspaceBurnDaysRLS | FlowAliasRows0179, TopicTagMergeWaitsForAdd |
|---|---|---|---|
| a. box default | UTF8, en_US.UTF-8, Europe/Helsinki | FAIL | FAIL |
| b. only `LC_ALL=C.UTF-8` | UTF8, C.UTF-8, Europe/Helsinki | FAIL | pass |
| c. only `TZ=UTC` | UTF8, en_US.UTF-8, UTC | pass | FAIL |
| d. both | UTF8, C.UTF-8, UTC | pass | pass |

- The zone breaks the burn tests: the months are 1200..1999, where Helsinki
  (LMT +1:39:49) and Amsterdam (+0:19:32) are not whole minutes, so
  `date_trunc('minute', minute_bucket)` in the session zone is not the
  minute and the CHECK refuses the row.
- The locale breaks the sort tests: en_US orders `a1` before `a-late` and
  `c-002@...` before `CLE-...`; Go and `C` order bytes.

After the fix, all four and `TestPostgresSessionUTC` pass in Helsinki,
Amsterdam and UTC, each under en_US.UTF-8 and C.UTF-8 (6 cells, n=1 each).
RED CONTROL: without `pinSessionUTC`, Helsinki fails the two burn tests and
`TestPostgresSessionUTC` (`session zone "Europe/Helsinki"`).
