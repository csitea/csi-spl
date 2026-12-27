# Hub DM pointer read, 2026-12-27: the cost follows the page (SPL-9749 part 3)

Epic SPL-2364. The other reads of the same day:
[hub-view-timeouts-2026-12-27.md](hub-view-timeouts-2026-12-27.md).

## 1. What was slow

In the production event tables, 16:13Z to 19:00Z, the most frequent `503`
at the 5 s view limit from 17:24Z on was the log line "topics dm pointers"
(`internal/hub/dm_pointers.go`), on the direct message of one person with
one agent. The read (`dmPointersSQL`, `internal/store/dm_pointers_postgres.go`)
put every channel line between the two, both directions, in a MATERIALIZED
set, sorted it, and only then cut the 20-line page: its cost grew with the
pair's whole history. That this growth is what passed 5 s is likely, not
proven: the database was under load from other reads in the same hours, and
no production plan was read.

## 2. The change

- Each direction is one arm, read newest first with its own LIMIT, then the
  two pages merge. The archived probe runs per line under the LIMIT.
- rdb `0433_messages_pair_channel.sql`: an index on
  `(tenant_id, from_id, to_id, received_at)` over channel lines outside a
  loop, so each arm is one range and stops at the page. Without it the arm
  for a pair that never met walks the viewer's whole inbox
  (`messages_to_human`): 9 697 buffers in the seed of section 3.
- The index is built `CONCURRENTLY`, so writes go on during the build. The
  runner (`internal/store/migrate.go`) gains a marker, a first line
  `-- spool:migrate no-transaction`: such a file runs its one statement
  outside a transaction. The INVALID index a failed build leaves is dropped
  before and after, only the one the statement names, so the next run builds
  it again. The dry run reports such a file pending and does not try it.
- The build waits for every open writer, so the runner ends it, and the drop
  before it, after 5 minutes with an error; the drop after a failure or a
  cancel has its own 30 s. Together 10.5 min at most, inside the deploy job's
  30 min. A failed migration stops the deploy before the roll
  (`.github/workflows/20_hub-build-deploy.yml`, step "Apply DB migrations
  before rolling"), so no new hub serves without the index.
- One test applies the whole migration folder with psql instead of the
  runner (`csi-spl-orc/src/bash/tests/box-purge.tst.sh`). It now does so
  through `rdb-migrate-psql.inc.sh` beside it, which knows the same marker
  and leaves the same schema and ledger rows as `spool migrate`.
- Same rows in the same order: archived lines hidden, the read door on and
  off, expired rows, one named box and any box (existing tests), two lines at
  the same instant (the new test compares against a plain ordered read).

## 3. Before and after

Postgres 16 in docker, `jit = off`, tenant scope (RLS on), n = 5 runs per
statement, the same rows. Seed: a pair with 50 000 channel lines, 20 000 DM
lines between them, 50 000 lines between the viewer and 50 other agents, a
pair with 3 lines, a pair that never met (the agent talks to someone else).

| pair | origin/master | this change |
|---|---|---|
| 50 000 lines | 9 853 buffers, 67-78 ms | 100 buffers, 0.46-0.75 ms |
| 3 lines | 25 buffers, 0.20-0.34 ms | 28 buffers, 0.34-0.48 ms |
| never met | 734 buffers, 1.3-2.8 ms | 6 buffers, 0.26-0.40 ms |
| 50 000 lines, newest 2 500 archived | 32 550 buffers, 83-119 ms | 30 041 buffers, 21-32 ms |

The last row is a limit of this change: each archived line newer than the
page still costs its probe (about 12 buffers each). The master figure of that
row was read with the new index present.

Index build on that seed (125 055 rows, 64 MB heap): `CREATE INDEX
CONCURRENTLY` 203-427 ms, n = 5. Production's messages heap was 885 MB on
2026-12-23 (rdb 0420's note), so expect seconds, without blocking writes.

Tests: `TestDMPointersReadCostsThePage` (`dm_pointers_plan_test.go`, at most
400 buffers per read at 8 000 lines; `SPL_DM_PLAN_LINES=50000` repeats the
table above, some 20 min to seed) and the
`TestMigrateNoTransaction*` tests (`migrate_notx_test.go`).
